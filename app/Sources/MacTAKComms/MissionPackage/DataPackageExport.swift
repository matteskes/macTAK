// DataPackageExport.swift — ATAK 5.5's com.atakmap.android.missionpackage.
// export MissionPackageExportMarshal and MissionPackageExportWrapper,
// MissionPackageAdapter, MissionPackageApi.Save and Update with what
// MissionPackageReceiver does with them, and DisplayMissionPackageToolCallback
// (G4.5c2): map items and files put into a new or an existing package.
// The prompts ("Choose New or Existing Data Package", "New Data Package
// Name", "Choose Data Package") are the app's.
//
// As 5.5:
// - the export is the map items' uids and the files' paths, each once
//   (marshal; an item's "childUIDs" would add its children, which no
//   macTAK item has);
// - a new package's name starts as "DP-<callsign>" ("Data Package"
//   without one), made unique among the saved packages; it is cut to 64
//   characters and loses those a file name can't hold (NAME_FILTER).
//   Build refuses a blank name ("Data Package name cannot be blank.") and
//   a name whose package is already there ("Data Package <name> already
//   exists."). The package goes to tools/datapackage/<name>.zip with the
//   map items, their attachments when "Include attachments" is checked,
//   and the files, and is saved: an empty one isn't, and a saved one opens
//   the list ("Failed to create Data Package" when it couldn't be built);
// - an existing package is chosen from the saved ones, one per name (the
//   newer file of two), by name: its row has its size and "N Map Items, M
//   Files". "No Data Packages available" when there is none. The items
//   and files are added to it, with the map items' attachments (Update
//   always includes them), and it is saved;
// - from a package's own Overlays select (the marshal has its uid), the
//   items and files are added to it without saving;
// - Update with nothing to add does nothing; with a package the list
//   hasn't, "Failed to update Data Package".

import Foundation

/// MissionPackageExportWrapper: what goes into a package.
public struct DataPackageExport: Sendable, Equatable {
    /// Map items, by uid.
    public var uids: [String] = []
    /// Files, by path.
    public var paths: [String] = []

    public init(uids: [String] = [], paths: [String] = []) {
        self.uids = uids
        self.paths = paths
    }

    public var isEmpty: Bool { uids.isEmpty && paths.isEmpty }

    /// marshal: the exports' uids and paths, each once.
    public static func merged(_ exports: [DataPackageExport]) -> DataPackageExport {
        var out = DataPackageExport()
        for export in exports where !export.isEmpty {
            for uid in export.uids where !out.uids.contains(uid) { out.uids.append(uid) }
            for path in export.paths where !out.paths.contains(path) { out.paths.append(path) }
        }
        return out
    }
}

/// A row of MissionPackageAdapter's list.
public struct ExistingDataPackage: Sendable, Equatable, Identifiable {
    public var uid: String
    public var name: String
    public var size: String
    /// "N Map Items, M Files".
    public var items: String
    public var id: String { uid }
}

extension DataPackages {
    /// MissionPackageUtils.MAX_MISSIONPACKAGE_NAMELENGTH's input cap in the
    /// new package's name field (LengthFilter(64)).
    public nonisolated static let nameFieldLimit = 64

    /// NAME_FILTER and the field's 64: the characters a file name can hold.
    public nonisolated static func filteredName(_ s: String) -> String {
        let kept = s.filter { FileNames.isAcceptableInFilename($0) }
        return String(kept.prefix(nameFieldLimit))
    }

    /// MissionPackageUtils.getDefaultName.
    public static func defaultName(callsign: String?) -> String {
        guard let callsign, !callsign.isEmpty else { return packageName }
        return "DP-" + callsign
    }

    /// The new package's name to start with.
    public func newPackageName() -> String {
        let callsign = io.callsign()
        return MissionPackageExtractorFactory.uniqueName(Self.defaultName(callsign: callsign), files: env.files)
    }

