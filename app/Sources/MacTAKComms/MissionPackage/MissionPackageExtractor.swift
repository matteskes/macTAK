// MissionPackageExtractor.swift — ATAK 5.5's com.atakmap.android.
// missionpackage.file MissionPackageExtractorFactory, MissionPackageExtractor
// and PlainZipExtractor (G4.5b): a data package's contents, unpacked and
// imported.
//
// As 5.5:
// - a package with an entry whose name ends MANIFEST/manifest.xml, holding
//   a valid manifest, is extracted by its manifest; any other zip is first
//   rewritten into one (PlainZipExtractor), in place of the original;
// - each content, in the manifest's order: an invalid or ignored one, or
//   one whose entry isn't in the zip, is skipped; a CoT one is read and
//   kept for later; any other goes to the event processor's handlers
//   (MissionPackageEventHandlers.swift), whose failure skips that content;
// - then the CoT events are imported, those that defer once more at the
//   end, as 5.5 hands them to CotMapComponent.processCotEvent with "from"
//   MissionPackage: the map's importers take them, chat and Network
//   Resources don't;
// - tools/datapackage/files/<uid> is removed when nothing was left in it,
//   and each resolver that sorted a file is finalized;
// - entries are found under the manifest's own directory (getZipPath),
//   except a shapefile's member files, which 5.5 looks up by their bare
//   entry names.
//
// A rewritten plain zip is named after the zip's whole file name ("a.zip"),
// as 5.5's getUniqueName(zipFile.getName()) names it: cut to 30 characters,
// sanitized, and numbered "-1" … "-200" while the file store holds a
// package of that label. Its .cot entries must pass ImportCotResolver's
// isCoT and give a uid, or they are dropped; a MANIFEST/ directory in it is
// dropped.
//
// Not as 5.5: each entry is capped at 1 GB inflated, as a zipped DTED cell
// is (DTEDZCallback.entryLimit); a larger one is skipped.

import Foundation

/// What extraction needs from the app: where atak/ is, the resolvers, and
/// the map.
public final class MissionPackageEnvironment: @unchecked Sendable {
    /// FileSystemUtils.getRoot().
    public let atakRoot: URL
    /// ImportFilesTask.GetKernelSorters(context, false), and
    /// cleanupResolvers.
    let kernelSorters: () -> [ImportResolver]
    let cleanup: ([ImportResolver]) -> Void
    /// initImportResolver, for a resolver made on its own.
    let prepare: (ImportResolver) -> Void
    /// The packages' file store (MissionPackageUtils.getUniqueName).
    public let files: FileInfoStore
    /// CotMapComponent.processCotEvent with "from" MissionPackage.
    public var importCot: (@Sendable (String) -> ImportResult)?
    /// MapGroup.deepFindUID: whether a map item has that uid.
    public var hasMapItem: (@Sendable (String) -> Bool)?
    /// CotEventFactory.createCotEvent(deepFindItem(uid)): the item's CoT as
    /// it is now, nil when there is no such item (G4.5c).
    public var exportCot: (@Sendable (String) -> String?)?
    /// What a package's list shows for a map item: its type and
    /// ATAKUtilities.getDisplayName; nil when there is no such item.
    public var describeMapItem: (@Sendable (String) -> MapItemDescription?)?
    /// How many points a route has (MissionPackageManifest.estimateMapItemSize).
    public var routePoints: (@Sendable (String) -> Int?)?
    /// A route's points' uids, whose attachments go with it
    /// (MissionPackageMapOverlay.addMapItems); nil for anything but a route.
    public var routePointUIDs: (@Sendable (String) -> [String]?)?
    /// URIContentManager.getHandler(file): what the app's content handler
    /// for a file says of it; nil when none handles it.
    public var fileContent: (@Sendable (URL) -> FileContentInfo?)?

    public init(atakRoot: URL, resolvers: ImportResolvers, files: FileInfoStore) {
        self.atakRoot = atakRoot
        self.files = files
        kernelSorters = { [weak resolvers] in resolvers?.kernelSorters() ?? [] }
        cleanup = { [weak resolvers] in resolvers?.cleanup($0) }
        prepare = { [weak resolvers] in resolvers?.initImportResolver($0) }
    }

