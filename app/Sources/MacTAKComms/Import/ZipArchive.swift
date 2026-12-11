// ZipArchive.swift — just enough zip to read an ATAK data package (G3.2b).
//
// Foundation has no zip reader, and commo carries none. This one reads the
// central directory and inflates entries with the Compression framework
// (COMPRESSION_ZLIB is raw DEFLATE, zip's method 8). It refuses what a data
// package never needs and a hostile one might use: zip64, encryption,
// methods other than stored and deflate, and any entry past the caller's
// size cap. Entries may overlap, as java.util.zip.ZipFile allows. The cap
// holds against the bytes actually inflated, not the size the header
// claims, and every entry's CRC-32 is checked. The archive is read where
// it lies (the callers map the file), and `extract` inflates an entry into
// a file a chunk at a time, as 5.5 copies a ZipFile stream to a
// FileOutputStream (#359).

import Compression
import Foundation

public struct ZipError: Error, CustomStringConvertible, Equatable {
    public let description: String
    init(_ description: String) { self.description = description }
}

struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let size: Int
        let localHeaderOffset: Int
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    /// The archive: callers map the file (.mappedIfSafe), so it stays on
    /// disk as ZipFile reads it, never copied whole (#359).
    let data: Data
    let entries: [Entry]

    private static let endOfCentralDirectory: UInt32 = 0x0605_4b50
    private static let centralHeader: UInt32 = 0x0201_4b50
    private static let localHeader: UInt32 = 0x0403_4b50
    private static let stored: UInt16 = 0, deflated: UInt16 = 8

    init(data: Data) throws {
        self.data = data
        guard let eocd = Self.findEndOfCentralDirectory(data) else {
            throw ZipError("not a zip archive (no end of central directory)")
        }
        let disk = Self.u16(data, eocd + 4), cdDisk = Self.u16(data, eocd + 6)
        let count = Int(Self.u16(data, eocd + 10))
        let cdSize = Int(Self.u32(data, eocd + 12)), cdOffset = Int(Self.u32(data, eocd + 16))
        guard disk == 0, cdDisk == 0 else { throw ZipError("multi-disk zip archives are not supported") }
        guard count != 0xFFFF, cdSize != 0xFFFF_FFFF, cdOffset != 0xFFFF_FFFF else {
            throw ZipError("zip64 archives are not supported")
        }
        guard cdOffset + cdSize <= eocd else { throw ZipError("central directory runs past its end record") }

        var entries: [Entry] = []
        var at = cdOffset
        for _ in 0..<count {
            guard at + 46 <= cdOffset + cdSize, Self.u32(data, at) == Self.centralHeader else {
                throw ZipError("malformed central directory")
            }
            let flags = Self.u16(data, at + 8), method = Self.u16(data, at + 10)
            let crc = Self.u32(data, at + 16)
            let compressed = Self.u32(data, at + 20), size = Self.u32(data, at + 24)
            let nameLength = Int(Self.u16(data, at + 28)), extraLength = Int(Self.u16(data, at + 30))
            let commentLength = Int(Self.u16(data, at + 32))
            let offset = Self.u32(data, at + 42)
            let next = at + 46 + nameLength + extraLength + commentLength
            guard next <= cdOffset + cdSize else { throw ZipError("malformed central directory") }
            guard compressed != 0xFFFF_FFFF, size != 0xFFFF_FFFF, offset != 0xFFFF_FFFF else {
                throw ZipError("zip64 entries are not supported")
            }
            // Names are UTF-8 when flagged (bit 11) and, in every package ATAK
            // writes, ASCII otherwise. A name that isn't valid UTF-8 is refused
            // rather than decoded lossily into something the checks never saw.
            let nameStart = data.startIndex + at + 46
            guard let name = String(data: data.subdata(in: nameStart..<(nameStart + nameLength)), encoding: .utf8) else {
                throw ZipError("an entry name is not valid UTF-8")
            }
            if flags & 0x0001 != 0 { throw ZipError("encrypted entries are not supported: \(name)") }
            entries.append(Entry(name: name, method: method, crc32: crc, compressedSize: Int(compressed),
                                 size: Int(size), localHeaderOffset: Int(offset)))
            at = next
        }
        self.entries = entries
    }

    /// The entry's bytes, inflated, refused past `limit` bytes.
    func contents(of entry: Entry, limit: Int) throws -> Data {
        guard entry.size <= limit else {
            throw ZipError("\(entry.name) exceeds \(limit) bytes")
        }
        let range = try compressedRange(of: entry)
        let out: Data
        switch entry.method {
        case Self.stored:
            guard range.count == entry.size else { throw ZipError("\(entry.name): stored size mismatch") }
            out = slice(range)
        case Self.deflated:
            out = try Self.inflate(data, range, expected: entry.size, name: entry.name)
        default:
            throw ZipError("\(entry.name): compression method \(entry.method) is not supported")
        }
        guard Self.crc32(out) == entry.crc32 else { throw ZipError("\(entry.name): CRC mismatch") }
        return out
    }

    /// The entry inflated into `file`, replacing it, a chunk at a time, as
    /// 5.5 copies a ZipFile stream to a FileOutputStream (#359): refused
    /// past `limit` bytes, at a size other than its header's, or on a CRC
    /// mismatch, and then no file is left.
    func extract(_ entry: Entry, to file: URL, limit: Int) throws {
        guard entry.size <= limit else {
            throw ZipError("\(entry.name) exceeds \(limit) bytes")
        }
        let range = try compressedRange(of: entry)
        let fm = FileManager.default
        try? fm.removeItem(at: file)
        guard fm.createFile(atPath: file.path, contents: nil) else {
            throw ZipError("\(entry.name): cannot create \(file.path)")
        }
        var done = false
        defer { if !done { try? fm.removeItem(at: file) } }
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        var crc = UInt32.max, written = 0
        func emit(_ chunk: Data) throws {
            written += chunk.count
            guard written <= entry.size else {
                throw ZipError("\(entry.name): inflated to more than \(entry.size) declared bytes")
            }
            crc = Self.crc32(chunk, seed: crc)
            try out.write(contentsOf: chunk)
        }
        switch entry.method {
        case Self.stored:
            guard range.count == entry.size else { throw ZipError("\(entry.name): stored size mismatch") }
            var at = range.lowerBound
            while at < range.upperBound {
                let end = min(at + Self.chunk, range.upperBound)
                try emit(slice(at..<end))
                at = end
            }
        case Self.deflated:
            if entry.size > 0 { try Self.inflate(data, range, name: entry.name, into: emit) }
        default:
            throw ZipError("\(entry.name): compression method \(entry.method) is not supported")
        }
        guard written == entry.size else {
            throw ZipError("\(entry.name): inflated to \(written) of \(entry.size) declared bytes")
        }
        guard ~crc == entry.crc32 else { throw ZipError("\(entry.name): CRC mismatch") }
        done = true
    }

    /// The entry's first `count` bytes or fewer, inflated no further: what
    /// reading the start of a ZipFile stream gives (G4.2a's shapefile
    /// check). Unchecked: the CRC covers the whole entry.
    func prefix(of entry: Entry, count: Int) throws -> Data {
        let range = try compressedRange(of: entry)
        let wanted = min(count, entry.size)
        switch entry.method {
        case Self.stored:
            return slice(range.lowerBound..<(range.lowerBound + min(wanted, range.count)))
        case Self.deflated:
            guard wanted > 0, !range.isEmpty else { return Data() }
            var out = Data(count: wanted)
            let written = out.withUnsafeMutableBytes { dst in
                data.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, wanted,
                                              src.bindMemory(to: UInt8.self).baseAddress! + range.lowerBound,
                                              range.count, nil, COMPRESSION_ZLIB)
                }
            }
            return out.prefix(written)
        default:
            throw ZipError("\(entry.name): compression method \(entry.method) is not supported")
        }
    }

    /// Where the entry's compressed bytes lie in `data`, from its local header.
    private func compressedRange(of entry: Entry) throws -> Range<Int> {
        let header = entry.localHeaderOffset
        guard header + 30 <= data.count, Self.u32(data, header) == Self.localHeader else {
            throw ZipError("\(entry.name): malformed local header")
        }
        let start = header + 30 + Int(Self.u16(data, header + 26)) + Int(Self.u16(data, header + 28))
        guard start + entry.compressedSize <= data.count else {
            throw ZipError("\(entry.name) runs past the end of the archive")
        }
        return start..<(start + entry.compressedSize)
    }

    /// A copy of `data`'s bytes at `range` (offsets from its start).
    private func slice(_ range: Range<Int>) -> Data {
        data.subdata(in: (data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound))
    }

    // MARK: - details

    private static let chunk = 1 << 16

    /// Inflates into a buffer one byte larger than the declared size, so an
    /// entry that lies about its size fills the extra byte and is refused.
    private static func inflate(_ data: Data, _ range: Range<Int>, expected: Int, name: String) throws -> Data {
        if expected == 0 { return Data() }
        var out = Data(count: expected + 1)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, expected + 1,
                                          src.bindMemory(to: UInt8.self).baseAddress! + range.lowerBound,
                                          range.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else {
            throw ZipError("\(name): inflated to \(written == expected + 1 ? "more than" : "\(written) of") \(expected) declared bytes")
        }
        return out.prefix(expected)
    }

    /// Inflates `data`'s bytes at `range` a chunk at a time (compression_stream),
    /// handing each chunk to `emit`.
    private static func inflate(_ data: Data, _ range: Range<Int>, name: String,
                                into emit: (Data) throws -> Void) throws {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError("\(name): cannot inflate")
        }
        defer { compression_stream_destroy(stream) }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        try data.withUnsafeBytes { (all: UnsafeRawBufferPointer) in
            stream.pointee.src_ptr = UnsafePointer(all.bindMemory(to: UInt8.self).baseAddress! + range.lowerBound)
            stream.pointee.src_size = range.count
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.pointee.dst_size
                if produced > 0 { try emit(Data(bytes: buffer, count: produced)) }
                switch status {
                case COMPRESSION_STATUS_END:
                    return
                case COMPRESSION_STATUS_OK where produced > 0:
                    continue
                default:
                    throw ZipError("\(name): malformed deflate data")
                }
            }
        }
    }

    private static func findEndOfCentralDirectory(_ b: Data) -> Int? {
        guard b.count >= 22 else { return nil }
        let lowest = max(0, b.count - 22 - 0xFFFF)   // the comment is at most 64 KiB
        var at = b.count - 22
        while at >= lowest {
            if u32(b, at) == endOfCentralDirectory, at + 22 + Int(u16(b, at + 20)) == b.count { return at }
            at -= 1
        }
        return nil
    }

    private static func u16(_ d: Data, _ at: Int) -> UInt16 {
        UInt16(d[d.startIndex + at]) | UInt16(d[d.startIndex + at + 1]) << 8
    }
    private static func u32(_ d: Data, _ at: Int) -> UInt32 { UInt32(u16(d, at)) | UInt32(u16(d, at + 2)) << 16 }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    static func crc32(_ data: Data) -> UInt32 { ~crc32(data, seed: .max) }

    /// The running CRC-32 register after `data`, from `seed` (not inverted:
    /// start at .max, invert at the end).
    static func crc32(_ data: Data, seed: UInt32) -> UInt32 {
        data.reduce(seed) { crc, byte in crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    }
}
