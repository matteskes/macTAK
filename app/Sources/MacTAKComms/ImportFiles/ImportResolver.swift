// ImportResolver.swift — ATAK 5.5's gov.tak.api.importfiles.ImportResolver
// (takkernel shared), ported to Swift (G4.1b). A resolver matches a file,
// then sorts it: copies, moves or leaves it under its destination
// directory, and tells its listeners. What happens to the file next (the
// overlay store parsing it, say) hangs off those listeners.
//
// As 5.5:
// - IMPORT_COPY beats IMPORT_MOVE, which beats IMPORT_INPLACE; with none
//   of them the file is used in place. A directory is always used in place.
// - A move that fails falls back to a copy. A copy or move over a file
//   already at the destination replaces it (Java's File.renameTo and
//   FileSystemUtils.copyFile do).
// - getDestinationPath appends the extension when the name doesn't end in
//   it, case-sensitively: "A.KML" goes to "A.KML.kml".
// - onFileSorted tells the file-sorted listeners when the resolver has a
//   content and MIME type (always, in 5.5), then the import listeners.
//
// Not as 5.5: `fileSorted` is the resolver's, not a ThreadLocal. 5.5 makes
// a new resolver list for each task (GetKernelSorters), and so does
// macTAK, so no two threads sort with one resolver. Listener sets keep the
// order they were added in; 5.5's are hash sets, in no set order.

import Foundation

open class ImportResolver: @unchecked Sendable {
    /// 5.5's SortFlags.
    public enum SortFlag: Hashable, Sendable, CaseIterable {
        /// Show notifications about the import.
        case showNotifications
        /// Zoom to the file once it is imported.
        case zoomToFile
        /// Import the file hidden.
        case hideFile
        /// Leave the file where it is.
        case importInPlace
        /// Move the file to the destination, copying if the move fails.
        case importMove
        /// Copy the file to the destination.
        case importCopy
    }

    /// What the file-sorted listeners hear (5.5's FileSortedNotification).
    public struct FileSortedNotification: Sendable {
        public let contentType: String
        public let mimeType: String
        /// `file://` URIs of the original and the sorted file.
        public let srcUri: String
        public let dstUri: String
        public let sortFlags: Set<SortFlag>
    }

    /// The extension it matches (".kml"), or nil for none.
    public let ext: String?
    public let destinationDir: URL?
    public let displayableName: String
    /// The content and MIME type a sorted file is imported as.
    open var contentType: String { "" }
    open var mimeType: String { "" }

    private let lock = NSLock()
    private var matchListeners: [any MatchListener] = []
    private var beginImportListeners: [any BeginImportListener] = []
    private var fileSortedListeners: [any FileSortedListener] = []
    private var importListeners: [any ImportListener] = []
    /// Whether the last beginImport sorted the file.
    public private(set) var fileSorted = false

    public init(ext: String?, destinationDir: URL?, displayName: String?) {
        self.ext = ext
        self.destinationDir = destinationDir
        self.displayableName = displayName.flatMap { $0.isEmpty ? nil : $0 } ?? String(describing: Self.self)
    }

    // MARK: - matching

    /// Whether this resolver takes `file`: by default, its name ends in the
    /// extension, in any case.
    open func match(_ file: URL) -> Bool {
        guard let ext, !ext.isEmpty else { return false }
        return file.lastPathComponent.lowercased().hasSuffix(ext)
    }

    /// Trims the resolvers that matched `file` (the list is changed in
    /// place). None does by default.
    open func filterFoundResolvers(_ resolvers: inout [ImportResolver], file: URL) {}

    /// Whether `match` and `beginImport` take directories.
    open var directoriesSupported: Bool { false }

    // MARK: - sorting

