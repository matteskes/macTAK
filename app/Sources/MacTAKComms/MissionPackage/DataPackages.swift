// DataPackages.swift — ATAK 5.5's com.atakmap.android.missionpackage.ui
// MissionPackageMapOverlay and what its rows do (G4.5c2):
// MissionPackageHierarchyListItem, MissionPackageFileHierarchyListItem,
// MissionPackageMapItemHierarchyListItem, MissionPackageEditDialog's
// checks, the list items' removeContent, the tasks the list runs
// (CompressionTask, DeleteFileTask, ExtractFileTask, ExtractMapItemTask,
// RemoveContentsTask) and MissionPackageReceiver's MISSIONPACKAGE_UPDATE.
// The dialogs are the app's (MacTAK's DataPackagesUI); the export flow is
// DataPackageExport.swift.
//
// As 5.5:
// - the list (refreshImpl) is the file store's saved packages on disk
//   (getUiPackages). A package modified here and not saved is kept as it
//   is; of two packages with one uid the newer file wins; a package whose
//   file went leaves the list;
// - saving (the row's save, the list's Save All) builds the package and
//   rebases it, so it is no longer modified; saving them all runs one
//   after another;
// - adding map items (addMapItems) adds each, and with attachments on, the
//   files attached to each (a route's: its points' attachments); "Added N
//   attachments for selected map items" is posted when any were;
// - adding files (addFiles) refuses the package itself ("Cannot add Data
//   Package to itself: <name>"); a file goes to the first event handler
//   that takes it (MissionPackageEventProcessor2.add: a file under an
//   attachments/ folder, a shapefile with its members marked ignored, then
//   any file); one already in the package is refused with a toast. With
//   auto-import, a file the app doesn't yet have is imported (importFile);
// - importFile: not an image (ImageFileFilter), and only when no content
//   handler has it. A resolver of the content's contentType imports it
//   there and then (hidden when its visible parameter is "false");
//   otherwise the resolvers that match, after each filters the others: one
//   imports it, several are offered to choose from ("Select Desired Import
//   Method for <name>"), and the chosen one's content type is written to
//   the content;
// - deleting a package (Leave Contents) removes its unzipped files
//   (tools/datapackage/files/<uid>) and deletes the package file and every
//   other one with its uid ("Deleting Data Package…"); Remove Contents
//   first removes each of its items from the map and the device
//   (RemoveContentsTask);
// - removing an item from a package changes the package only; removing
//   its content takes a map item off the map, or a file's overlay from the
//   app and the file from the device;
// - extracting an item writes a file back to its local path, then imports
//   it as auto-import does; a map item's CoT is imported from the package.
//   A failure shows "Failed to process Data Package" with its reason;
// - the edit dialog needs a name ("Please specify a name for the
//   Package"); a changed name is made unique among the saved packages
//   (getUniqueName) and set on the manifest, which keeps its path; remarks
//   are set when they changed;
// - a file row's eye is its content handler's, and also writes the
//   content's visible parameter (so the package becomes modified);
// - notices go out titled "Data Package" (the overlay's toast).
//
// Not as 5.5:
// - hashtags: 5.5 moves the remarks' hashtags onto the contents; macTAK
//   has none yet.
// - progress: 5.5's tasks show a progress dialog; these run quickly in
//   place, the zip itself off the main thread.
// - Send, the server download, the transfer log and the lasso are G5's.

import Foundation
import MacTAKCot

@MainActor
public final class DataPackages: ObservableObject {
    /// MissionPackageMapOverlay's identifier.
    public static let identifier = OverlayTree.dataPackagesID
    /// R.string.mission_package_name, the notices' title.
    public static let packageName = "Data Package"
    /// SMALLMISSIONPACKAGE_SIZE_INBYTES: (5.5 deletes a larger package in a
    /// task with a progress dialog.)
    static let smallPackageSize: Int64 = 3 * 1024 * 1024
    /// DEFAULT_FILESIZE_THRESHOLD_NOGO_MB, and the receiver's low and high
    /// thresholds (a third and two thirds of it), for the size's colour.
    public static let nogoThreshold: Int64 = 20 * 1024 * 1024
    public static let lowThreshold = Int64(Float(nogoThreshold) * (Float(1) / Float(3)))
    public static let highThreshold = Int64(Float(nogoThreshold) * (Float(2) / Float(3)))

