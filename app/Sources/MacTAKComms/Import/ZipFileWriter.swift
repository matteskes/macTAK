// ZipFileWriter.swift — the zip that java.util.zip.ZipOutputStream writes,
// for the data packages the app makes (G4.5b's PlainZipExtractor, and
// G4.5c's export). Entries are deflated (Compression's COMPRESSION_ZLIB is
// raw DEFLATE, zip's method 8), named in UTF-8, with the archive comment
// after the central directory. No zip64: an archive past 4 GB, or with
// more than 65,535 entries, is refused, as ZipArchive refuses to read one.

import Compression
import Foundation

struct ZipFileWriter {
    private var out = Data()
    private var central = Data()
    private var count = 0
    /// ZipOutputStream.setComment.
    var comment = ""

    /// putNextEntry, write and closeEntry: one deflated entry.
    mutating func add(_ name: String, _ data: Data) throws {
        guard count < 0xFFFF, out.count + data.count < 0xFFFF_FFFF else { throw ZipError("too big for a zip without zip64") }
        let body = try Self.deflate(data)
        let crc = ZipArchive.crc32(data)
        let nameBytes = Data(name.utf8)
        let offset = UInt32(out.count)
        let flags: UInt16 = 0x0800              // names are UTF-8
        out.u32(0x0403_4b50); out.u16(20); out.u16(flags); out.u16(8); out.u16(0); out.u16(0x21)
        out.u32(crc); out.u32(UInt32(body.count)); out.u32(UInt32(data.count)); out.u16(UInt16(nameBytes.count))
        out.u16(0)
        out += nameBytes; out += body
        central.u32(0x0201_4b50); central.u16(20); central.u16(20); central.u16(flags); central.u16(8)
        central.u16(0); central.u16(0x21); central.u32(crc); central.u32(UInt32(body.count)); central.u32(UInt32(data.count))
        central.u16(UInt16(nameBytes.count)); central.u16(0); central.u16(0); central.u16(0); central.u16(0)
        central.u32(0); central.u32(offset); central += nameBytes
        count += 1
    }

    /// The finished archive.
    func archive() -> Data {
        var data = out
        let commentBytes = Data(comment.utf8.prefix(0xFFFF))
        data += central
        data.u32(0x0605_4b50); data.u16(0); data.u16(0); data.u16(UInt16(count)); data.u16(UInt16(count))
        data.u32(UInt32(central.count)); data.u32(UInt32(out.count)); data.u16(UInt16(commentBytes.count))
        data += commentBytes
        return data
    }

    private static func deflate(_ data: Data) throws -> Data {
        if data.isEmpty { return Data([0x03, 0x00]) }   // an empty final block
        var buffer = Data(count: data.count + data.count / 16 + 1024)
        let n = buffer.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, dst.count,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { throw ZipError("deflate failed") }
        return buffer.prefix(n)
    }
}

private extension Data {
    mutating func u16(_ v: UInt16) { append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8)]) }
    mutating func u32(_ v: UInt32) { u16(UInt16(v & 0xFFFF)); u16(UInt16(v >> 16)) }
}
