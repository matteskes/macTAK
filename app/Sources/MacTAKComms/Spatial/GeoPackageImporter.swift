// GeoPackageImporter.swift — the app half of ATAK 5.5's com.atakmap.android.
// gpkg package (G4.2b): GeopackageMapComponent, GeoPackageImporter, its
// content resolver and its "Geopackage" overlay. The engine keeps the
// layers and the import catalog (mactak.render.GeoPackages); this side says
// what to import, posts the notices and lists the files.
//
// As 5.5:
// - at start-up the kernel resolver (GeoPackageImportResolver) joins the
//   import resolvers, and this importer the importers, for "GeoPackage",
//   application/octet-stream. The engine reloads the catalogued imports and
//   opens overlays/' GeoPackages on its own;
// - importData takes file: URIs. With SHOW_NOTIFICATIONS it posts "Starting
//   Import: <name>", then, as the engine answers, "Finished Import: <name>"
//   (green), "Skipped Duplicate Import: <name>" (green; the file was
//   imported and hasn't changed) or "Failed Import: <name>" (red), the
//   first two going to the file when tapped. ZOOM_TO_FILE goes to the file
//   whatever the result; HIDE_FILE hides it (the engine does that);
// - deleteData drops the file's layer, catalog row and handler. A delete
//   from the Overlay Manager is ImportReceiver.remove: that, then the file
//   is deleted. A delete of one of a GeoPackage's rows (a
//   FeatureSetHierarchyListItem) does nothing: it looks for its file through
//   DataSourceDataStoreControl, which a GeoPackage's store isn't, and logs
//   "Failed to find group file to delete";
// - the "Geopackage" overlay lists one list per file (GeoPackageMapOverlay,
//   titled by the file's name), and under it the file's root folders.
//   Those rows have no GoTo either (no file, no handler); the file's
//   handler goes to the gpkg_contents extents (GeoPackageContentResolver).
//
// Engine calls are made on the main actor.

import Combine
import Foundation
import MacTAKCot

/// The engine calls the GeoPackage layers need (EngineBridge in the app).
@MainActor
public protocol GeoPackageEngine: AnyObject {
    /// GeoPackageImporter.importData, in the engine; `geoPackageResults` answers.
    func importGeoPackage(path: String, hide: Bool)
    /// GeoPackageImporter.deleteData.
    func deleteGeoPackage(path: String)
    /// Shows or hides a file's folder, `trail` its folders from the root
    /// down, or the whole file with no trail.
    func setGeoPackageVisible(path: String, trail: [String]?, visible: Bool)
    /// The imports done since the last call, and what each came to:
    /// "SUCCESS", "IGNORE" or "FAILURE".
    func geoPackageResults() -> [(path: String, result: String)]
    /// The "Geopackage" rows, eight fields each (OverlayStore.roots'); nil
    /// until the layers open. `box` (west, south, east, north) is the field
    /// of view, or nil.
    func geoPackageRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]?
    /// A file's content handler bounds, "minX,minY,maxX,maxY"; nil with none.
    func geoPackageBounds(path: String) -> String?
    /// GeoPackages.children (G4.2c): a folder's rows, as overlayChildren's.
    func geoPackageChildren(path: String, trail: [String], from: (lat: Double, lon: Double)?) -> [String]?
    /// GeoPackages.find (G4.2c): a file's features named like `terms`.
    func findGeoPackageFeatures(path: String, terms: String,
                                box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]?
}

@MainActor
public final class GeoPackageImporter: Importer, ObservableObject {
    /// The kernel resolver, for the import resolvers (addImporterClass).
    public nonisolated let resolver: GeoPackageImportResolver
    /// The engine, once its layers are open.
    private weak var engine: GeoPackageEngine?
    /// The notices (NotificationUtil); nil posts none.
    public weak var notifier: ImportNotifier?
    /// Fits the map to points (ATAKUtilities.scaleToFit).
    public var fit: (([CotPoint]) -> Void)?
    /// The imports waiting for the engine, by path: their options and notice.
    private var pending: [String: (options: ImportOptions, notice: String)] = [:]
    /// Bumped when the layers change: the Overlay Manager rebuilds.
    @Published public private(set) var revision = 0

    public init(atakDir: URL, importers: ImporterManager? = nil) {
        resolver = GeoPackageImportResolver(atakDir: atakDir)
        importers?.registerImporter(self)
    }

    /// The engine, once the map runs (its layers open with it).
    public func attach(_ engine: GeoPackageEngine) {
        self.engine = engine
    }

    // MARK: - Importer

    public var contentType: String { GeoPackageImportResolver.contentTypeGeoPackage }
    public var supportedMIMETypes: Set<String> { [GeoPackageImportResolver.mimeTypeGeoPackage] }

    public func importData(_ uri: URL, mime: String, options: ImportOptions) -> ImportResult {
        guard uri.isFileURL, let engine else { return .failure }
        let path = uri.path, notice = NotificationUtil.reserveNotifyId()
        if options.showNotifications {
            notifier?.post(id: notice, title: "Starting Import: \(uri.lastPathComponent)", message: nil,
                           tone: .blue, zoomTo: nil)
        }
        pending[path] = (options, notice)
        engine.importGeoPackage(path: path, hide: options.hideFile)
        return .success
    }