    public let io: MissionPackageFileIO
    public var env: MissionPackageEnvironment { io.env }
    /// Bumped when the list changes.
    @Published public private(set) var revision = 0
    /// _items: the packages listed, by manifest uid.
    private var groups: [String: MissionPackageListGroup] = [:]
    /// MissionPackageViewUserState.isIncludeAttachments.
    public var includeAttachments = true
    /// The dpgkRootVisibilityToggle preference: the list's eye.
    public var rootVisibilityToggle = true
    /// The CoT of map items not on the map, read from their packages once.
    private var extracted: [String: ExtractedItem] = [:]

    /// Posts the overlay's toast: a notice titled "Data Package", under
    /// the id given, with the text.
    public var postNotice: ((_ id: String, _ text: String) -> Void)?
    /// toast's START and END: the five ids its notices take in turn.
    static let toastIds = 62222...62226
    private var nextToastId = DataPackages.toastIds.lowerBound
    /// Toast.makeText.
    public var toast: ((String) -> Void)?
    /// MissionPackageBaseTask.onCancelled: "Failed to process Data
    /// Package", with this reason.
    public var taskFailed: ((String) -> Void)?
    /// MapItem.removeFromGroup.
    public var removeMapItem: ((String) -> Void)?
    /// The files' content handlers: the file overlays.
    public weak var files: FileOverlays?
    /// TileButtonDialog over the matching resolvers: calls back with the one
    /// chosen, or nil.
    public var chooseImporter: ((String, [ImportResolver], @escaping (ImportResolver?) -> Void) -> Void)?
    /// MissionPackageMapOverlay.navigateTo: the Overlay Manager at the
    /// list, and at these packages in it.
    public var showList: (([String]) -> Void)?
    /// A CoT type's 2525C symbol icon (5.5's mil-std-2525c asset of
    /// CotUtils.mil2525cFromCotType), for an item not on the map.
    public var symbolIcon: ((String) -> String?)?

    public init(io: MissionPackageFileIO) {
        self.io = io
    }

    /// MissionPackageMapOverlay.toast: `text` as a "Data Package" notice,
    /// under the next of its five ids.
    public func notify(_ text: String) {
        postNotice?(reserveToastId(), text)
    }

    /// toast's `next++`: the id for the next notice, back to START after END.
    private func reserveToastId() -> String {
        let id = nextToastId
        nextToastId = id >= Self.toastIds.upperBound ? Self.toastIds.lowerBound : id + 1
        return String(id)
    }

    // MARK: - the list

    /// The packages, as the list last read them.
    public var packages: [MissionPackageListGroup] { Array(groups.values) }

    public func group(_ uid: String) -> MissionPackageListGroup? { groups[uid] }

    /// refreshImpl: the saved packages now, modified ones kept.
    public func refresh() {
        let fresh = MissionPackageManifestAdapter.uiPackages(env: env)
        var itemMap = groups
        var uids: [String] = []
        for group in fresh where group.isValid {
            guard let uid = group.manifest.uid else { continue }
            let existing = itemMap[uid]
            if uids.contains(uid) {
                if let existing {
                    // duplicate package: keep the newer file
                    let f1 = group.manifest.path, f2 = existing.manifest.path
                    if !Self.exists(f1) || (Self.exists(f2) && Self.modified(f1) < Self.modified(f2)) {
                        NSLog("DataPackages: Skipping older package: \(f1)")
                        continue
                    }
                }
            } else {
                uids.append(uid)
            }
            if existing == nil || existing?.isModified == false { itemMap[uid] = group }
        }
        for uid in itemMap.keys where !uids.contains(uid) { itemMap.removeValue(forKey: uid) }
        set(itemMap)
    }

    private func set(_ next: [String: MissionPackageListGroup]) {
        guard next != groups else { return }
        groups = next
        revision += 1
    }

    private func update(_ uid: String, _ change: (inout MissionPackageListGroup) -> Void) {
        guard var group = groups[uid] else { return }
        change(&group)
        var next = groups
        next[uid] = group
        set(next)
    }

    /// hasOutstandingChanges.
    public var hasOutstandingChanges: Bool { groups.values.contains(where: \.isModified) }

