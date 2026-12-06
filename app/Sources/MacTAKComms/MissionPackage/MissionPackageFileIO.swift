// MissionPackageFileIO.swift — ATAK 5.5's data package watcher (G4.5b):
// MissionPackageFileIO's enableFileWatching and its
// MissionPackageDirectoryWatcher (over the file-sharing DirectoryWatcher),
// MissionPackageReceiver.fileUpdateCallback, and ExtractMissionPackageTask.
//
// As 5.5:
// - watching makes tools/datapackage and its files/, incoming/ and
//   transfer/ directories, then watches tools/datapackage for .zip and
//   .dpk files, in any case;
// - at start every such file the file store doesn't know is added to it
//   and handed on, then the store drops the rows of files gone;
// - the watcher is also an import listener for every resolver (5.5's
//   watcher on Android 11 and later): a file a resolver puts under
//   tools/datapackage is heard as written. That is how an imported package
//   reaches it;
// - a file written there that the store already knows is left alone;
//   otherwise it is added, with this client's callsign and its name
//   without the extension, and handed on. A file deleted there leaves the
//   store and is handed on as removed, which today does nothing (5.5
//   updates the Data Packages list, G4.5c);
// - fileUpdateCallback ignores anything under transfer/. A package with a
//   valid manifest is extracted; any other zip is extracted only when it
//   sits in tools/datapackage itself and the non-strict resolver would
//   take it;
// - ExtractMissionPackageTask, off the main thread: always extracts with
//   import, whatever onReceiveImport says. A failed extraction shows
//   "Failed to process Data Package: Failed to extract Data Package", and
//   a package gone before or after it toasts "Failed to extract Data
//   Package: <path>".
//   Then, by the manifest's instructions: ImportDelete deletes the
//   package; ImportNoDelete keeps the extracted manifest in the store and
//   logs "Data Package imported from SD card: <path>". 5.5 then lists it
//   under Data Packages, which comes with G4.5c. NoImport… does neither.
//
// Not as 5.5: Android's FileObserver hears each write as it closes. Here a
// dispatch source on the directory wakes a scan, and a new or changed file
// is handed on once it is the same size and age in two scans a second
// apart, so a file still being copied in waits.

import Foundation
import UniformTypeIdentifiers

public final class MissionPackageFileIO: ImportListener, @unchecked Sendable {
    public enum Operation: Sendable { case add, remove }
    /// "Title", "message": the failed task's alert.
    public typealias Alert = @Sendable (String, String) -> Void

    public let env: MissionPackageEnvironment
    private let registry: ImportResolverCallbackRegistry
    /// This client's callsign, for the store's user name.
    private let callsign: @Sendable () -> String
    public var alert: Alert?
    /// Toast.LENGTH_LONG.
    public var toast: (@Sendable (String) -> Void)?
    /// Called when an extraction has finished, with the package and
    /// whether it worked; for the tests and the Data Packages list.
    public var extracted: (@Sendable (URL, Bool) -> Void)?

    private let queue = DispatchQueue(label: "mactak.datapackage.watcher")
    private var source: DispatchSourceFileSystemObject?
    private var snapshot: [String: FileState] = [:]
    private var scanPending = false
    /// How long a scan waits after the directory changed.
    static let settle: TimeInterval = 1

    private struct FileState: Equatable {
        let size: Int
        let modified: Date
    }

    public init(env: MissionPackageEnvironment, registry: ImportResolverCallbackRegistry,
                callsign: @escaping @Sendable () -> String) {
        self.env = env
        self.registry = registry
        self.callsign = callsign
    }

    deinit { source?.cancel() }

    private var dir: URL { env.missionPackageDir }

    // MARK: - enableFileWatching

    /// enableFileWatching.
    public func enableFileWatching() {
        disableFileWatching()
        let fm = FileManager.default
        for d in [dir, env.filesDir, env.incomingDir, dir.appendingPathComponent("transfer", isDirectory: true)] {
            if (try? fm.createDirectory(at: d, withIntermediateDirectories: true)) == nil {
                NSLog("MissionPackageFileIO: Failed to create Package directory: \(d.path)")
            }
        }
        processDirectory()
        startWatching()
        // now purge out any stale db entries, e.g. files deleted since listening last stopped.
        env.files.purge()
    }

    public func disableFileWatching() {
        source?.cancel()
        source = nil
        registry.unregisterImportListener(self)
    }

    private func startWatching() {
        registry.registerImportListener(self)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else {
            NSLog("MissionPackageFileIO: can't watch \(dir.path)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: queue)
        source.setEventHandler { [weak self] in self?.scheduleScan() }
        source.setCancelHandler { close(fd) }
        queue.sync { snapshot = Self.listing(dir) }
        self.source = source
        source.resume()
    }

    /// processDirectory: every package the store doesn't know yet.
    func processDirectory() {
        for file in Self.files(in: dir) where env.files.fileInfo(for: file) == nil && Self.accept(file) {
            env.files.insertOrReplace(newInfo(file))
            fileUpdateCallback(file, .add)
        }
    }

    /// The watcher's filter: a .zip or a .dpk, in any case.
    static func accept(_ file: URL) -> Bool {
        let name = file.lastPathComponent.lowercased()
        return name.hasSuffix(".zip") || name.hasSuffix(".dpk")
    }

    private func newInfo(_ file: URL) -> FileInfo {
        FileInfo(file: file, userName: callsign(), userLabel: FileNames.stripExtension(file.lastPathComponent),
                 contentType: UTType(filenameExtension: file.pathExtension.lowercased())?.preferredMIMEType,
                 fileMetadata: nil)
    }

    // MARK: - events

    /// onFileImported: a file a resolver sorted into the directory.
    public func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>) {
        guard dst.path.hasPrefix(dir.path) else { return }
        onEvent(.add, dst)
    }

    /// onEvent.
    func onEvent(_ op: Operation, _ file: URL) {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), isDirectory.boolValue { return }
        guard Self.accept(file) else { return }
        switch op {
        case .add:
            if env.files.fileInfo(for: file) != nil {
                NSLog("MissionPackageFileIO: \(file.path) already in FileInfo db")
                return
            }
            if !env.files.insertOrReplace(newInfo(file)) {
                NSLog("MissionPackageFileIO: could NOT insert file, \(file.path), into DB")
            }
        case .remove:
            env.files.delete(file)
        }
        fileUpdateCallback(file, op)
    }