    /// Sorts `file` as `flags` say; false when it couldn't.
    open func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        fileSorted = false
        guard let dest = destinationPath(for: file) else { return false }
        let fm = FileManager.default
        let parent = dest.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            do {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            } catch {
                return false
            }
        }
        var isDirectory: ObjCBool = false
        _ = fm.fileExists(atPath: file.path, isDirectory: &isDirectory)

        if !isDirectory.boolValue && flags.contains(.importCopy) {
            do {
                if file.path != dest.path { try Self.copy(file, to: dest) }
            } catch {
                return false
            }
            onFileSorted(src: file, dst: dest, flags: flags)
            return true
        } else if !isDirectory.boolValue && flags.contains(.importMove) {
            if file.path != dest.path && rename(file.path, dest.path) != 0 {
                do { try Self.copy(file, to: dest) } catch { return false }
            }
            guard fm.fileExists(atPath: dest.path) else { return false }
            onFileSorted(src: file, dst: dest, flags: flags)
            return true
        } else {
            onFileSorted(src: file, dst: file, flags: flags)
            return true
        }
    }

    /// Resolver-specific cleanup after a sort; none by default.
    open func finalizeImport() {}

    /// Where a copy or move puts `file`: the destination directory, with the
    /// extension appended when the name doesn't end in it.
    open func destinationPath(for file: URL) -> URL? {
        var name = file.lastPathComponent
        if let ext, !ext.isEmpty, !name.hasSuffix(ext) { name += ext }
        return (destinationDir ?? file.deletingLastPathComponent()).appendingPathComponent(name)
    }

    /// Called once the file is in place; tells the listeners.
    open func onFileSorted(src: URL, dst: URL, flags: Set<SortFlag>) {
        fileSorted = true
        notifyFileSortedListeners(src: src, dst: dst, flags: flags)
        notifyImportListeners(src: src, dst: dst, flags: flags)
    }

    /// What 5.5's content checks read: one read of a `characters`-long char
    /// buffer through an InputStreamReader (UTF-8), so the file's first
    /// `characters` characters; nil when the file can't be read or is empty.
    static func leadingText(of file: URL, characters: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // a UTF-8 character is at most 4 bytes
        guard let data = try? handle.read(upToCount: characters * 4), !data.isEmpty else { return nil }
        return String(String(decoding: data, as: UTF8.self).prefix(characters))
    }

    /// java.util.zip.ZipFile on `file`: nil when it doesn't exist or isn't a
    /// zip 5.5 could open.
    static func zipArchive(_ file: URL) -> ZipArchive? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return try? ZipArchive(data: data)
    }

    /// FileSystemUtils.copyFile: replaces what is at `dest`.
    static func copy(_ src: URL, to dest: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: src, to: dest)
    }

    // MARK: - listeners

    @discardableResult
    public func notifyMatchListeners(_ file: URL) -> Bool {
        var ok = true
        for l in withLock({ matchListeners }) { ok = l.onMatch(file) && ok }
        return ok
    }

    @discardableResult
    public func notifyBeginImportListeners(_ file: URL, flags: Set<SortFlag>, opaque: Any?) -> Bool {
        var ok = true
        for l in withLock({ beginImportListeners }) { ok = l.onBeginImport(file, flags: flags, opaque: opaque) && ok }
        return ok
    }

    public func notifyFileSortedListeners(src: URL, dst: URL, flags: Set<SortFlag>) {
        let n = FileSortedNotification(contentType: contentType, mimeType: mimeType,
                                       srcUri: src.absoluteString, dstUri: dst.absoluteString, sortFlags: flags)
        for l in withLock({ fileSortedListeners }) { l.onFileSorted(n) }
    }

    public func notifyImportListeners(src: URL, dst: URL, flags: Set<SortFlag>) {
        for l in withLock({ importListeners }) { l.onFileImported(src: src, dst: dst, flags: flags) }
    }

    public func addMatchListener(_ l: any MatchListener) { withLock { Self.add(l, to: &matchListeners) } }
    public func addBeginImportListener(_ l: any BeginImportListener) { withLock { Self.add(l, to: &beginImportListeners) } }
    public func addFileSortedListener(_ l: any FileSortedListener) { withLock { Self.add(l, to: &fileSortedListeners) } }
    public func addFileImportedListener(_ l: any ImportListener) { withLock { Self.add(l, to: &importListeners) } }
    public func removeMatchListener(_ l: any MatchListener) { withLock { Self.remove(l, from: &matchListeners) } }
    public func removeBeginImportListener(_ l: any BeginImportListener) {
        withLock { Self.remove(l, from: &beginImportListeners) }
    }
    public func removeFileSortedListener(_ l: any FileSortedListener) { withLock { Self.remove(l, from: &fileSortedListeners) } }
    public func removeFileImportedListener(_ l: any ImportListener) { withLock { Self.remove(l, from: &importListeners) } }
    /// getMatchListeners.
    public var matchListenerList: [any MatchListener] { withLock { matchListeners } }
    public func hasFileImportedListener(_ l: any ImportListener) -> Bool {
        withLock { importListeners.contains { $0 === l } }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private static func add<L>(_ l: L, to list: inout [L]) {
        let o = l as AnyObject
        if !list.contains(where: { ($0 as AnyObject) === o }) { list.append(l) }
    }

    private static func remove<L>(_ l: L, from list: inout [L]) {
        let o = l as AnyObject
        list.removeAll { ($0 as AnyObject) === o }
    }
}

/// 5.5's ImportResolver.MatchListener.
public protocol MatchListener: AnyObject {
    func onMatch(_ file: URL) -> Bool
}

/// 5.5's ImportResolver.BeginImportListener: only some resolvers fire it.
public protocol BeginImportListener: AnyObject {
    func onBeginImport(_ file: URL, flags: Set<ImportResolver.SortFlag>, opaque: Any?) -> Bool
}

/// 5.5's ImportResolver.FileSortedListener.
public protocol FileSortedListener: AnyObject {
    func onFileSorted(_ notification: ImportResolver.FileSortedNotification)
}

/// 5.5's ImportResolver.ImportListener: a file finished sorting.
public protocol ImportListener: AnyObject {
    func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>)
}