    /// The packages as the Overlay Manager's tree shows them, the map's
    /// items as it lists them.
    public func lists(items: [OverlayItem]) -> [DataPackageList] {
        refresh()
        var byID: [String: OverlayItem] = [:]
        for item in items where byID[item.id] == nil { byID[item.id] = item }
        return groups.values.map { list($0, byID) }
    }

    private func list(_ group: MissionPackageListGroup, _ byID: [String: OverlayItem]) -> DataPackageList {
        let entries = group.items.map { entry($0, group: group, byID) }
        return DataPackageList(uid: group.manifest.uid ?? "", title: group.manifest.name ?? Self.packageName,
                               userName: group.userName ?? "", modified: group.isModified,
                               path: group.manifest.path, totalSize: totalSize(group.manifest),
                               entries: entries)
    }

    private func entry(_ item: MissionPackageListItem, group: MissionPackageListGroup,
                       _ byID: [String: OverlayItem]) -> DataPackageEntry {
        let content = item.content
        switch item {
        case .mapItem(_, let title, _):
            let uid = content.parameters[MissionPackageContent.parameterUID] ?? ""
            var e = DataPackageEntry(kind: .mapItem(uid: uid), manifestUid: content.manifestUid, title: title)
            if let live = byID[uid] {
                e.item = live
                e.title = live.title
            } else {
                // as its CoT in the package has it; "Map Item" for no callsign but its uid
                var callsign: String? = title
                if let x = extractedItem(group, content) {
                    callsign = x.callsign
                    e.point = x.point
                    e.icon = x.icon
                    e.iconColor = x.color
                }
                e.title = callsign == uid ? "Map Item" : callsign ?? ""
            }
            return e
        case .file(let name, _, _):
            let path = content.parameters[MissionPackageContent.parameterLocalPath] ?? ""
            let attached = content.parameters[MissionPackageContent.parameterUID]
            let handler = files?.contentInfo(path: path)
            var e = DataPackageEntry(kind: .file(path: path, attachedTo: attached), manifestUid: content.manifestUid,
                                     title: handler?.title ?? name)
            e.fileSize = Self.fileSize(path)
            e.visible = handler?.visible
            e.attachedItem = attached.flatMap { byID[$0] }
            return e
        }
    }

    /// getTotalSize.
    func totalSize(_ manifest: MissionPackageManifest) -> Int64 {
        manifest.totalSize { [env] uid in env.routePoints?(uid) }
    }

    // MARK: - an item not on the map

    struct ExtractedItem {
        var callsign: String?
        var type: String
        var how: String
        var point: CotPoint
        var icon: String?
        var color: UInt32
    }

    /// MissionPackageMapItemHierarchyListItem's look into the package: the
    /// item's CoT there, read once per package file.
    private func extractedItem(_ group: MissionPackageListGroup, _ content: MissionPackageContent) -> ExtractedItem? {
        let path = group.manifest.path
        let key = path + "|" + String(Self.modified(path).timeIntervalSince1970) + "|" + content.manifestUid
        if let known = extracted[key] { return known }
        guard let xml = MissionPackageExtractor.extractCoT(URL(fileURLWithPath: path), manifest: group.manifest,
                                                           content: content, broadcast: false, env: env),
              let event = try? CotEvent.parse(xml) else { return nil }
        let icon = cotIcon(event)
        let item = ExtractedItem(callsign: event.detail?.child("contact")?["callsign"], type: event.type,
                                 how: event.how, point: CotPoint(lat: event.point.lat, lon: event.point.lon),
                                 icon: icon, color: Self.cotColor(event))
        extracted[key] = item
        return item
    }

    /// MissionPackageUtils.getIconURI: a type's own icon, a 2525C or Spot
    /// Map iconset path's, else the icon filters'. (A user icon set's comes
    /// with G4.6.)
    func cotIcon(_ event: CotEvent) -> String? {
        let iconPath = event.detail?.child("usericon")?["iconsetpath"]
        if let known = Self.typeIcons[event.type], iconPath?.isEmpty ?? true { return known }
        if let iconPath, !iconPath.isEmpty {
            if iconPath.hasPrefix("COT_MAPPING_2525") {
                if let icon = symbolIcon?(event.type) { return icon }
            } else if iconPath.hasPrefix("COT_MAPPING_SPOTMAP") {
                return iconPath.hasSuffix("LABEL") ? OverlayTree.drawable("enter_location_label_icon")
                    : "asset://icons/reference_point.png"
            }
        }
        return IconFilters.icon(forType: event.type)
    }

