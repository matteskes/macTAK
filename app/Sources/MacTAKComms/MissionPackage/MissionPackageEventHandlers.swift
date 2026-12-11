// MissionPackageEventHandlers.swift — ATAK 5.5's com.atakmap.android.
// missionpackage.event MissionPackageEventProcessor2 and its three
// handlers' extract (G4.5b): where a package's file content goes. The
// first handler that takes a content wins.
//
// As 5.5:
// 1. MissionPackageFileAttachmentHandler2: a content with a uid parameter
//    is a map item's attachment when the map has that item, or when any
//    CoT content in the manifest has a uid parameter (5.5 compares the
//    content's uid with itself, so any will do). It is unzipped to
//    attachments/<uid, URL-encoded>/<its file name>. A zipEntry with no
//    "/" fails the content.
// 2. MissionPackageShapefileHandler2: a zipEntry ending .shp is unzipped to
//    tools/datapackage/files/<package uid>/<zipEntry>, with the ignored
//    contents that refer to it (refContent, any case) beside it under
//    their name parameter, read by their bare entry name. Then a fresh
//    ImportSHPResolver, which nothing listens to, copies them into
//    overlays/: so 5.5 doesn't import the shapefile now, and the overlay
//    store finds it at the next launch's scan of overlays/.
// 3. MissionPackageEventHandler2, the catch-all: the content is unzipped to
//    tools/datapackage/files/<package uid>/<zipEntry> and offered to the
//    import resolvers as ImportFileTask's sort does: copied, and hidden
//    when its visible parameter is "false". With a contentType parameter,
//    only a resolver of that content type takes it. One no resolver takes
//    stays where it was unzipped.
// Each sets the content's localpath to where it ended.
//
// Not as 5.5: AttachmentManager.notifyAttachmentChange has nothing to tell
// yet, as macTAK has no attachments view; and a path is sanitized only
// under atak/, where 5.5's FileSystemUtils.sanitizeWithSpacesAndSlashes
// passes Android's roots whole. A shapefile or shapefile part whose path
// would leave the package's directory is refused and logged (#363); 5.5
// writes it wherever its path points.

import Foundation

struct MissionPackageEventProcessor {
    let env: MissionPackageEnvironment

    /// extract: whether a handler took the content.
    func extract(_ manifest: inout MissionPackageManifest, index: Int, zip: ZipArchive,
                 sorters: [ImportResolver]) throws -> Bool {
        if try attachment(&manifest, index: index, zip: zip) { return true }
        if try shapefile(&manifest, index: index, zip: zip) { return true }
        return try catchAll(&manifest, index: index, zip: zip, sorters: sorters)
    }

    /// The directory a package's files are unzipped into.
    private func unzipDir(_ manifest: MissionPackageManifest) -> URL {
        env.filesDir.appendingPathComponent(FileNames.sanitizeWithSpacesAndSlashes(manifest.uid ?? "null"),
                                            isDirectory: true)
    }

    private func entry(_ manifest: MissionPackageManifest, _ content: MissionPackageContent,
                       _ zip: ZipArchive) throws -> ZipArchive.Entry {
        guard let entry = zip.entry(named: manifest.zipPath(content.manifestUid)) else {
            throw ZipError("Package does not contain manifest content: \(content.manifestUid)")
        }
        return entry
    }

    // MARK: - MissionPackageFileAttachmentHandler2

    private func attachment(_ manifest: inout MissionPackageManifest, index: Int, zip: ZipArchive) throws -> Bool {
        let content = manifest.contents[index]
        guard let uid = content.parameters[MissionPackageContent.parameterUID] else { return false }
        let isAttachment = manifest.mapItems.contains { $0.parameters.has(MissionPackageContent.parameterUID) }
        if !isAttachment && env.hasMapItem?(uid) != true { return false }
        guard let slash = content.manifestUid.lastIndex(of: "/") else {
            throw ZipError("Unable to determine file path for Map Item attachment: \(content.manifestUid)")
        }
        let name = String(content.manifestUid[content.manifestUid.index(after: slash)...])
        let folder = env.atakRoot.appendingPathComponent("attachments", isDirectory: true)
            .appendingPathComponent(FileNames.sanitizeWithSpacesAndSlashes(Self.urlEncode(uid)), isDirectory: true)
        let toUnzip = folder.appendingPathComponent(name)
        try MissionPackageExtractor.unzip(try entry(manifest, content, zip), from: zip, to: toUnzip)
        manifest.contents[index].parameters.set(MissionPackageContent.parameterLocalPath, toUnzip.path)
        NSLog("MissionPackageEventProcessor: Extracted Map Item Attachment: \(toUnzip.path)")
        return true
    }

    /// URLEncoder.encode(s, "UTF-8"): letters, digits and ".-*_" kept, a
    /// space as "+", every other byte as %XX.
    static func urlEncode(_ s: String) -> String {
        var out = ""
        for byte in s.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "*"),
                 UInt8(ascii: "_"):
                out.append(Character(Unicode.Scalar(byte)))
            case UInt8(ascii: " "):
                out.append("+")
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    // MARK: - MissionPackageShapefileHandler2

