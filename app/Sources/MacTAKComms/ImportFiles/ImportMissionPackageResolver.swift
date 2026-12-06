// ImportMissionPackageResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportMissionPackageResolver, with its V1 (.zip) and V2 (.dpk)
// subclasses, and the app's MissionPackageCallback (G4.5b).
//
// As 5.5:
// - GetKernelSorters has three: V1 and V2 strict after the zipped
//   shapefile resolver, and V1 non-strict last of all. Each is "Data
//   Package", content type "Data Package", MIME application/zip, sorting
//   into tools/datapackage;
// - the resolver matches its extension, in any case, and then asks its
//   MissionPackageMatchListeners, any of which may say yes. The callback
//   says yes for a strict one when the zip holds a valid manifest, and for
//   the non-strict one when the file is a zip that no other resolver in a
//   fresh GetKernelSorters list matches;
// - a strict one that matched is the only resolver used
//   (filterFoundResolvers);
// - its sort first tells its begin-import listeners, giving them the
//   resolver. The callback deletes a file already at the destination and
//   adds IMPORT_COPY to the flags; its answer is ignored. Then the base
//   class copies the package into tools/datapackage, where the data
//   package watcher (MissionPackageFileIO) hears of it and extracts it.
//
// Not as 5.5: the callback can't add to the caller's flags, which Swift
// passes by value, so it asks the resolver to (`addSortFlag`). And the
// file it deletes is also dropped from the watcher's file store, which on
// Android its FileObserver's DELETE event does.

import Foundation

public class ImportMissionPackageResolver: ImportResolver, @unchecked Sendable {
    public let strict: Bool
    private var extraFlags: Set<SortFlag> = []

    override public var contentType: String { "Data Package" }
    override public var mimeType: String { "application/zip" }

    fileprivate init(ext: String, destinationDir: URL?, displayName: String, strict: Bool) {
        self.strict = strict
        super.init(ext: ext, destinationDir: destinationDir, displayName: displayName)
    }

    override public func filterFoundResolvers(_ resolvers: inout [ImportResolver], file: URL) {
        // mission packages that are well-formed are mission packages
        if strict {
            NSLog("ImportMissionPackageResolver: proper mission package detected: \(file.lastPathComponent)")
            resolvers = [self]
        }
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        var matched = false
        for l in matchListenerList {
            if let l = l as? MissionPackageMatchListener, l.onMatch(self, file: file) { matched = true }
        }
        return matched
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        extraFlags = []
        _ = notifyBeginImportListeners(file, flags: flags, opaque: self)
        return super.beginImport(file, flags: flags.union(extraFlags))
    }

    /// A begin-import listener's addition to this sort's flags.
    public func addSortFlag(_ flag: SortFlag) { extraFlags.insert(flag) }
}

/// ImportMissionPackageResolver.ImportMissionV1PackageResolver: a .zip.
public final class ImportMissionV1PackageResolver: ImportMissionPackageResolver, @unchecked Sendable {
    public init(destinationDir: URL?, displayName: String, strict: Bool) {
        super.init(ext: ".zip", destinationDir: destinationDir, displayName: displayName, strict: strict)
    }
}

/// ImportMissionPackageResolver.ImportMissionV2PackageResolver: a .dpk.
public final class ImportMissionV2PackageResolver: ImportMissionPackageResolver, @unchecked Sendable {
    public init(destinationDir: URL?, displayName: String, strict: Bool) {
        super.init(ext: ".dpk", destinationDir: destinationDir, displayName: displayName, strict: strict)
    }
}

/// ImportMissionPackageResolver.MissionPackageMatchListener.
public protocol MissionPackageMatchListener: MatchListener {
    func onMatch(_ resolver: ImportMissionPackageResolver, file: URL) -> Bool
}

/// The app's MissionPackageCallback.
public final class MissionPackageCallback: BeginImportListener, MissionPackageMatchListener, @unchecked Sendable {
    /// A fresh GetKernelSorters list, and cleanupResolvers.
    private let kernelSorters: () -> [ImportResolver]
    private let cleanup: ([ImportResolver]) -> Void
    /// The data package watcher's file store, when the app has one.
    private let files: () -> FileInfoStore?

    public init(kernelSorters: @escaping () -> [ImportResolver], cleanup: @escaping ([ImportResolver]) -> Void,
                files: @escaping () -> FileInfoStore?) {
        self.kernelSorters = kernelSorters
        self.cleanup = cleanup
        self.files = files
    }

    public func onBeginImport(_ file: URL, flags: Set<ImportResolver.SortFlag>, opaque: Any?) -> Bool {
        guard let resolver = opaque as? ImportMissionPackageResolver else { return false }
        if let dest = resolver.destinationPath(for: file), MissionPackageExtractorFactory.isFile(dest) {
            // Delete existing to be overwritten
            try? FileManager.default.removeItem(at: dest)
            files()?.delete(dest)
        }
        resolver.addSortFlag(.importCopy)
        return false
    }

    public func onMatch(_ resolver: ImportMissionPackageResolver, file: URL) -> Bool {
        if resolver.strict {
            // it is a .zip, now lets see if it is a Mission Package manifest
            return MissionPackageExtractorFactory.hasManifest(file)
        }
        // just ensure it is a valid zip
        guard MissionPackageExtractorFactory.isFile(file) else {
            NSLog("MissionPackageCallback: File does not exist: \(file.path)")
            return false
        }
        guard ImportResolver.zipArchive(file) != nil else { return false }
        let sorters = kernelSorters()
        defer { cleanup(sorters) }
        for sorter in sorters where !(sorter is ImportMissionPackageResolver) {
            if sorter.match(file) {
                NSLog("MissionPackageCallback: file is already another type of file [\(sorter.displayableName)], cannot be just a plain old zip file: \(file.lastPathComponent)")
                return false
            }
        }
        return true
    }

    public func onMatch(_ file: URL) -> Bool { false }
}