    /// getIconURI's default type icons.
    static let typeIcons: [String: String] = [
        "b-t-f": OverlayTree.drawable("nav_chatnext"), "b-i-v": OverlayTree.drawable("ic_video_alias"),
        "u-d-r": "asset://icons/rectangle.png", "u-d-f": OverlayTree.drawable("shape"),
        "u-d-f-m": OverlayTree.drawable("multipolyline"), "u-d-c-c": OverlayTree.drawable("ic_circle"),
        "u-d-c-e": OverlayTree.drawable("ic_circle"), "u-r-b-c-c": OverlayTree.drawable("ic_circle"),
        "u-d-v": OverlayTree.drawable("pointtype_aircraft"), "u-d-v-m": OverlayTree.drawable("pointtype_aircraft"),
        "u-rb-a": OverlayTree.drawable("pairing_line_white"), "u-r-b-bullseye": OverlayTree.drawable("bullseye"),
        "b-m-r": OverlayTree.drawable("ic_route"), "b-a-o-can": "asset://icons/alarm-trouble.png",
        "a-f-G": "asset://icons/friendly.png", "a-h-G": "asset://icons/target.png",
        "a-n-G": "asset://icons/neutral.png", "a-u-G": "asset://icons/unknown.png",
        "b-r-f-h-c": "asset://icons/damaged.png", "b-m-p-c": "asset://icons/reference_point.png",
    ]

    /// MissionPackageUtils.getColor: <color argb>, <color value>,
    /// <strokeColor value>, <link_attr color>, else white.
    static func cotColor(_ event: CotEvent) -> UInt32 {
        for (key, attribute) in [("color", "argb"), ("color", "value"), ("strokeColor", "value"), ("link_attr", "color")] {
            if let s = event.detail?.child(key)?[attribute], let v = Int32(s) { return UInt32(bitPattern: v) }
        }
        return 0xFFFF_FFFF
    }

    // MARK: - saving

    /// The row's save (MissionPackageListGroup.saveAndSend, not sending).
    public func save(_ uid: String, completion: ((Bool) -> Void)? = nil) {
        guard let group = groups[uid] else { return }
        NSLog("DataPackages: Saving modified package \(group.manifest.name ?? "")")
        let saved = io.save(group.manifest) { [weak self] built in
            Task { @MainActor in
                self?.taskComplete(uid, saved: built)
                completion?(built)
            }
        }
        update(uid) { $0.update { $0 = saved } }
    }

    /// saveAll: each modified package, one after another; then `completion`.
    public func saveAll(completion: (() -> Void)? = nil) {
        NSLog("DataPackages: Saving all modified packages...")
        var pending = groups.values.filter(\.isModified).compactMap(\.manifest.uid)
        func next() {
            guard !pending.isEmpty else {
                completion?()
                return
            }
            save(pending.removeFirst()) { _ in next() }
        }
        next()
    }

    /// onMissionPackageTaskComplete for a CompressionTask: rebased, so no
    /// longer modified.
    private func taskComplete(_ uid: String, saved: Bool) {
        guard saved else { return }
        update(uid) { $0.rebase() }
    }

    // MARK: - adding

    /// addMapItems: each item, and with `includeAttachments` the files
    /// attached to it (a route's points' for a route).
    public func addMapItems(_ uid: String, includeAttachments: Bool, _ uids: [String]) {
        guard groups[uid] != nil else {
            NSLog("DataPackages: Unable to find group \(uid) to add map items")
            notify("Unable to add map items to Data Package…")
            return
        }
        guard !uids.isEmpty else { return }
        var attachments = 0
        let env = self.env
        update(uid) { group in
            group.addMapItems(uids, env: env)
            guard includeAttachments else { return }
            for itemUID in uids {
                let owners = env.routePointUIDs?(itemUID) ?? [itemUID]
                for owner in owners where !owner.isEmpty {
                    let files = Self.attachments(owner, env: env)
                    for file in files { group.addFile(file, uid: owner, env: env) }
                    attachments += files.count
                }
            }
        }
        if attachments > 0 { notify("Added \(attachments) attachments for selected map items") }
    }