    private func scheduleScan() {
        guard !scanPending else { return }
        scanPending = true
        queue.asyncAfter(deadline: .now() + Self.settle) { [weak self] in
            guard let self else { return }
            scanPending = false
            scan()
        }
    }

    /// The directory as it is now, against the last scan: a file gone is
    /// removed; one new or changed is handed on once it is steady.
    private func scan() {
        let now = Self.listing(dir)
        let before = snapshot
        snapshot = now
        for name in before.keys where now[name] == nil {
            onEvent(.remove, dir.appendingPathComponent(name))
        }
        let unsettled = now.contains { before[$0.key] != $0.value }
        for (name, state) in now where before[name] == state {
            let file = dir.appendingPathComponent(name)
            if env.files.fileInfo(for: file) == nil { onEvent(.add, file) }
        }
        if unsettled { scheduleScan() }
    }

    private static func listing(_ dir: URL) -> [String: FileState] {
        var out: [String: FileState] = [:]
        for file in files(in: dir) {
            let a = try? FileManager.default.attributesOfItem(atPath: file.path)
            out[file.lastPathComponent] = FileState(size: (a?[.size] as? NSNumber)?.intValue ?? 0,
                                                    modified: a?[.modificationDate] as? Date ?? .distantPast)
        }
        return out
    }

    private static func files(in dir: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.sorted().map { dir.appendingPathComponent($0) }.filter {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }

    // MARK: - MissionPackageReceiver.fileUpdateCallback

    func fileUpdateCallback(_ file: URL, _ op: Operation) {
        if file.path.hasPrefix(dir.appendingPathComponent("transfer").path + "/") {
            NSLog("MissionPackageFileIO: ignoring transfer file: \(file.lastPathComponent)")
            return
        }
        guard op == .add else { return }
        // only process VALID fully formed mission packages
        if MissionPackageExtractorFactory.manifest(file) == nil {
            NSLog("MissionPackageFileIO: encountered a zip file that is not a datapackage: \(file.lastPathComponent)")
            // if this is a plain old zip file and is not any other sorter
            let sorter = ImportMissionV1PackageResolver(destinationDir: dir, displayName: "Data Package", strict: false)
            env.prepare(sorter)
            defer { env.cleanup([sorter]) }
            guard file.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path,
                  sorter.match(file) else { return }
            NSLog("MissionPackageFileIO: the file was placed in the datapackage directory, so treat it as such: \(file.lastPathComponent)")
        }
        let task = ExtractMissionPackageTask(file, io: self)
        Task.detached(priority: .utility) { task.run() }
    }
}

/// ExtractMissionPackageTask.
struct ExtractMissionPackageTask: Sendable {
    let zip: URL
    let io: MissionPackageFileIO

    init(_ zip: URL, io: MissionPackageFileIO) {
        self.zip = zip
        self.io = io
    }

    func run() {
        let env = io.env
        guard MissionPackageExtractorFactory.isFile(zip) else {
            // 5.5's task ends without a manifest and toasts
            NSLog("ExtractMissionPackageTask: Package does not exist: \(zip.path)")
            io.toast?("Failed to extract Data Package: \(zip.path)")
            io.extracted?(zip, false)
            return
        }
        guard let manifest = MissionPackageExtractorFactory.extract(zip, env: env, doImport: true), manifest.isValid else {
            NSLog("ExtractMissionPackageTask: Failed to extract: \(zip.path)")
            io.alert?("Failed to process Data Package", "Failed to extract Data Package")
            io.extracted?(zip, false)
            return
        }
        let packageFile = URL(fileURLWithPath: manifest.path)
        guard MissionPackageExtractorFactory.isFile(packageFile) else {
            NSLog("ExtractMissionPackageTask: Failed to extract Package: \(zip.path)")
            io.toast?("Failed to extract Data Package: \(zip.path)")
            io.extracted?(zip, false)
            return
        }
        switch manifest.importInstructions {
        case .importDelete:
            NSLog("ExtractMissionPackageTask: Auto imported/deleted Package: \(zip.path)")
            if MissionPackageExtractorFactory.isFile(zip) { try? FileManager.default.removeItem(at: zip) }
        case .importNoDelete:
            if var info = env.files.fileInfo(for: packageFile) {
                info.fileMetadata = manifest.toXml(local: true)
                env.files.insertOrReplace(info)
            } else {
                NSLog("ExtractMissionPackageTask: Unable to update local manifest for: \(manifest.path)")
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: packageFile.path)[.size] as? NSNumber)?
                .intValue ?? 0
            env.files.insertLog(.import, name: manifest.name ?? "",
                                description: "Data Package imported from SD card: \(manifest.path)", size: size)
        case .noImportDelete, .noImportNoDelete:
            break
        }
        io.extracted?(zip, true)
    }
}