    /// MissionPackageFileIO.getMissionPackagePath: tools/datapackage.
    public var missionPackageDir: URL {
        atakRoot.appendingPathComponent("tools/datapackage", isDirectory: true)
    }

    /// getMissionPackageFilesPath: tools/datapackage/files.
    public var filesDir: URL { missionPackageDir.appendingPathComponent("files", isDirectory: true) }

    /// getMissionPackageIncomingDownloadPath: tools/datapackage/incoming.
    public var incomingDir: URL { missionPackageDir.appendingPathComponent("incoming", isDirectory: true) }
}

enum MissionPackageExtractorFactory {
    /// What one entry can be at most, inflated.
    static let entryLimit = 1 << 30
    /// MissionPackageUtils.MAX_MISSIONPACKAGE_NAMELENGTH.
    static let maxNameLength = 30

    /// Extract: the package's manifest once extracted, nil when it couldn't be.
    static func extract(_ zip: URL, env: MissionPackageEnvironment, doImport: Bool) -> MissionPackageManifest? {
        do {
            if hasManifest(zip) {
                return try MissionPackageExtractor.extract(zip, env: env, doImport: doImport)
            }
            return PlainZipExtractor.extract(zip, env: env, doImport: doImport)
        } catch {
            NSLog("MissionPackageExtractorFactory: Failed to Extract: \(zip.path)")
            return nil
        }
    }

    static func hasManifest(_ zip: URL) -> Bool { manifest(zip) != nil }

    /// getManifest: the first entry ending MANIFEST/manifest.xml, read as
    /// UTF-8 and valid; nil otherwise.
    static func manifest(_ zip: URL) -> MissionPackageManifest? {
        guard isFile(zip) else {
            NSLog("MissionPackageExtractorFactory: Zip does not exist: \(zip.path)")
            return nil
        }
        guard let archive = ImportResolver.zipArchive(zip),
              let entry = archive.entries.first(where: { $0.name.hasSuffix(MissionPackageManifest.manifestXML) }),
              let data = try? archive.contents(of: entry, limit: entryLimit) else {
            NSLog("MissionPackageExtractorFactory: Manifest does not exist: \(zip.path)")
            return nil
        }
        let xml = String(decoding: data, as: UTF8.self)
        guard !xml.isEmpty else {
            NSLog("MissionPackageExtractorFactory: Manifest does not exist: \(zip.path)")
            return nil
        }
        guard var manifest = MissionPackageManifest.fromXml(xml, path: zip.path), manifest.isValid else {
            NSLog("MissionPackageExtractorFactory: Failed to de-serialize manifest")
            return nil
        }
        manifest.setManifestLocation(entry.name)
        return manifest
    }

    static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// getUniqueName.
    static func uniqueName(_ name: String, files: FileInfoStore) -> String {
        var name = name.isEmpty ? "Data Package" : name
        if name.count > maxNameLength { name = String(name.prefix(maxNameLength)) }
        name = FileNames.sanitizeFilename(name)
        if files.fileInfo(userLabel: name) == nil { return name }
        for index in 1...200 {
            let candidate = "\(name)-\(index)"
            if files.fileInfo(userLabel: candidate) == nil { return candidate }
        }
        // 5.5 falls back to a random UUID
        return UUID().uuidString
    }
}

enum MissionPackageExtractor {
    struct ExtractError: Error { let message: String }