    public func deleteData(_ uri: URL, mime: String) -> Bool {
        guard uri.isFileURL, let engine else { return false }
        engine.deleteGeoPackage(path: uri.path)
        revision += 1
        return true
    }

    /// What the engine made of the imports since the last call: the
    /// notices, zoom to file, and an Overlay Manager refresh. The app calls
    /// it each tick.
    public func poll() {
        guard let engine else { return }
        let results = engine.geoPackageResults()
        guard !results.isEmpty else { return }
        for r in results { finished(r.path, result: r.result) }
        revision += 1
    }

    private func finished(_ path: String, result: String) {
        guard let import_ = pending.removeValue(forKey: path) else { return }
        let name = URL(fileURLWithPath: path).lastPathComponent
        if import_.options.showNotifications {
            switch result {
            case "SUCCESS":
                notifier?.post(id: import_.notice, title: "Finished Import: \(name)", message: nil, tone: .green,
                               zoomTo: path)
            case "IGNORE":
                notifier?.post(id: import_.notice, title: "Skipped Duplicate Import: \(name)", message: nil,
                               tone: .green, zoomTo: path)
            default: // DEFERRED & ERROR
                notifier?.post(id: import_.notice, title: "Failed Import: \(name)", message: nil, tone: .red,
                               zoomTo: nil)
            }
        }
        if import_.options.zoomToFile { goTo(path: path) }
    }

    // MARK: - the "Geopackage" overlay

    /// One list per file, in the layers' order, its rows its root folders
    /// in the field of view `box` when one is given. The rows `open` names
    /// (by uid) hold their children (G4.2c), as FileOverlays.lists'.
    public func lists(in box: (west: Double, south: Double, east: Double, north: Double)? = nil,
                      open: Set<String> = [], from: CotPoint? = nil) -> [FileOverlayList] {
        guard let flat = engine?.geoPackageRoots(box: box) else { return [] }
        var lists: [FileOverlayList] = []
        for r in FileOverlays.parseRoots(flat) {
            var row = r.row
            row.store = .geoPackage
            row.bounds = nil
            if lists.last?.geoPackage != row.path {
                lists.append(FileOverlayList(type: r.type, title: URL(fileURLWithPath: row.path).lastPathComponent,
                                             icon: OverlayTree.drawable("gpkg"), rows: [], geoPackage: row.path))
            }
            if r.inView {
                lists[lists.count - 1].rows.append(FeatureChildren.open(row, open: open, from: from, read: children))
            }
        }
        return lists
    }

    /// A folder's rows from its file's layer (GeoPackages.children).
    private func children(_ row: FileOverlayRow, from: CotPoint?) -> [String] {
        engine?.geoPackageChildren(path: row.path, trail: row.trail, from: from.map { ($0.lat, $0.lon) }) ?? []
    }

    /// FeatureDataStoreHierarchyListItem.find for a GeoPackage's list
    /// (G4.2c): its features whose names hold `terms`, in `box` when given.
    public func find(path: String, terms: String,
                     box: (west: Double, south: Double, east: Double, north: Double)? = nil) -> [FeatureRow] {
        FeatureChildren.features(engine?.findGeoPackageFeatures(path: path, terms: terms, box: box) ?? [],
                                 store: .geoPackage, geoPackage: path)
    }

    /// FeatureSetHierarchyListItem.setVisible.
    public func setVisible(_ row: FileOverlayRow, _ visible: Bool) {
        engine?.setGeoPackageVisible(path: row.path, trail: row.trail, visible: visible)
        revision += 1
    }

    /// FeatureDataStoreHierarchyListItem.setVisible: the whole file.
    public func setVisible(path: String, _ visible: Bool) {
        engine?.setGeoPackageVisible(path: path, trail: nil, visible: visible)
        revision += 1
    }

    /// GeoPackageMapOverlay's ListItem.delete (ImportReceiver.remove): the
    /// file leaves the map and the catalog, then the disk.
    public func delete(path: String) {
        let uri = URL(fileURLWithPath: path)
        _ = deleteData(uri, mime: GeoPackageImportResolver.mimeTypeGeoPackage)
        try? FileManager.default.removeItem(at: uri)
    }

    /// FeatureSetHierarchyListItem.delete on a GeoPackage's row: its file
    /// can't be found, so nothing is deleted.
    public func delete(_ row: FileOverlayRow) {
        NSLog("FeatureSetHierarchyListItem: Failed to find group file to delete")
    }

    /// The file's content handler bounds (GeoPackageContentResolver); nil
    /// when it has none.
    public func bounds(path: String) -> GeoBounds? {
        guard let flat = engine?.geoPackageBounds(path: path) else { return nil }
        let b = flat.split(separator: ",").compactMap { Double($0) }
        return b.count == 4 ? GeoBounds(south: b[1], west: b[0], north: b[3], east: b[2]) : nil
    }

    /// GeoPackageContentHandler.goTo: fit the file's bounds; nothing without them.
    public func goTo(path: String) {
        guard let bounds = bounds(path: path) else { return }
        fit?(bounds.corners)
    }
}