    /// AttachmentManager.getAttachments: the files in attachments/<uid>/.
    static func attachments(_ uid: String, env: MissionPackageEnvironment) -> [URL] {
        let folder = env.atakRoot.appendingPathComponent("attachments", isDirectory: true)
            .appendingPathComponent(FileNames.sanitizeWithSpacesAndSlashes(MissionPackageEventProcessor.urlEncode(uid)),
                                    isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().map { folder.appendingPathComponent($0) }.filter { MissionPackageExtractorFactory.isFile($0) }
    }

    /// addFiles(group, autoImport, files): each file through the event
    /// handlers, imported when `autoImport` is set.
    public func addFiles(_ uid: String, autoImport: Bool, _ paths: [String]) {
        for path in paths {
            guard MissionPackageExtractorFactory.isFile(URL(fileURLWithPath: path)), let group = groups[uid] else {
                continue
            }
            let file = URL(fileURLWithPath: path)
            if file.standardizedFileURL.path == URL(fileURLWithPath: group.manifest.path).standardizedFileURL.path {
                notify("Cannot add Data Package to itself: \(file.lastPathComponent)")
                continue
            }
            var added = false
            update(uid) { added = self.handlerAdd(&$0, file) }
            if !added || !autoImport { continue }
            importFile(uid, file, autoImport: true)
        }
    }

    /// MissionPackageEventProcessor2.add: the first handler that takes it.
    private func handlerAdd(_ group: inout MissionPackageListGroup, _ file: URL) -> Bool {
        if file.path.lowercased().contains("/attachments/") {
            // MissionPackageFileAttachmentHandler2: 5.5 looks up the item
            // only when the parent "is a file", which a folder never is
            return addOnce(&group, file, uid: nil)
        }
        if ImportSHPResolver(displayName: "", destinationDir: nil).match(file) {
            guard addOnce(&group, file, uid: nil),
                  let content = MissionPackageManifestAdapter.fileContent(file, uid: nil, env: env) else { return false }
            // MissionPackageShapefileHandler2: its members, ignored, refer to it
            for member in ImportSHPResolver.shapefileMemberFiles(file) ?? [] {
                guard var c = MissionPackageManifestAdapter.fileContent(member, uid: nil, env: env) else { continue }
                c.ignore = true
                c.parameters.set(MissionPackageContent.parameterReferenceContent, content.manifestUid)
                c.parameters.set(MissionPackageContent.parameterName, member.lastPathComponent)
                if group.manifest.contents.contains(c) { continue }
                group.addFile(c, file: member)
            }
            return true
        }
        // MissionPackageEventHandler2
        return addOnce(&group, file, uid: nil)
    }

    private func addOnce(_ group: inout MissionPackageListGroup, _ file: URL, uid: String?) -> Bool {
        guard let content = MissionPackageManifestAdapter.fileContent(file, uid: uid, env: env), content.isValid else {
            return false
        }
        if group.manifest.contents.contains(content) {
            toast?("Data Package already contains file with name: \(file.lastPathComponent)")
            return false
        }
        return group.addFile(content, file: file)
    }

    /// ImageDropDownReceiver.ImageFileFilter.
    static func isImage(_ name: String) -> Bool {
        let n = name.lowercased()
        return [".jpg", ".jpeg", ".webp", ".png", ".bmp", ".gif", ".lnk", ".ntf", ".nitf", ".nsf"]
            .contains { n.hasSuffix($0) }
    }

    /// importFile(group, file, autoImport).
    public func importFile(_ uid: String?, _ file: URL, autoImport: Bool) {
        guard MissionPackageExtractorFactory.isFile(file), !Self.isImage(file.lastPathComponent) else { return }
        // a file a content handler has is in already
        guard files?.contentInfo(path: file.standardizedFileURL.path) == nil else { return }
        guard let uid, let group = groups[uid] else { return }
        let content = group.manifest.files.first {
            $0.parameters[MissionPackageContent.parameterLocalPath] == file.path
        }
        let contentType = content?.parameters[MissionPackageContent.parameterContentType]
        let hidden = content?.parameters[MissionPackageContent.parameterVisible] == "false"
        let flags: Set<ImportResolver.SortFlag> = hidden ? [.hideFile] : []
        let sorters = env.kernelSorters()
        var matching: [ImportResolver] = []
        for sorter in sorters where sorter.match(file) {
            if let contentType, sorter.contentType == contentType {
                _ = sorter.beginImport(file, flags: flags)
                env.cleanup(sorters)
                return
            }
            matching.append(sorter)
        }
        let found = matching
        for resolver in found where matching.contains(where: { $0 === resolver }) {
            resolver.filterFoundResolvers(&matching, file: file)
        }
        guard !matching.isEmpty else {
            env.cleanup(sorters)
            return
        }
        if matching.count == 1 {
            importFile(uid, content: content, file, matching[0])
            env.cleanup(sorters)
            return
        }
        let choices = matching
        chooseImporter?("Select Desired Import Method for \(file.lastPathComponent)", choices) { [weak self] chosen in
            if let chosen { self?.importFile(uid, content: content, file, chosen) }
            self?.env.cleanup(sorters)
        }
    }

    private func importFile(_ uid: String, content: MissionPackageContent?, _ file: URL, _ resolver: ImportResolver) {
        if let content, !resolver.contentType.isEmpty {
            update(uid) { group in
                group.update { manifest in
                    guard let i = manifest.contents.firstIndex(of: content) else { return }
                    manifest.contents[i].parameters.set(MissionPackageContent.parameterContentType, resolver.contentType)
                }
            }
        }
        _ = resolver.beginImport(file, flags: [])
    }

    // MARK: - deleting

    /// remove(group): the package's unzipped files go.
    func removeFiles(_ uid: String) {
        guard let group = groups[uid] else { return }
        let dir = env.filesDir.appendingPathComponent(group.manifest.uid ?? "", isDirectory: true)
        if FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.removeItem(at: dir) }
    }

