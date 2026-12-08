// FileOverlays.swift — the file overlays (G4.1a, G4.1c): the app half of
// ATAK 5.5's WktMapComponent and its content sources. The engine keeps the
// one feature store (mactak.render.OverlayStore, Databases/spatial2.sqlite
// under the ATAK directory) and parses on its own worker; this side says
// what goes in and what the user sees of it:
//
// - at launch, once the store is open, the files that are gone are dropped
//   and what overlays/ holds that the store doesn't is parsed, as
//   backgroundInit's fullScan does (G4.1a);
// - each content source registers two importers (by type and by content
//   type), as its ContentSource does (G4.1b). Their importData is
//   SpatialDbContentSource.importData, which the engine runs: a file the
//   store has is dropped and parsed again, keeping its visibility, and
//   HIDE_FILE hides the new features;
// - the outcome of each parse (G4.1c, `poll`): with SHOW_NOTIFICATIONS,
//   "Starting Import: <name>" when it starts, then the same notice becomes
//   "Finished Import: <name>", whose tap zooms to the file, or "Failed
//   Import: <name>"; ZOOM_TO_FILE zooms on success. Any parse that fails,
//   the launch scan's too, posts processFile's "Error processing file:
//   <name>". The Overlay Manager refreshes after each;
// - the File Overlays lists (`lists`), their visibility, GoTo and delete
//   (FeatureDataStoreMapOverlay, FeatureSetHierarchyListItem,
//   FileOverlayContentHandler). A delete is ImportReceiver.remove: the
//   importer drops the file from the store, then the file is deleted;
// - ImportFileSortedListener: a sorted file the store already has is gone
//   to (its handler's goTo), whatever the flags, as 5.5 does. A file the
//   store hasn't is looked for among the GeoPackages' handlers (G4.2b), as
//   URIContentManager asks each content resolver; so is a notice's.
//
// Engine calls are made on the main actor.

import Combine
import Foundation
import MacTAKCot

/// The engine calls the file overlays need (EngineBridge in the app).
@MainActor
public protocol OverlayEngine: AnyObject {
    func addOverlay(path: String, hint: String)
    /// SpatialDbContentSource.importData, in the engine (G4.1c).
    func importOverlay(path: String, hint: String, hide: Bool)
    func removeOverlay(path: String)
    /// Shows or hides a file's folder, `trail` its folders from the root
    /// down, or the whole file with no trail.
    func setOverlayVisible(path: String, trail: [String]?, visible: Bool)
    /// The store's files and types; nil until the store opens.
    func overlays() -> [(path: String, type: String)]?
    /// OverlayStore.roots: eight fields a row; nil until the store opens.
    /// `box` (west, south, east, north) is the field of view, or nil.
    func overlayRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]?
    /// What the engine's worker has done since the last call.
    func overlayResults() -> [(kind: String, path: String, ok: Bool)]
    /// OverlayStore.children (G4.2c): a folder's rows, 13 fields each, by
    /// distance from `from`, or by name with none; nil until the store opens.
    func overlayChildren(path: String, trail: [String], from: (lat: Double, lon: Double)?) -> [String]?
    /// OverlayStore.find (G4.2c): a content source's features named like
    /// `terms`, in the field of view `box` (nil: none).
    func findOverlayFeatures(type: String, terms: String,
                             box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]?
    /// A feature's eye and delete in the store (G4.2c).
    func setOverlayFeatureVisible(fid: Int64, visible: Bool)
    func deleteOverlayFeature(fid: Int64)
    /// A feature's details by its GeoPackage (nil: the file overlays'
    /// store) and id (G4.2c2, `EngineBridge.featureDetails`); nil when gone.
    func featureDetails(geoPackage: String?, fid: Int64) -> [String]?
    /// A feature's label on the map (G4.2c2, FeaturesLabelControl's
    /// setShapeLabelVisible).
    func setFeatureLabelVisible(geoPackage: String?, fid: Int64, visible: Bool)
    /// The style editor on the store (G4.2c3): opens one on what `spec`
    /// names (its id and state; empty when it can't), makes a change in
    /// one (its state after; empty once closed), and closes one.
    func featureEditOpen(spec: [String]) -> [String]
    func featureEditChange(id: Int, what: String, value: String) -> [String]
    func featureEditClose(id: Int)
}