    /// extract: throws when the package is missing or has no valid manifest.
    static func extract(_ file: URL, env: MissionPackageEnvironment, doImport: Bool) throws -> MissionPackageManifest {
        guard MissionPackageExtractorFactory.isFile(file) else {
            throw ExtractError(message: "Package does not exist: \(file.path)")
        }
        guard var manifest = MissionPackageExtractorFactory.manifest(file) else {
            throw ExtractError(message: "Zip does not contain a valid manifest: \(file.path)")
        }
        manifest.path = file.path
        guard let zip = ImportResolver.zipArchive(file) else { return manifest }
        if manifest.contents.isEmpty {
            NSLog("MissionPackageExtractor: Manifest has no contents: \(manifest.name ?? "")")
            return manifest
        }
        var sorters: [ImportResolver] = []
        defer { env.cleanup(sorters) }
        if doImport { sorters = env.kernelSorters() }
        let processor = MissionPackageEventProcessor(env: env)
        var cotXml: [String] = []
        for index in manifest.contents.indices {
            let content = manifest.contents[index]
            guard content.isValid else { continue }
            if content.ignore {
                NSLog("MissionPackageExtractor: Skipping ignore content: \(content.manifestUid)")
                continue
            }
            guard let entry = zip.entry(named: manifest.zipPath(content.manifestUid)) else {
                NSLog("MissionPackageExtractor: Package does not contain manifest content: \(content.manifestUid)")
                continue
            }
            if content.isCoT {
                if let xml = extractCoTContent(&manifest.contents[index], entry: entry, zip: zip) {
                    cotXml.append(xml)
                }
            } else {
                do {
                    _ = try processor.extract(&manifest, index: index, zip: zip, sorters: sorters)
                } catch {
                    NSLog("MissionPackageExtractor: Failed to extract File: \(content.manifestUid)")
                }
            }
        }
        // 1st pass - import CoT events; 2nd pass - the deferred ones
        let deferred = cotXml.filter { handleCoT($0, env: env) == .deferred }
        for xml in deferred { _ = handleCoT(xml, env: env) }
        // clean up unzip dir if necessary
        if let uid = manifest.uid {
            let unzipDir = env.filesDir.appendingPathComponent(uid, isDirectory: true)
            if let files = try? FileManager.default.contentsOfDirectory(atPath: unzipDir.path), files.isEmpty {
                try? FileManager.default.removeItem(at: unzipDir)
            }
        }
        for sorter in sorters where sorter.fileSorted { sorter.finalizeImport() }
        return manifest
    }

    /// ExtractCoTContent: the event's text, when it is CoT with a uid; the
    /// content gets that uid and the isCoT flag.
    static func extractCoTContent(_ content: inout MissionPackageContent, entry: ZipArchive.Entry,
                                  zip: ZipArchive) -> String? {
        guard let data = try? zip.contents(of: entry, limit: MissionPackageExtractorFactory.entryLimit) else {
            NSLog("MissionPackageExtractor: Failed to extract CoT: \(content.manifestUid)")
            return nil
        }
        let event = String(decoding: data, as: UTF8.self)
        guard !event.isEmpty, ImportCotResolver.isCoT(event) else {
            NSLog("MissionPackageExtractor: Failed to extract CoT: \(content.manifestUid)")
            return nil
        }
        let uid = xmlAttribute(event, "uid")
        guard !uid.isEmpty else {
            NSLog("MissionPackageExtractor: Failed to extract CoT: \(content.manifestUid)")
            return nil
        }
        content.parameters.set(MissionPackageContent.parameterUID, uid)
        content.parameters.set(MissionPackageContent.parameterLocalIsCoT, "true")
        return event
    }

    /// handleCoT.
    static func handleCoT(_ xml: String, env: MissionPackageEnvironment) -> ImportResult {
        env.importCot?(xml) ?? .failure
    }

    /// GetXmlAttribute: the text after the first `name=` past the start,
    /// up to the nearer of its closing quote marks; empty when there is
    /// none.
    static func xmlAttribute(_ xml: String, _ name: String) -> String {
        let chars = Array(xml.utf16)
        let key = Array((name + "=").utf16)
        guard let start = indexOf(chars, key, from: 0), start > 0 else { return "" }
        let from = start + name.utf16.count + 2
        var end = indexOf(chars, Array("'".utf16), from: from) ?? -1
        let end2 = indexOf(chars, Array("\"".utf16), from: from) ?? -1
        if end < 0 { end = end2 }
        if end2 < end && end2 > 0 { end = end2 }
        guard end > 0, from <= end else { return "" }
        return String(decoding: chars[from..<end], as: UTF16.self)
    }