    /// add(contents, userName): MissionPackageReceiver.uiAdd, an extracted
    /// package kept. One the list has at that path is left as it is.
    public func add(_ manifest: MissionPackageManifest, userName: String?) {
        if groups.values.contains(where: { $0.manifest.path == manifest.path }) {
            NSLog("DataPackages: Skipping UI list add of \(manifest.name ?? "")")
            return
        }
        guard let group = MissionPackageManifestAdapter.adapt(manifest, userName: userName, env: env),
              let uid = group.manifest.uid else {
            NSLog("DataPackages: Unable to add empty group")
            return
        }
        let updated = groups[uid] != nil
        var next = groups
        next[uid] = group
        set(next)
        notify((updated ? "Data Package updated: " : "Data Package added: ") + (manifest.name ?? Self.packageName))
    }

    /// remove(file): MissionPackageReceiver.uiRemove, a package file gone
    /// from tools/datapackage.
    public func removed(_ file: URL) {
        guard !FileManager.default.fileExists(atPath: file.path),
              let uid = groups.first(where: { $0.value.manifest.path == file.path })?.key else { return }
        removeFiles(uid)
        refresh()
    }

    /// deletePackage(group, toast, deleteDupes): every package file with
    /// its uid.
    func deletePackage(_ uid: String, toast: Bool) {
        let fresh = MissionPackageManifestAdapter.uiPackages(env: env)
        for group in fresh where group.manifest.uid == uid {
            NSLog("DataPackages: Deleting \(group.manifest.name ?? "")@\(group.manifest.path)")
            try? FileManager.default.removeItem(atPath: group.manifest.path)
            env.files.delete(URL(fileURLWithPath: group.manifest.path))
        }
        if let group = groups[uid], FileManager.default.fileExists(atPath: group.manifest.path) {
            try? FileManager.default.removeItem(atPath: group.manifest.path)
            env.files.delete(URL(fileURLWithPath: group.manifest.path))
        }
        if toast { notify("Deleting Data Package…") }
    }

    /// delete(true): Leave Contents.
    public func deleteLeavingContents(_ uid: String) {
        removeFiles(uid)
        deletePackage(uid, toast: true)
        refresh()
    }

    /// RemoveContentsTask: each item's content removed, then the package.
    public func deleteWithContents(_ uid: String) {
        guard let group = groups[uid] else { return }
        NSLog("DataPackages: Removing contents: \(group.manifest.name ?? "")")
        for item in group.items { removeContent(item) }
        removeFiles(uid)
        deletePackage(uid, toast: false)
        refresh()
    }

    /// removeItem: the item leaves the package only.
    public func removeItem(_ uid: String, manifestUid: String) {
        update(uid) { group in
            if let item = group.items.first(where: { $0.content.manifestUid == manifestUid }) { group.removeItem(item) }
        }
    }