/// How a notice looks: NotificationUtil's colours.
public enum NoticeTone: Sendable, Equatable { case blue, green, red, white }

/// 5.5's NotificationUtil, as the app posts notices.
@MainActor
public protocol ImportNotifier: AnyObject {
    /// A notice; one posted again with the same id replaces it. A tap on a
    /// notice with `zoomTo` goes to that file (ZOOM_TO_FILE_ACTION).
    func post(id: String, title: String, message: String?, tone: NoticeTone, zoomTo: String?)
    /// A notice whose tap opens the Overlay Manager at Network Resources
    /// (MANAGE_HIERARCHY, G4.1d).
    func postOpeningNetworkResources(id: String, title: String, message: String?, tone: NoticeTone)
}

extension ImportNotifier {
    public func postOpeningNetworkResources(id: String, title: String, message: String?, tone: NoticeTone) {
        post(id: id, title: title, message: message, tone: tone, zoomTo: nil)
    }
}

@MainActor
public final class FileOverlays: ObservableObject {
    /// 5.5's atak/ directory for this copy of the app.
    public let atakDir: URL
    private var scanned = false
    /// The engine, once its store is open.
    private weak var engine: OverlayEngine?
    private var importers: [SpatialDbImporter] = []
    private let manager: ImporterManager?
    /// Called once the launch scan's engine calls are made.
    public var onScanned: (() -> Void)?
    /// The notices (NotificationUtil); nil posts none.
    public weak var notifier: ImportNotifier?
    /// Fits the map to points (ATAKUtilities.scaleToFit).
    public var fit: (([CotPoint]) -> Void)?
    /// The GeoPackages' content resolver (G4.2b), for goTo.
    public weak var geoPackages: GeoPackageImporter?
    /// The imports waiting for their parse, by path: their options and notice.
    private var pending: [String: (options: ImportOptions, notice: String)] = [:]
    /// Bumped when the store changes: the Overlay Manager rebuilds.
    @Published public private(set) var revision = 0

    /// ImportFileSortedListener, for the resolvers (ImportResolvers).
    public nonisolated let sortedListener: FileSortedListener
    private let sorted = SortedListener()

    public init(atakDir: URL, importers manager: ImporterManager? = nil) {
        self.atakDir = atakDir
        self.manager = manager
        sortedListener = sorted
        sorted.overlays = self
        guard let manager else { return }
        for source in SpatialDbContentSource.all {
            // XXX in 5.5 too: "resolve type v. content type post 3.3"
            for contentType in [source.type, source.contentType] {
                let importer = SpatialDbImporter(contentType: contentType, source: source, overlays: self)
                importers.append(importer)
                manager.registerImporter(importer)
            }
        }
    }