    private static func indexOf(_ chars: [UInt16], _ needle: [UInt16], from: Int) -> Int? {
        guard !needle.isEmpty, from >= 0, chars.count >= needle.count else { return nil }
        var i = from
        while i + needle.count <= chars.count {
            if Array(chars[i..<(i + needle.count)]) == needle { return i }
            i += 1
        }
        return nil
    }

    /// ExtractFile (G4.5c2): one file content written back to its local
    /// path, from the package's entry for it; false when the package, the
    /// local path or the entry is missing, or the write fails.
    public static func extractFile(_ manifest: MissionPackageManifest, from zipFile: URL,
                                   content: MissionPackageContent) -> Bool {
        guard MissionPackageExtractorFactory.isFile(zipFile) else {
            NSLog("MissionPackageExtractor: Package does not exist: \(zipFile.path)")
            return false
        }
        guard let path = content.parameters[MissionPackageContent.parameterLocalPath], !path.isEmpty else {
            NSLog("MissionPackageExtractor: Package content invalid local path for content: \(content.manifestUid)")
            return false
        }
        guard let zip = ImportResolver.zipArchive(zipFile),
              let entry = zip.entry(named: manifest.zipPath(content.manifestUid)) else {
            NSLog("MissionPackageExtractor: Package does not contain File: \(content.manifestUid)")
            return false
        }
        do {
            try unzip(entry, from: zip, to: URL(fileURLWithPath: path))
            return true
        } catch {
            NSLog("MissionPackageExtractor: Failed to extract file: \(path)")
            return false
        }
    }

    /// ExtractCoT (G4.5c2): a map item content's event text from the
    /// package, imported first when `broadcast` is set (handleCoT); nil when
    /// the package, the content's uid or its entry is missing, or the entry
    /// is empty. With no manifest the entry is looked up by its bare name.
    public static func extractCoT(_ zipFile: URL, manifest: MissionPackageManifest?,
                                  content: MissionPackageContent, broadcast: Bool,
                                  env: MissionPackageEnvironment) -> String? {
        guard MissionPackageExtractorFactory.isFile(zipFile) else {
            NSLog("MissionPackageExtractor: Package does not exist: \(zipFile.path)")
            return nil
        }
        guard content.isValid else {
            NSLog("MissionPackageExtractor: Package content invalid for zip: \(zipFile.path)")
            return nil
        }
        guard let uid = content.parameters[MissionPackageContent.parameterUID], !uid.isEmpty else {
            NSLog("MissionPackageExtractor: Package content invalid UID for content: \(content.manifestUid)")
            return nil
        }
        let name = manifest.map { $0.zipPath(content.manifestUid) } ?? content.manifestUid
        guard let zip = ImportResolver.zipArchive(zipFile), let entry = zip.entry(named: name) else {
            NSLog("MissionPackageExtractor: Package does not contain CoT UID: \(uid)")
            return nil
        }
        guard let data = try? zip.contents(of: entry, limit: MissionPackageExtractorFactory.entryLimit) else {
            NSLog("MissionPackageExtractor: Failed to extract CoT with UID: \(uid)")
            return nil
        }
        let event = String(decoding: data, as: UTF8.self)
        guard !event.isEmpty else {
            NSLog("MissionPackageExtractor: Failed to unzip CoT with UID: \(uid)")
            return nil
        }
        if broadcast { _ = handleCoT(event, env: env) }
        return event
    }

    /// Whether `file` is inside `dir` (and isn't `dir` itself), after "."
    /// and ".." are resolved; compared by path component, so /a/bc isn't
    /// inside /a/b. Lexical: nothing a package writes is a symlink.
    static func isInside(_ file: URL, _ dir: URL) -> Bool {
        let filePath = file.standardizedFileURL.pathComponents
        let dirPath = dir.standardizedFileURL.pathComponents
        return filePath.count > dirPath.count && Array(filePath.prefix(dirPath.count)) == dirPath
    }