    /// MissionPackageListItem.removeContent: a map item off the map; a
    /// file's overlay from the app (its content handler's deleteContent)
    /// and the file from the device.
    public func removeContent(_ item: MissionPackageListItem) {
        switch item {
        case .mapItem:
            guard let uid = item.content.parameters[MissionPackageContent.parameterUID], !uid.isEmpty else { return }
            removeMapItem?(uid)
        case .file:
            guard let path = item.content.parameters[MissionPackageContent.parameterLocalPath] else { return }
            files?.removeContent(path: path)
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    public func item(_ uid: String, manifestUid: String) -> MissionPackageListItem? {
        groups[uid]?.items.first { $0.content.manifestUid == manifestUid }
    }

    /// promptRemoveContent's Yes.
    public func remove(_ uid: String, manifestUid: String, fromPackage: Bool, fromMap: Bool) {
        guard let item = item(uid, manifestUid: manifestUid) else { return }
        if fromPackage {
            removeItem(uid, manifestUid: manifestUid)
            notify("Removing item from package…")
        }
        if fromMap { removeContent(item) }
    }

    /// promptRemoveContent's message.
    public func removeMessage(_ uid: String, title: String) -> String {
        "Remove '\(title)' from Data Package: \(groups[uid]?.manifest.name ?? "")?"
    }

    // MARK: - extracting

    /// What promptExtractContent asks: its title and message.
    public func extractPrompt(_ uid: String, manifestUid: String, name: String,
                              format: (CotPoint) -> String) -> (title: String, message: String)? {
        guard let group = groups[uid], let item = item(uid, manifestUid: manifestUid) else { return nil }
        var label = name
        let size = contentSize(item, group)
        if size > 0 { label += " (" + Self.lengthString(size) + ")" }
        switch item {
        case .file:
            return ("Extract File", "Extract \(label) from package?")
        case .mapItem:
            let uid = item.content.parameters[MissionPackageContent.parameterUID] ?? ""
            var callsign: String?, point: String?, type: String?, how: String?
            if let xml = MissionPackageExtractor.extractCoT(URL(fileURLWithPath: group.manifest.path),
                                                            manifest: group.manifest, content: item.content,
                                                            broadcast: false, env: env) {
                if let event = try? CotEvent.parse(xml) {
                    how = event.how
                    type = event.type
                    callsign = event.detail?.child("contact")?["callsign"]
                    point = format(CotPoint(lat: event.point.lat, lon: event.point.lon))
                } else {
                    NSLog("DataPackages: Unable to parse extracted CoT Event: \(xml)")
                }
            }
            let what = (callsign?.isEmpty ?? true) ? "item" : callsign!
            return ("Extract Item", "Extract \(what) from package?\n\nCallsign: \(callsign ?? "null")\nUID: \(uid)"
                        + "\nLocation: \(point ?? "null")\nCoT Type/How: \(type ?? "null") / \(how ?? "null")")
        }
    }

    /// MissionPackageContent.getSize, as the extract prompt reads it: a
    /// file's size where it is; a map item has none.
    private func contentSize(_ item: MissionPackageListItem, _ group: MissionPackageListGroup) -> Int64 {
        guard case .file = item,
              let path = item.content.parameters[MissionPackageContent.parameterLocalPath] else { return 0 }
        return Self.fileSize(path) ?? 0
    }

    /// ExtractFileTask (then importFile, as auto-import) or
    /// ExtractMapItemTask.
    public func extract(_ uid: String, manifestUid: String) {
        guard let group = groups[uid], let item = item(uid, manifestUid: manifestUid) else { return }
        let source = URL(fileURLWithPath: group.manifest.path)
        guard MissionPackageExtractorFactory.isFile(source) else {
            taskFailed?("Cannot extract missing Data Package")
            return
        }
        switch item {
        case .file:
            guard MissionPackageExtractor.extractFile(group.manifest, from: source, content: item.content) else {
                taskFailed?("Failed to extract: \(item.content.manifestUid)")
                return
            }
            if let path = item.content.parameters[MissionPackageContent.parameterLocalPath] {
                importFile(uid, URL(fileURLWithPath: path), autoImport: true)
            }
        case .mapItem:
            guard MissionPackageExtractor.extractCoT(source, manifest: group.manifest, content: item.content,
                                                     broadcast: true, env: env) != nil else {
                taskFailed?("Failed to extract Map Item")
                return
            }
        }
        revision += 1
    }

    // MARK: - a file row's click

    /// What a file row's go-to leaves for the app to do.
    public enum FileGoTo: Equatable {
        /// Done here (its handler went to it, or it was imported).
        case done
        /// ImageDropDownReceiver.IMAGE_DISPLAY: show the image.
        case showImage(URL)
        /// ImageGalleryReceiver.VIEW_ATTACHMENTS for this map item.
        case viewAttachments(String)
        /// MIMETypeMapper.openFile.
        case open(URL)
    }

    /// MissionPackageFileHierarchyListItem.goTo: its handler's go-to; an
    /// image shown; a file a resolver takes imported; else the attached
    /// item's attachments, or the file opened.
    public func goToFile(_ uid: String, manifestUid: String) -> FileGoTo {
        guard let item = item(uid, manifestUid: manifestUid),
              let path = item.content.parameters[MissionPackageContent.parameterLocalPath] else { return .done }
        let file = URL(fileURLWithPath: path)
        if files?.contentInfo(path: path) != nil {
            files?.goTo(path: path)
            return .done
        }
        if Self.isImage(file.lastPathComponent) { return .showImage(file) }
        let sorters = env.kernelSorters()
        defer { env.cleanup(sorters) }
        if sorters.contains(where: { $0.match(file) }) {
            importFile(uid, file, autoImport: false)
            return .done
        }
        if let marker = item.content.parameters[MissionPackageContent.parameterUID], env.hasMapItem?(marker) == true {
            return .viewAttachments(marker)
        }
        return .open(file)
    }

    // MARK: - visibility

    /// MissionPackageFileHierarchyListItem.setVisible: the handler's, and
    /// the content's visible parameter.
    public func setFileVisible(_ uid: String, manifestUid: String, _ visible: Bool) {
        guard let item = item(uid, manifestUid: manifestUid),
              let path = item.content.parameters[MissionPackageContent.parameterLocalPath],
              files?.contentInfo(path: path)?.visible != nil else { return }
        update(uid) { group in
            group.update { manifest in
                guard let i = manifest.contents.firstIndex(of: item.content) else { return }
                manifest.contents[i].parameters.set(MissionPackageContent.parameterVisible, String(visible))
            }
        }
        files?.setVisible(path: path, visible)
    }

    // MARK: - the edit dialog

    /// MissionPackageEditDialog.validateInput: nil when it was taken, else
    /// what the dialog toasts. A changed name is made unique first; the
    /// name it was given is returned with it.
    public func edit(_ uid: String, name: String, remarks: String) -> (error: String?, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return ("Please specify a name for the Package", name) }
        guard let group = groups[uid] else { return (nil, name) }
        var unique = name
        if name != group.manifest.name {
            unique = MissionPackageExtractorFactory.uniqueName(name, files: env.files)
            if unique != name { NSLog("DataPackages: Updated to unique name: \(unique)") }
        }
        let remarks = remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        update(uid) { group in
            group.update { manifest in
                if unique != manifest.name { manifest.name = unique }
                if remarks != (manifest.remarks ?? "") { manifest.remarks = remarks }
            }
        }
        return (nil, unique)
    }

    // MARK: - helpers

    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    static func modified(_ path: String) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast
    }

    static func fileSize(_ path: String) -> Int64? {
        guard MissionPackageExtractorFactory.isFile(URL(fileURLWithPath: path)) else { return nil }
        return ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value
    }

    /// MathUtils.GetLengthString: bytes, KB, MB or GB, one decimal.
    public static func lengthString(_ bytes: Int64) -> String {
        let b = Double(bytes)
        if b < 1024 { return "\(bytes) B" }
        if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024) }
        if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", b / 1024 / 1024) }
        return String(format: "%.1f GB", b / 1024 / 1024 / 1024)
    }

    /// MissionPackageUtils.abbreviateFilename.
    public static func abbreviate(_ name: String, limit: Int) -> String {
        guard !name.isEmpty else { return "" }
        let units = Array(name.utf16)
        guard units.count > limit, limit >= 0 else { return name }
        let head = String(decoding: units.prefix(limit / 2 - 3), as: UTF16.self)
        let tail = String(decoding: units.suffix(limit / 2), as: UTF16.self)
        return head + "..." + tail
    }
}