    private func shapefile(_ manifest: inout MissionPackageManifest, index: Int, zip: ZipArchive) throws -> Bool {
        let content = manifest.contents[index]
        let zipEntry = content.manifestUid.lowercased()
        guard zipEntry.hasSuffix(".shp") else { return false }
        let shpFile = unzipDir(manifest).appendingPathComponent(content.manifestUid)
        guard MissionPackageExtractor.isInside(shpFile, unzipDir(manifest)) else {
            throw ZipError("Shapefile path leaves the package's directory: \(content.manifestUid)")
        }
        try MissionPackageExtractor.unzip(try entry(manifest, content, zip), from: zip, to: shpFile)
        manifest.contents[index].parameters.set(MissionPackageContent.parameterLocalPath, shpFile.path)
        let shpDir = shpFile.deletingLastPathComponent()
        var unzipped: [Int] = []
        for (i, cur) in manifest.contents.enumerated() {
            guard !cur.isCoT, cur.ignore,
                  let ref = cur.parameters[MissionPackageContent.parameterReferenceContent],
                  let name = cur.parameters[MissionPackageContent.parameterName],
                  zipEntry == ref.lowercased() else { continue }
            guard let curEntry = zip.entry(named: cur.manifestUid) else {
                NSLog("MissionPackageEventProcessor: Package does not contain referenced manifest content: \(content.manifestUid)")
                continue
            }
            let curFile = shpDir.appendingPathComponent(name)
            guard MissionPackageExtractor.isInside(curFile, unzipDir(manifest)) else {
                NSLog("MissionPackageEventProcessor: Shapefile part path leaves the package's directory: \(name)")
                continue
            }
            try MissionPackageExtractor.unzip(curEntry, from: zip, to: curFile)
            manifest.contents[i].parameters.set(MissionPackageContent.parameterLocalPath, curFile.path)
            unzipped.append(i)
        }
        // a resolver of its own, as 5.5's handler makes one: no listeners
        let sort = ImportSHPResolver(displayName: "Mapbox Vector Tiles",
                                     destinationDir: env.atakRoot.appendingPathComponent(
                                        SpatialDbContentSource.overlaysDirectory, isDirectory: true))
        guard let destPath = sort.destinationPath(for: shpFile), sort.beginImport(shpFile, flags: []) else {
            throw ZipError("Unable to import file: \(shpFile.lastPathComponent)")
        }
        let parent = destPath.deletingLastPathComponent()
        manifest.contents[index].parameters.set(MissionPackageContent.parameterLocalPath, destPath.path)
        for i in unzipped {
            if let name = manifest.contents[i].parameters[MissionPackageContent.parameterName] {
                manifest.contents[i].parameters.set(MissionPackageContent.parameterLocalPath,
                                                    parent.appendingPathComponent(name).path)
            }
        }
        // clean up unzip dir if necessary
        if let files = try? FileManager.default.contentsOfDirectory(atPath: shpDir.path), files.isEmpty {
            try? FileManager.default.removeItem(at: shpDir)
        }
        return true
    }

    // MARK: - MissionPackageEventHandler2

    private func catchAll(_ manifest: inout MissionPackageManifest, index: Int, zip: ZipArchive,
                          sorters: [ImportResolver]) throws -> Bool {
        let content = manifest.contents[index]
        let zipEntry = try entry(manifest, content, zip)
        let toUnzip = unzipDir(manifest)
            .appendingPathComponent(FileNames.sanitizeWithSpacesAndSlashes(content.manifestUid))
        try MissionPackageExtractor.unzip(zipEntry, from: zip, to: toUnzip)
        let contentType = content.parameters[MissionPackageContent.parameterContentType]
        let hidden = content.parameters[MissionPackageContent.parameterVisible] == "false"
        var flags: Set<ImportResolver.SortFlag> = [.importCopy]
        if hidden { flags.insert(.hideFile) }
        let filePath = Self.importFile(toUnzip, contentType: contentType, flags: flags, sorters: sorters)
            ?? toUnzip.path
        manifest.contents[index].parameters.set(MissionPackageContent.parameterLocalPath, filePath)
        return true
    }

    /// importFile: the first matching resolver that sorts the file; the
    /// path it went to, or nil.
    static func importFile(_ file: URL, contentType: String?, flags: Set<ImportResolver.SortFlag>,
                           sorters: [ImportResolver]) -> String? {
        guard FileManager.default.fileExists(atPath: file.path) else {
            NSLog("MissionPackageEventProcessor: Import file not found: \(file.path)")
            return nil
        }
        guard !sorters.isEmpty else {
            NSLog("MissionPackageEventProcessor: Found no import sorters for: \(file.path)")
            return nil
        }
        var matching = sorters.filter { sorter in
            guard sorter.match(file) else { return false }
            if let contentType, contentType != sorter.contentType { return false }
            return sorter.destinationPath(for: file) != nil
        }
        let found = matching
        for r in found where matching.contains(where: { $0 === r }) { r.filterFoundResolvers(&matching, file: file) }
        // 5.5 checks the list before filtering
        if found.isEmpty { return nil }
        for sorter in matching {
            let dest = sorter.destinationPath(for: file)
            if sorter.beginImport(file, flags: flags) {
                return dest?.path
            }
            NSLog("MissionPackageEventProcessor: \(sorter.displayableName), Matched, but did not sort: \(file.path)")
        }
        return nil
    }
}