    /// UnzipFile: the entry written to `file`, its directories made; one
    /// already there is replaced (5.5's renameIfExists is false here).
    static func unzip(_ entry: ZipArchive.Entry, from zip: ZipArchive, to file: URL) throws {
        let parent = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let data = try zip.contents(of: entry, limit: MissionPackageExtractorFactory.entryLimit)
        try data.write(to: file)
    }
}

enum PlainZipExtractor {
    /// extract: the zip rewritten as a package in place, then extracted.
    static func extract(_ inZip: URL, env: MissionPackageEnvironment, doImport: Bool) -> MissionPackageManifest? {
        guard MissionPackageExtractorFactory.isFile(inZip) else {
            NSLog("PlainZipExtractor: Cannot extract missing file: \(inZip.path)")
            return nil
        }
        let outZip = env.incomingDir.appendingPathComponent(UUID().uuidString)
        var manifest = MissionPackageManifest(
            name: MissionPackageExtractorFactory.uniqueName(inZip.lastPathComponent, files: env.files), dir: nil)
        let writer = ZipFileWriter()
        if let zin = ImportResolver.zipArchive(inZip) {
            for entry in zin.entries {
                // OMIT: a directory, or anything in the MANIFEST directory
                if entry.isDirectory || entry.name.lowercased().hasPrefix(MissionPackageManifest.manifestPath.lowercased() + "/") {
                    continue
                }
                var content = MissionPackageContent(entry.name)
                do {
                    let data = try zin.contents(of: entry, limit: MissionPackageExtractorFactory.entryLimit)
                    if entry.name.lowercased().hasSuffix(".cot") {
                        let event = String(decoding: data, as: UTF8.self)
                        guard !event.isEmpty else { throw ZipError("Failed to unzip CoT Content: \(entry.name)") }
                        guard ImportCotResolver.isCoT(event) else {
                            throw ZipError("Skipping invalid CoT Content: \(entry.name)")
                        }
                        let uid = MissionPackageExtractor.xmlAttribute(event, "uid")
                        guard !uid.isEmpty else { throw ZipError("Failed to unzip CoT UID: \(entry.name)") }
                        content.parameters.set(MissionPackageContent.parameterUID, uid)
                        content.parameters.set(MissionPackageContent.parameterLocalIsCoT, "true")
                        try writer.add(content.manifestUid, Data(event.utf8))
                    } else if !entry.name.hasSuffix(MissionPackageManifest.manifestXML) {
                        try writer.add(content.manifestUid, data)
                    } else {
                        NSLog("PlainZipExtractor: Skipping FILE: \(entry.name)")
                    }
                    manifest.addContent(content)
                } catch {
                    NSLog("PlainZipExtractor: Failed to add Entry: \(entry.name)")
                }
            }
        }
        do {
            // MissionPackageBuilder.AddManifest
            let xml = manifest.toXml(local: false)
            guard !xml.isEmpty else { throw ZipError("Failed to serialize manifest") }
            writer.comment = "Created by ATAK. Mission Package version \(manifest.version)"
            try writer.add(MissionPackageManifest.manifestXML, Data(xml.utf8))
            try FileManager.default.createDirectory(at: env.incomingDir, withIntermediateDirectories: true)
            try writer.archive().write(to: outZip)
            // move (or copy) file to permanent location (overwrite input zip)
            if rename(outZip.path, inZip.path) != 0 {
                try ImportResolver.copy(outZip, to: inZip)
                try FileManager.default.removeItem(at: outZip)
            }
            NSLog("PlainZipExtractor: Re-created mission package: \(inZip.path)")
            return try MissionPackageExtractor.extract(inZip, env: env, doImport: doImport)
        } catch {
            NSLog("PlainZipExtractor: Failed to extract: \(inZip.path): \(error)")
            try? FileManager.default.removeItem(at: outZip)
            return nil
        }
    }
}

extension ZipArchive {
    /// ZipFile.getEntry: the entry of exactly that name.
    func entry(named name: String) -> Entry? { entries.first { $0.name == name } }
}