    /// MissionPackageExportMarshal.postMarshal's Build: nil when it was
    /// taken, else what it toasts.
    public func build(name: String, export: DataPackageExport, includeAttachments: Bool) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Data Package name cannot be blank." }
        guard createPackage(name, export: export, includeAttachments: includeAttachments) else {
            return "Data Package \(name) already exists."
        }
        return nil
    }

    /// createNewMissionPackage: false when its package is already there.
    func createPackage(_ name: String, export: DataPackageExport, includeAttachments: Bool) -> Bool {
        var name = FileNames.sanitizeFilename(name)
        if name.isEmpty {
            name = MissionPackageExtractorFactory.uniqueName(Self.defaultName(callsign: "Export"), files: env.files)
        }
        var manifest = MissionPackageManifest(name: name, dir: env.missionPackageDir.path)
        guard !FileManager.default.fileExists(atPath: manifest.path) else { return false }
        for uid in export.uids {
            manifest.addMapItem(uid)
            guard includeAttachments else { continue }
            for attachment in Self.attachments(uid, env: env) {
                if let content = MissionPackageManifestAdapter.fileContent(attachment, uid: uid, env: env) {
                    manifest.addContent(content)
                }
            }
        }
        for path in export.paths {
            if let content = MissionPackageManifestAdapter.fileContent(URL(fileURLWithPath: path), uid: nil, env: env) {
                manifest.addContent(content)
            }
        }
        savePackage(manifest)
        return true
    }

    /// MissionPackageApi.Save with DisplayMissionPackageToolCallback.
    private func savePackage(_ manifest: MissionPackageManifest) {
        guard !manifest.isEmpty else {
            NSLog("DataPackages: Cannot save with invalid contents")
            return
        }
        io.save(manifest) { [weak self] built in
            Task { @MainActor in
                guard let self else { return }
                if built {
                    self.refresh()
                    self.showList?([])
                } else {
                    self.toast?("Failed to create Data Package")
                }
            }
        }
    }

    /// MissionPackageAdapter: the saved packages, one per name (the newer
    /// file), by name.
    public func existingPackages() -> [ExistingDataPackage] {
        var byName: [String: MissionPackageManifest] = [:]
        for info in env.files.allFiles() {
            guard let xml = info.fileMetadata,
                  let m = MissionPackageManifest.fromXml(xml, path: info.file.path), m.isValid else {
                NSLog("DataPackages: Failed to load Manifest: \(info.fileName)")
                continue
            }
            let name = m.name ?? ""
            if let existing = byName[name] {
                if !Self.exists(m.path)
                    || (Self.exists(existing.path) && Self.modified(m.path) < Self.modified(existing.path)) { continue }
            }
            byName[name] = m
        }
        // NAME_COMP: String.compareTo, UTF-16 unit by unit
        return byName.values.sorted { Array(($0.name ?? "").utf16).lexicographicallyPrecedes(Array(($1.name ?? "").utf16)) }
            .map { m in
            ExistingDataPackage(uid: m.uid ?? "", name: m.name ?? "", size: Self.lengthString(totalSize(m)),
                                items: "\(m.mapItems.count) Map Items, \(m.files.count) Files")
        }
    }

    /// MissionPackageApi.Update and the receiver's MISSIONPACKAGE_UPDATE:
    /// the items, with their attachments, and the files added; then saved
    /// when `save` is set, opening the list once built (`display`).
    public func update(_ uid: String, export: DataPackageExport, save: Bool, display: Bool) {
        guard !uid.isEmpty, !export.isEmpty else {
            NSLog("DataPackages: Cannot update with no new data")
            return
        }
        if group(uid) == nil { refresh() }
        guard group(uid) != nil else {
            NSLog("DataPackages: Unable to find manifest: \(uid)")
            notify("Failed to update Data Package")
            return
        }
        if !export.uids.isEmpty { addMapItems(uid, includeAttachments: true, export.uids) }
        if !export.paths.isEmpty { addFiles(uid, autoImport: false, export.paths) }
        guard save else { return }
        self.save(uid) { [weak self] built in
            guard display else { return }
            if built { self?.showList?([]) } else { self?.toast?("Failed to create Data Package") }
        }
    }
}