    /// The app's ATAK directory: Application Support/macTAK, or
    /// Application Support/macTAK/suites/<suite> for a --settings-suite
    /// copy. 5.5's layout goes under it: overlays/, Databases/.
    public nonisolated static func appDirectory(suite: String?) throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
            .appendingPathComponent("macTAK", isDirectory: true)
        if let suite { dir = dir.appendingPathComponent("suites", isDirectory: true).appendingPathComponent(suite) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The launch refresh and scan, once, when the engine's store is open;
    /// false while it isn't yet (call again).
    @discardableResult
    public func scanWhenReady(_ engine: OverlayEngine) -> Bool {
        guard !scanned else { return true }
        guard let stored = engine.overlays() else { return false }
        scanned = true
        self.engine = engine
        let atakDir = atakDir, paths = stored.map(\.path)
        Task.detached(priority: .utility) {
            let plan = OverlaysScanner.fullScan(atakDir: atakDir, stored: paths)
            await MainActor.run { [weak engine] in
                guard let engine else { return }
                for path in plan.removals { engine.removeOverlay(path: path) }
                for add in plan.adds { engine.addOverlay(path: add.path, hint: add.hint) }
                self.onScanned?()
            }
        }
        return true
    }

    // MARK: - importing

    /// SpatialDbContentSource.importData: file: URIs only. The engine drops
    /// a file it has and parses it again; `poll` hears how it went.
    func importData(_ uri: URL, source: SpatialDbContentSource, options: ImportOptions) -> ImportResult {
        guard uri.isFileURL, let engine else { return .failure }
        let path = uri.path, notice = NotificationUtil.reserveNotifyId()
        if options.showNotifications {
            notifier?.post(id: notice, title: "Starting Import: \(uri.lastPathComponent)", message: nil,
                           tone: .blue, zoomTo: nil)
        }
        pending[path] = (options, notice)
        engine.importOverlay(path: path, hint: source.providerHint(for: uri), hide: options.hideFile)
        return .success
    }

    /// SpatialDbContentSource.deleteData.
    func deleteData(_ uri: URL) -> Bool {
        guard let engine else { return false }
        engine.removeOverlay(path: uri.path)
        return true
    }

    /// What the engine has done since the last call: the notices, zoom to
    /// file, and an Overlay Manager refresh. The app calls it each tick.
    public func poll() {
        guard let engine else { return }
        let results = engine.overlayResults()
        guard !results.isEmpty else { return }
        for r in results where r.kind == "add" || r.kind == "import" {
            parsed(r.path, ok: r.ok, imported: r.kind == "import")
        }
        revision += 1
    }

    private func parsed(_ path: String, ok: Bool, imported: Bool) {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if !ok {
            // processFile's notifyUserOfError
            notifier?.post(id: SpatialDbContentSource.getNotificationId(), title: "Error processing file: \(name)",
                           message: "Failed to parse \(name)", tone: .white, zoomTo: nil)
        }
        guard imported, let import_ = pending.removeValue(forKey: path) else { return }
        if import_.options.showNotifications {
            notifier?.post(id: import_.notice, title: (ok ? "Finished Import: " : "Failed Import: ") + name,
                           message: nil, tone: ok ? .green : .red, zoomTo: ok ? path : nil)
        }
        if ok && import_.options.zoomToFile { goTo(path: path) }
    }

    // MARK: - the File Overlays lists

    /// The lists under File Overlays, one per content source in 5.5's
    /// order, their rows in the field of view `box` when one is given. The
    /// rows `open` names (by uid) hold their children (G4.2c), by distance
    /// from `from`, or by name with none.
    public func lists(in box: (west: Double, south: Double, east: Double, north: Double)? = nil,
                      open: Set<String> = [], from: CotPoint? = nil) -> [FileOverlayList] {
        guard let flat = engine?.overlayRoots(box: box) else { return [] }
        let rows = Self.parseRoots(flat)
        return SpatialDbContentSource.all.map { source in
            FileOverlayList(type: source.type, title: source.groupName, icon: source.iconPath,
                            rows: rows.filter { $0.type == source.type && $0.inView }
                                .map { FeatureChildren.open($0.row, open: open, from: from, read: children) })
        }
    }

    /// A folder's rows from the store (OverlayStore.children).
    private func children(_ row: FileOverlayRow, from: CotPoint?) -> [String] {
        engine?.overlayChildren(path: row.path, trail: row.trail, from: from.map { ($0.lat, $0.lon) }) ?? []
    }

    /// FeatureDataStoreHierarchyListItem.find for a content source's list
    /// (G4.2c): its features whose names hold `terms`, in the field of view
    /// `box` when one is given.
    public func find(type: String, terms: String,
                     box: (west: Double, south: Double, east: Double, north: Double)? = nil) -> [FeatureRow] {
        FeatureChildren.features(engine?.findOverlayFeatures(type: type, terms: terms, box: box) ?? [],
                                 store: .overlays, geoPackage: nil)
    }

    /// FeatureHierarchyListItem.setVisible.
    public func setVisible(feature: FeatureRow, _ visible: Bool) {
        guard feature.visible != nil else { return }
        engine?.setOverlayFeatureVisible(fid: feature.fid, visible: visible)
    }

    /// A feature's details (G4.2c2), as a click on it would find them; nil
    /// when it is gone.
    public func details(of feature: FeatureRow) -> FeatureDetails? {
        engine?.featureDetails(geoPackage: feature.geoPackage, fid: feature.fid).flatMap { FeatureChildren.details($0) }
    }

    /// The engine's answer for a click on a feature (`EngineBridge.featureAt`)
    /// as its details, the click at `clickPoint`.
    public nonisolated static func details(_ flat: [String], clickPoint: CotPoint?) -> FeatureDetails? {
        FeatureChildren.details(flat, clickPoint: clickPoint)
    }

    /// A feature's label on the map (5.5's `labels_on`).
    public func setLabelVisible(feature: FeatureRow, _ visible: Bool) {
        engine?.setFeatureLabelVisible(geoPackage: feature.geoPackage, fid: feature.fid, visible: visible)
    }

    /// The style editor's calls (G4.2c3, FeatureEditor).
    func editOpen(_ spec: [String]) -> [String] { engine?.featureEditOpen(spec: spec) ?? [] }
    func editChange(_ id: Int, what: String, value: String) -> [String] {
        engine?.featureEditChange(id: id, what: what, value: value) ?? []
    }
    func editClose(_ id: Int) { engine?.featureEditClose(id: id) }

    /// FeatureHierarchyListItem.delete: the feature leaves the store.
    public func delete(feature: FeatureRow) {
        guard feature.deletable else { return }
        engine?.deleteOverlayFeature(fid: feature.fid)
    }

    /// OverlayStore.roots' rows: path, type, folder, shown, child count,
    /// descendant count, bounds ("minX,minY,maxX,maxY" or ""), in view.
    static func parseRoots(_ flat: [String]) -> [(type: String, row: FileOverlayRow, inView: Bool)] {
        stride(from: 0, to: flat.count - flat.count % 8, by: 8).map { i in
            let b = flat[i + 6].split(separator: ",").compactMap { Double($0) }
            let bounds = b.count == 4 ? GeoBounds(south: b[1], west: b[0], north: b[3], east: b[2]) : nil
            let row = FileOverlayRow(path: flat[i], folder: flat[i + 2], visible: flat[i + 3] == "1",
                                     childCount: Int(flat[i + 4]) ?? 0, descendantCount: Int(flat[i + 5]) ?? 0,
                                     bounds: bounds)
            return (flat[i + 1], row, flat[i + 7] == "1")
        }
    }

    /// Every row of one source, the field of view aside.
    private func rows(ofType type: String) -> [FileOverlayRow] {
        guard let flat = engine?.overlayRoots(box: nil) else { return [] }
        return Self.parseRoots(flat).filter { $0.type == type }.map(\.row)
    }

    /// FeatureDataStoreMapOverlay.ListItem.getChildFiles: the source's
    /// files, each once (G4.5c2's data package export).
    public func paths(ofType type: String) -> [String] {
        var seen = Set<String>()
        return rows(ofType: type).map(\.path).filter { seen.insert($0).inserted }
    }

    /// FeatureSetHierarchyListItem.setVisible.
    public func setVisible(_ row: FileOverlayRow, _ visible: Bool) {
        engine?.setOverlayVisible(path: row.path, trail: row.trail, visible: visible)
    }

    /// FeatureDataStoreHierarchyListItem.setVisible: every feature set of
    /// the source's type.
    public func setVisible(type: String, _ visible: Bool) {
        for path in Set(rows(ofType: type).map(\.path)) {
            engine?.setOverlayVisible(path: path, trail: nil, visible: visible)
        }
    }

    /// The file's handler's goTo (URIContentManager.getHandler): the
    /// store's (FileOverlayContentHandler), else a GeoPackage's. Fits the
    /// file's bounds; nothing without a handler or bounds.
    public func goTo(path: String) {
        let row = engine?.overlayRoots(box: nil).flatMap { Self.parseRoots($0).first(where: { $0.row.path == path }) }
        if let row {
            if let bounds = row.row.bounds { fit?(bounds.corners) }
            return
        }
        geoPackages?.goTo(path: path)
    }

    /// Each stored file's overlay, shown when any root folder is (one store
    /// query; FileOverlayContentHandler is a Visibility).
    public func visibilityByPath() -> [String: Bool] {
        guard let flat = engine?.overlayRoots(box: nil) else { return [:] }
        var out: [String: Bool] = [:]
        for r in Self.parseRoots(flat) { out[r.row.path] = (out[r.row.path] ?? false) || r.row.visible }
        return out
    }

    /// FileOverlayContentHandler for a stored file (G4.5c, a data package's
    /// file): its name, its content source's type (getContentType) and
    /// whether it is shown; nil when the store hasn't the file.
    public func contentInfo(path: String) -> FileContentInfo? {
        guard let flat = engine?.overlayRoots(box: nil) else { return nil }
        let rows = Self.parseRoots(flat).filter { $0.row.path == path }
        guard let first = rows.first else { return nil }
        return FileContentInfo(title: URL(fileURLWithPath: path).lastPathComponent, contentType: first.type,
                               visible: rows.contains { $0.row.visible })
    }

    /// Shows or hides a whole file's overlay.
    public func setVisible(path: String, _ visible: Bool) {
        guard visibilityByPath()[path] != nil else { return }
        engine?.setOverlayVisible(path: path, trail: nil, visible: visible)
    }

    /// A file's overlay leaves the store (its content handler's
    /// deleteContent, or ImportReceiver.remove); the file is the caller's.
    public func removeContent(path: String) {
        guard let flat = engine?.overlayRoots(box: nil),
              let type = Self.parseRoots(flat).first(where: { $0.row.path == path })?.type,
              let source = SpatialDbContentSource.all.first(where: { $0.type == type }),
              let importer = manager?.findImporter(contentType: source.contentType, mime: source.fileMimeType)
        else { return }
        _ = importer.deleteData(URL(fileURLWithPath: path), mime: source.fileMimeType)
    }

    /// FeatureSetHierarchyListItem.delete: the row's file, from the store
    /// and the disk (ImportReceiver.remove).
    public func delete(_ row: FileOverlayRow) {
        guard let type = engine?.overlayRoots(box: nil).map(Self.parseRoots)?
            .first(where: { $0.row.path == row.path })?.type,
              let source = SpatialDbContentSource.all.first(where: { $0.type == type }) else { return }
        remove([row.path], source: source)
    }

    /// FeatureDataStoreMapOverlay.ListItem.delete: every file of the source.
    public func delete(type: String) {
        guard let source = SpatialDbContentSource.all.first(where: { $0.type == type }) else { return }
        remove(Array(Set(rows(ofType: type).map(\.path))).sorted(), source: source)
    }

    /// ImportReceiver's DELETE: the importer for the source's content and
    /// MIME type drops each file, which is then deleted from the disk.
    private func remove(_ paths: [String], source: SpatialDbContentSource) {
        guard let manager,
              let importer = manager.findImporter(contentType: source.contentType, mime: source.fileMimeType)
        else {
            NSLog("FileOverlays: no importer to delete \(source.contentType) files")
            return
        }
        for path in paths {
            let uri = URL(fileURLWithPath: path)
            _ = importer.deleteData(uri, mime: source.fileMimeType)
            try? FileManager.default.removeItem(at: uri)
        }
    }

    /// ImportFileSortedListener: a sorted file the store has is gone to.
    private final class SortedListener: FileSortedListener, @unchecked Sendable {
        weak var overlays: FileOverlays?

        func onFileSorted(_ n: ImportResolver.FileSortedNotification) {
            guard !n.dstUri.isEmpty, let uri = URL(string: n.dstUri) else { return }
            Task { @MainActor [weak overlays] in overlays?.goTo(path: uri.path) }
        }
    }
}

/// 5.5's WktImporter: one content source's importer for one content type.
@MainActor
final class SpatialDbImporter: Importer {
    let contentType: String
    let source: SpatialDbContentSource
    private unowned let overlays: FileOverlays

    init(contentType: String, source: SpatialDbContentSource, overlays: FileOverlays) {
        self.contentType = contentType
        self.source = source
        self.overlays = overlays
    }

    var supportedMIMETypes: Set<String> { source.supportedMIMETypes }

    func importData(_ uri: URL, mime: String, options: ImportOptions) -> ImportResult {
        overlays.importData(uri, source: source, options: options)
    }

    func deleteData(_ uri: URL, mime: String) -> Bool {
        uri.isFileURL && overlays.deleteData(uri)
    }
}
