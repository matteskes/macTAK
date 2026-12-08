// OverlayManagerView.swift — the Overlay Manager (G3.11b): 5.5's hierarchy
// pane as a section of the map's sidebar, a tree of the map's items by kind
// (OverlayTree, G3.11a). What 5.5 does, and how it shows here:
//
// - the bar (HierarchyListReceiver): search over the titles, the two sorts
//   (Alphabetical, Distance from you or else the map's centre), the
//   filters (Show All, off keeping only what is on screen, kept in the
//   `fov_filter` setting; Self-Authored), and Multi-Select, which asks for
//   its action first (multiselectPrompt): Edit Features (G4.2c3) or Delete
//   (Export comes with G4.8);
// - a row (HierarchyListAdapter.getView): its visibility (an eye: shown,
//   partly shown for a list, hidden), its icon in its colour, its title
//   ("[Untitled Item]" when empty, this device's callsign for its uid),
//   and under it a list's count, or an item's position and its range,
//   bearing and altitude from you (adaptLocationItem); a route's first
//   point instead (RouteListModel.getDescription). The selected item's row
//   is green (0x8000AF4F);
// - a click (HierarchyListItemClickListener): a list opens (5.5 pushes it;
//   here it expands in place); an item is gone to (GoTo: the map fits it
//   and focuses a point) and selected, shown if hidden, and a second click
//   unselects it; selecting opens what 5.5's radial and details do here, a
//   point's inspector. A route's click opens its actions (Details, Send,
//   Edit, Delete) under it, shows it and goes to it, unselected
//   (RouteListItem.onClick);
// - a right-click opens the item's actions, as its radial would on the map;
// - Multi-Select checks rows (a list checks all of it; unchecking a row
//   under a checked list unchecks the list, keeping its other rows), then
//   Delete asks ("Are you sure?", 5.5's delete_items_confirmation) and
//   deletes them. Edit Features checks only the rows 5.5 would accept (File
//   Overlays and the file overlays' lists, folders and features), and Edit
//   opens the style editor on the highest checked.
//
// - File Overlays (G4.1c): a list per content source, a row per root folder
//   of each imported file. A row's eye shows or hides it in the store, its
//   pan button goes to the file (FeatureSetHierarchyListItem's panButton,
//   when the file has bounds), and Multi-Select deletes files, from the
//   disk too. A row opens (G4.2c, where 5.5 pushes it) onto the folders
//   below it, rows of their own, and then its features
//   (FeatureHierarchyListItem): a feature's icon in its colour, its
//   position, range and bearing (adaptLocationItem), its eye where the
//   store keeps one, and a click that goes to it as to an item (a point
//   as a marker, a shape fitted) and selects it. Multi-Select deletes a
//   feature from the store. A search finds features by name, through
//   each source list's find. A folder row and a feature row have the edit
//   button (G4.2c3), which opens the style editor.
//
// - Network Resources (G4.1d): a row per remote resource, its status dot
//   (green when its file is here, else red), its type and sub-links, an eye
//   once its files are imported, and 5.5's buttons: Download (or Stream
//   with a refresh; "Verify Download" first), Edit, and Delete ("Verify
//   Delete": local content only, or content and configuration). Share
//   sends a mission package, which comes with G4.5c. The list's + opens
//   the Import Manager, as its header's button does.
//
// - Data Packages (G4.5c2): a row per package, its map items and files
//   under it. The list's buttons: Create (Select Items), and Save while a
//   package is modified (Download and the transfer log come with G5). A
//   package's: its size in its colour (grey, yellow from a third of the
//   20 MB limit, red from two thirds), Save while modified, Send (G5),
//   Delete; and its header's (5.5's, when it is open): Edit, Add, Save,
//   Delete Contents. A content's: "Not Found" and Extract when it isn't
//   here, Open for a file something opens, and Delete (remove it from the
//   package, the map, or both). A file row's long press (here its menu)
//   shows its details; its click extracts it when it isn't here, else
//   goes to it. Multi-Select's Delete asks once whether the packages'
//   contents go too. Overlays in Select Items is this tree, only what can
//   go into a package, with Done.
//
// What each action does to the items is OverlayManager's (MacTAKComms),
// which the tests drive; the map leaves hidden items off (MapMarkerSync).

import AppKit
import Combine
import MacTAKComms
import MacTAKCore
import MacTAKCot
import SwiftUI

@MainActor
final class OverlayManagerModel: ObservableObject {
    enum SortChoice: String, CaseIterable, Identifiable {
        case alphabetical = "Alphabetical", distance = "Distance"
        var id: String { rawValue }
    }

    /// FOVFilter.PREF: true keeps only what is on screen ("Show All" off).
    static let fovFilterKey = "fov_filter"

    @Published var search = "" { didSet { refresh() } }
    @Published var sort = SortChoice.alphabetical { didSet { refresh() } }
    @Published var showAll: Bool {
        didSet {
            settings.set(!showAll, forKey: Self.fovFilterKey)
            refresh()
        }
    }
    @Published var selfAuthored = false { didSet { refresh() } }
    @Published var multiSelect = false { didSet { if !multiSelect { checked = [] } } }
    /// The Multi-Select action chosen (multiselectPrompt's tiles).
    @Published private(set) var selectAction = SelectAction.delete
    enum SelectAction: Equatable {
        /// HierarchyListUserDelete.
        case delete
        /// FeatureEditListUserSelect (G4.2c3).
        case editFeatures
        /// HierarchyListUserMissionPackage (G4.5c2): for this package, or a
        /// new or existing one.
        case dataPackage(String?)
    }
    /// The rows checked in Multi-Select, by node id.
    @Published var checked: Set<String> = []
    /// The lists open, by node id.
    @Published var expanded: Set<String> = []
    /// The File Overlays rows open, by row uid: the store reads their
    /// children (G4.2c).
    private var openFiles: Set<String> = []
    /// The item selected (highlighted), by uid.
    @Published private(set) var selected: String?
    /// The route whose actions show.
    @Published private(set) var routeActionsOpen: String?
    @Published var confirmingDelete = false
    @Published var sendingLine: RangeBearingLine?
    @Published var sendFailure: String?
    /// The resource rows waiting on "Verify Download" and "Verify Delete".
    @Published var verifyingDownload: OverlayTree.Node?
    @Published var verifyingDelete: OverlayTree.Node?
    /// The Data Packages list's dialogs (G4.5c2).
    var dataPackagesUI: DataPackagesUI?
    /// Whether the Data Package tool has opened the list: it then shows
    /// when empty, so its + can create the first package.
    @Published private(set) var dataPackagesOpened = false
    /// A row to scroll the sidebar to (the Data Package tool's list).
    @Published var scrollTarget: String?
    /// Opens the Import Manager (the list's add button) and the edit dialog.
    var showImportManager: (() -> Void)?
    var editResource: ((RemoteResource) -> Void)?
    /// The tree as last built: the lists, or a search's results.
    @Published private(set) var rows: [OverlayTree.Node] = []

    let connections: ServerConnections
    let overlays: OverlayManager
    let host: EngineHost
    let units: UnitPreferences
    let pointActions: PointActions
    let routeActions: RouteActions
    private let settings: UserDefaults
    /// A feature row's click opens its details (G4.2c2).
    private let featureInspector: FeatureInspector
    /// A row's edit button and Edit Features open the style editor (G4.2c3).
    private let featureEditor: FeatureEditor
    private let icon: (String) -> MarkerIcon?
    private var watches: [AnyCancellable] = []
    private var timer: Timer?
    private var refreshPending = false

    init(connections: ServerConnections, host: EngineHost, units: UnitPreferences, settings: UserDefaults,
         pointActions: PointActions, routeActions: RouteActions, featureInspector: FeatureInspector,
         featureEditor: FeatureEditor, icon: @escaping (String) -> MarkerIcon?) {
        self.connections = connections
        self.featureInspector = featureInspector
        self.featureEditor = featureEditor
        overlays = connections.overlays
        self.host = host
        self.units = units
        self.settings = settings
        self.pointActions = pointActions
        self.routeActions = routeActions
        self.icon = icon
        showAll = !settings.bool(forKey: Self.fovFilterKey)
        watches = [connections.items.changed.sink { [weak self] in self?.refresh() }]
            + [overlays.objectWillChange, connections.pointEditor.objectWillChange]
            .map { $0.sink { [weak self] _ in self?.scheduleRefresh() } }
        if let files = overlays.files {
            watches.append(files.$revision.sink { [weak self] _ in self?.scheduleRefresh() })
        }
        if let geoPackages = overlays.geoPackages {
            watches.append(geoPackages.$revision.sink { [weak self] _ in self?.scheduleRefresh() })
        }
        if let resources = overlays.resources {
            watches.append(resources.$revision.sink { [weak self] _ in self?.scheduleRefresh() })
        }
        if let packages = overlays.dataPackages {
            watches.append(packages.$revision.sink { [weak self] _ in self?.scheduleRefresh() })
        }
        // the view moves and things move: the filter and the distances follow (onMapMoved)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: - building

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshPending = false
                self?.refresh()
            }
        }
    }

    func refresh() {
        let view = host.viewState
        var filters = OverlayTree.Filters()
        if !showAll, let v = view { filters.fieldOfView = Self.fieldOfView(v) }
        if selfAuthored { filters.author = connections.uid }
        let sort = treeSort(view)
        let box = filters.fieldOfView?.box
        let from: CotPoint? = if case .distance(let p) = sort { p } else { nil }
        let files = overlays.files?.lists(in: box, open: openFiles, from: from) ?? []
        let geoPackages = overlays.geoPackages?.lists(in: box, open: openFiles, from: from) ?? []
        let resources = overlays.resources?.rows() ?? []
        let items = overlays.items()
        let packages = overlays.dataPackages?.lists(items: items) ?? []
        var tree = OverlayTree.build(items, files: files, geoPackages: geoPackages, resources: resources,
                                     dataPackages: packages, showEmptyDataPackages: dataPackagesOpened,
                                     filters: filters, sort: sort)
        if multiSelect, case .dataPackage = selectAction { tree = overlays.packageExportTree(tree) }
        let next = search.isEmpty ? tree : OverlayTree.search(search, in: tree, sort: sort) { [overlays] list, term in
            if let type = list.fileSource { return overlays.files?.find(type: type, terms: term, box: box) ?? [] }
            if let path = list.geoPackage { return overlays.geoPackages?.find(path: path, terms: term, box: box) ?? [] }
            return []
        }
        if next != rows { rows = next }
        if let s = selected, !Self.contains(tree, uid: s) { selected = nil }
    }

    private func treeSort(_ view: EngineBridge.ViewState?) -> OverlayTree.Sort {
        switch sort {
        case .alphabetical: return .alphabetical
        case .distance: return reference(view).map { .distance(from: $0) } ?? .alphabetical
        }
    }

    /// HierarchyListAdapter.getCurrentLocation: you, else the map's centre.
    private func reference(_ view: EngineBridge.ViewState?) -> CotPoint? {
        if let me = connections.me.location { return me.point }
        guard let c = view?.center, c.lat.isFinite, c.lon.isFinite else { return nil }
        return CotPoint(lat: c.lat, lon: c.lon)
    }

    var reference: CotPoint? { reference(host.viewState) }

    static func fieldOfView(_ v: EngineBridge.ViewState) -> FieldOfView {
        func p(_ c: (lat: Double, lon: Double)) -> CotPoint { CotPoint(lat: c.lat, lon: c.lon) }
        return FieldOfView(upperLeft: p(v.upperLeft), upperRight: p(v.upperRight), lowerRight: p(v.lowerRight),
                           lowerLeft: p(v.lowerLeft), center: p(v.center), continuousScroll: v.continuousScroll)
    }

    private static func contains(_ nodes: [OverlayTree.Node], uid: String) -> Bool {
        nodes.contains { $0.uid == uid && !$0.isList || contains($0.children ?? [], uid: uid) }
    }

    // MARK: - a row

    /// The row's title as HierarchyListAdapter writes it.
    func title(_ node: OverlayTree.Node) -> String {
        let t = node.title.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "[Untitled Item]" }
        return t == connections.uid ? connections.callsign : t
    }

    /// The item's icon: a marker's as the map draws it, a line's and a
    /// route's 5.5 drawables in their colour; a list's from its overlay.
    func icon(_ node: OverlayTree.Node) -> (uri: String, color: UInt32?)? {
        if let entry = node.packageEntry, entry.isFile || entry.item == nil {
            return (node.icon ?? OverlayTree.drawable(entry.isFile ? "ic_file" : "generic"),
                    node.iconColor.flatMap(AndroidColor.parse))
        }
        if let row = node.remote {
            return row.valid ? (OverlayTree.drawable("importmgr_status"), row.downloaded ? 0xFF00_C000 : 0xFFE0_0000) : nil
        }
        guard let item = node.item else {
            return node.icon.map { ($0, node.iconColor.flatMap(AndroidColor.parse)) }
        }
        switch item.type {
        case RangeBearingEvent.type:
            return (OverlayTree.drawable("pairing_line_white"),
                    connections.rangeBearing.lines.first { $0.id == item.id }.map { UInt32(bitPattern: $0.color) })
        case Route.type:
            return (OverlayTree.drawable("ic_route"), connections.routes[item.id].map { UInt32(bitPattern: $0.color) })
        default:
            return icon(item.id).map { ($0.uri, $0.color) }
        }
    }

    /// Under the title: a list's count; a route's first point; else the
    /// item's position, and its range, bearing and altitude from you.
    func description(_ node: OverlayTree.Node) -> (position: String, rangeBearing: String?)? {
        if let row = node.remote { return (row.description, nil) }
        if let package = node.dataPackage {
            // MissionPackageHierarchyListItem.getDescription
            let user = DataPackages.abbreviate(package.userName, limit: 15)
            let count = node.childCount == 1 ? "1 item" : "\(node.childCount) items"
            return ((user.isEmpty ? "" : user + ", ") + count, nil)
        }
        if let entry = node.packageEntry {
            switch entry.kind {
            case .file:
                return entry.fileSize.map { (DataPackages.lengthString($0), nil) }
            case .mapItem:
                // the item's point (a line's or a route's centre), else its CoT's
                let p = entry.item.flatMap { item in
                    connections.routes[item.id]?.center ?? item.center
                } ?? entry.point
                return p.map { (units.position($0), nil) }
            }
        }
        if let count = node.countText { return (count, nil) }
        let p: CotPoint
        if let feature = node.feature {
            p = feature.center
        } else {
            guard let item = node.item else { return nil }
            if let route = connections.routes[item.id] {
                return route.points.first.map { (units.position($0.point), nil) }
            }
            guard let location = overlays.location(of: item) else { return nil }
            p = location
        }
        guard let from = reference else { return (units.position(p), nil) }
        let rb = RangeBearing(from: from, to: p).label(units.rangeBearingStyle, magnetic: units.magnetic)
        return (units.position(p), [rb, units.altitude(p)].compactMap { $0 }.joined(separator: "   "))
    }

    // MARK: - visibility

    func visibility(_ node: OverlayTree.Node) -> OverlayManager.Visibility { overlays.visibility(of: node) }

    func hasVisibility(_ node: OverlayTree.Node) -> Bool { overlays.hasVisibility(node) }

    /// The eye: anything shown hides, a hidden one shows.
    func toggleVisible(_ node: OverlayTree.Node) {
        overlays.setVisible(node, overlays.visibility(of: node) == .hidden)
    }

    // MARK: - clicks

    func click(_ node: OverlayTree.Node) {
        if let entry = node.packageEntry, !(entry.item != nil && !entry.isFile) {
            click(entry: entry, node)
            return
        }
        if node.isList {
            if expanded.contains(node.id) { expanded.remove(node.id) } else { expanded.insert(node.id) }
            if let row = node.file {
                if expanded.contains(node.id) { openFiles.insert(row.uid) } else { openFiles.remove(row.uid) }
                refresh()
            }
            return
        }
        if let feature = node.feature {
            click(feature, node)
            return
        }
        guard let item = node.item else { return }
        if multiSelect {
            goTo(item)
            return
        }
        if connections.routes[item.id] != nil {
            if routeActionsOpen == item.id {
                routeActionsOpen = nil
            } else {
                routeActionsOpen = item.id
                if !overlays.isVisible(node) { overlays.setVisible(node, true) }
                goTo(item)
            }
            return
        }
        if selected == item.id {
            unselect()
            return
        }
        selected = item.id
        goTo(item)
        if !overlays.isVisible(node) { overlays.setVisible(node, true) }
        // what the radial and details widgets open here
        if connections.pointEditor.canEdit(item.id) { pointActions.details(item.id) }
    }

    /// A package's file row (MissionPackageFileHierarchyListItem.onClick:
    /// extract it when it isn't here, else go to it), or a map item row
    /// whose item isn't on the map (goTo: pan to where its CoT puts it).
    private func click(entry: DataPackageEntry, _ node: OverlayTree.Node) {
        if entry.isFile {
            if entry.isMissing { dataPackagesUI?.promptExtract(node) } else { dataPackagesUI?.goToFile(node) }
            return
        }
        if let p = entry.point { host.goTo([p], altitude: nil, marker: false, point: true) }
    }

    /// MissionPackageMapOverlay.navigateTo: the list open, and these packages in it.
    func showDataPackages(_ packageUIDs: [String]) {
        search = ""
        dataPackagesOpened = true
        let list = "/" + OverlayTree.dataPackagesID
        expanded.insert(list)
        for uid in packageUIDs { expanded.insert(list + "/" + uid) }
        refresh()
        scrollTarget = list
    }

    /// HierarchyListItemClickListener on a FeatureHierarchyListItem: go to
    /// it; out of Multi-Select, select it and show it if hidden, and a
    /// second click unselects it.
    private func click(_ feature: FeatureRow, _ node: OverlayTree.Node) {
        if multiSelect {
            goTo(feature)
            return
        }
        if selected == node.uid {
            unselect()
            return
        }
        selected = node.uid
        goTo(feature)
        if overlays.hasVisibility(node), !overlays.isVisible(node) { overlays.setVisible(node, true) }
        // what the feature's radial and details open here (G4.2c2)
        featureInspector.inspect(row: feature)
    }

    /// FeatureHierarchyListItem.goTo (MapTouchController.goTo on its map
    /// item): a point is a Marker, fitted into 1/18th of the view and
    /// focused; a line, a polygon or a collection is a shape, fitted.
    private func goTo(_ feature: FeatureRow) {
        if feature.isPoint {
            let p = feature.center
            host.goTo([p], altitude: p.validAltitude, marker: true, point: true)
        } else {
            host.goTo(feature.bounds.corners, altitude: nil, marker: false, point: false)
        }
    }

    // MARK: - Network Resources

    private func resource(_ node: OverlayTree.Node) -> RemoteResource? {
        overlays.resources?.resource(trail: node.remoteTrail)
    }

    /// The Download (or Stream) button's verb.
    func downloadVerb(_ node: OverlayTree.Node) -> String {
        (resource(node)?.refreshSeconds ?? 0) < 1 ? "Download" : "Stream"
    }

    func downloadMessage(_ node: OverlayTree.Node) -> String {
        let name = resource(node)?.name ?? ""
        return downloadVerb(node) == "Download" ? "Download remote Resource '\(name)' to local device?"
            : "Begin streaming remote Resource '\(name)' to local device?"
    }

    func download(_ node: OverlayTree.Node) {
        if let r = resource(node) { overlays.resources?.download(r, showNotifications: true) }
    }

    func edit(_ node: OverlayTree.Node) {
        if let r = resource(node) { editResource?(r) }
    }

    func deleteMessage(_ node: OverlayTree.Node) -> String {
        "Delete '\(resource(node)?.name ?? "")' local content only, or remove the resource configuration also?"
    }

    func deleteResource(_ node: OverlayTree.Node, contentOnly: Bool) {
        if let r = resource(node) { overlays.resources?.delete(r, contentOnly: contentOnly) }
    }

    /// MANAGE_HIERARCHY to Network Resources: the list opened.
    func openNetworkResources() {
        search = ""
        expanded.insert("/" + OverlayTree.networkResourcesID)
        refresh()
    }

    /// A File Overlays row's pan button: FileOverlayContentHandler.goTo.
    func goTo(file row: FileOverlayRow) { overlays.files?.goTo(path: row.path) }

    private func unselect() {
        if let s = selected, connections.pointEditor.inspected == s { connections.pointEditor.inspect(nil) }
        selected = nil
    }

    /// MapTouchController.goTo: a Marker (a contact, a CoT marker) fits
    /// into 1/18th of the view and is focused; an R&B endpoint, a point
    /// without an icon, fits the view and is focused; a line or a route
    /// fits the view.
    private func goTo(_ item: OverlayItem) {
        let marker = connections.contacts[item.id] != nil || connections.markers[item.id] != nil
        switch item.location {
        case .point(let p):
            host.goTo([p], altitude: p.validAltitude, marker: marker, point: true)
        case .line(let points):
            let route = connections.routes[item.id]?.points.map(\.point) ?? points
            host.goTo(route, altitude: route.compactMap(\.validAltitude).max(), marker: false, point: false)
        case nil:
            break
        }
    }

    // MARK: - a route's actions

    func isRouteActionsOpen(_ node: OverlayTree.Node) -> Bool { routeActionsOpen == node.uid }

    func routeDetails(_ id: String) { connections.routeEditor.inspect(id) }
    func routeSend(_ id: String) { routeActions.sending = RouteActions.Target(id: id) }
    func routeEdit(_ id: String) { connections.routeEditor.edit(id) }
    func routeDelete(_ id: String) { routeActions.deleting = RouteActions.Target(id: id) }

    // MARK: - multi-select

    /// A Multi-Select started from elsewhere (a data package's Overlays or
    /// Delete Contents): the list open, its check boxes showing.
    func startSelect(_ action: SelectAction) {
        checked = []
        beginMultiSelect(action)
        refresh()
    }

    /// A Multi-Select action chosen: its check boxes show.
    func beginMultiSelect(_ action: SelectAction) {
        selectAction = action
        multiSelect = true
    }

    /// Whether a row takes a check box in Multi-Select: every row to
    /// delete; to edit, what FeatureEditListUserSelect.accept takes (File
    /// Overlays, and what has the FeatureEdit action: a source list, a
    /// folder row and a feature of the file overlays' store, which edits
    /// styles; a GeoPackage's store doesn't).
    func isCheckable(_ node: OverlayTree.Node) -> Bool {
        switch selectAction {
        case .delete: return true
        case .editFeatures: return FeatureEditor.accepts(node)
        case .dataPackage: return true
        }
    }

    /// What Edit Features would edit (FeatureEditor.targets).
    var editTargets: [FeatureEditTarget] { FeatureEditor.targets(in: rows, checked: checked) }

    /// Edit Features' Edit: the select handler clears (CLEAR_HIERARCHY),
    /// then the editor opens on what was checked.
    func editChecked() {
        let targets = editTargets
        multiSelect = false
        featureEditor.edit(selection: targets)
    }

    /// A folder row's or a feature row's edit button: shown where the store
    /// edits styles (and a folder's list isn't MVT's).
    func hasEditButton(_ node: OverlayTree.Node) -> Bool { FeatureEditor.hasEditButton(node) }

    /// The edit button: FeatureSetHierarchyListItem's (its feature sets,
    /// up to 500 features) or FeatureHierarchyListItem's (the feature).
    func editStyle(_ node: OverlayTree.Node) {
        if let row = node.file {
            featureEditor.edit(row: row, title: row.title)
        } else if let f = node.feature {
            featureEditor.edit(feature: f.fid, title: f.name)
        }
    }

    /// A row's check: a list is checked when all of it is.
    func checkState(_ node: OverlayTree.Node) -> OverlayManager.Visibility {
        if checked.contains(node.id) { return .visible }
        guard let children = node.children, !children.isEmpty else { return .hidden }
        let states = children.map(checkState)
        if states.allSatisfy({ $0 == .visible }) { return .visible }
        return states.contains { $0 != .hidden } ? .partial : .hidden
    }

    func toggleChecked(_ node: OverlayTree.Node) {
        let on = checkState(node) != .visible
        setChecked(node, on)
        // unchecked under a checked list: the list isn't checked whole any
        // more, its other rows stay checked (HierarchyListAdapter's
        // selectAllExclude)
        if !on { for id in ancestors(of: node.id, in: rows) ?? [] { checked.remove(id) } }
    }

    /// The ids of the lists above the row `id`, from the top; nil when it isn't there.
    private func ancestors(of id: String, in nodes: [OverlayTree.Node]) -> [String]? {
        for n in nodes {
            if n.id == id { return [] }
            if let below = ancestors(of: id, in: n.children ?? []) { return [n.id] + below }
        }
        return nil
    }

    private func setChecked(_ node: OverlayTree.Node, _ on: Bool) {
        if on { checked.insert(node.id) } else { checked.remove(node.id) }
        for child in node.children ?? [] { setChecked(child, on) }
    }

    /// The checked rows' items and files, each once (a package's rows by
    /// their place: one item can be in two packages and on the map).
    var checkedItems: [OverlayTree.Node] {
        var seen = Set<String>()
        var out: [OverlayTree.Node] = []
        func walk(_ nodes: [OverlayTree.Node]) {
            for n in nodes {
                let key = n.packageEntry != nil || n.dataPackage != nil ? n.id : n.uid
                if n.item != nil || n.file != nil || n.feature != nil || n.remote != nil || n.geoPackage != nil
                    || n.dataPackage != nil || n.packageEntry != nil,
                   checked.contains(n.id),
                   seen.insert(key).inserted { out.append(n) }
                // a checked package goes whole: its rows aren't deleted one by one
                if n.dataPackage != nil, checked.contains(n.id) { continue }
                walk(n.children ?? [])
            }
        }
        walk(rows)
        return out
    }

    func deleteChecked() {
        let nodes = checkedItems
        multiSelect = false
        // a package's Delete2 asks once for the whole transaction
        if nodes.contains(where: { $0.dataPackage != nil }), let ui = dataPackagesUI {
            ui.deletingCheckedPackages = nodes
            return
        }
        overlays.delete(nodes)
    }

    /// HierarchyListUserMissionPackage.processUserSelections: the checked
    /// rows' items and files into the package (unsaved), or to a new or
    /// existing one; then the list, at the package.
    func finishPackageSelect() {
        guard case .dataPackage(let tag) = selectAction else { return }
        var top: [OverlayTree.Node] = []
        func walk(_ nodes: [OverlayTree.Node]) {
            for n in nodes {
                if checked.contains(n.id) { top.append(n) } else { walk(n.children ?? []) }
            }
        }
        walk(rows)
        let export = overlays.packageExport(top)
        multiSelect = false
        defer { showDataPackages(tag.map { [$0] } ?? []) }
        guard !export.isEmpty else {
            overlays.dataPackages?.notify("No selected items support Data Package export")
            return
        }
        if let tag {
            overlays.dataPackages?.update(tag, export: export, save: false, display: false)
        } else {
            dataPackagesUI?.export(export, includeAttachments: false)
        }
    }

    // MARK: - an R&B line's Send

    /// `to` nil is everyone.
    func send(_ line: RangeBearingLine, to: [String]?) {
        do {
            try connections.share(line: line.id, to: to, style: units.rangeBearingStyle)
        } catch ServerConnections.ShareError.notRunning {
            sendFailure = "Nothing is connected: start the mesh or a server."
        } catch ServerConnections.ShareError.noPlace {
            sendFailure = "One of its markers has no position here."
        } catch {
            sendFailure = "\(error)"
        }
    }
}

/// Android's Color.parseColor, for the overlays' iconColor: #RRGGBB,
/// #AARRGGBB or one of its names.
enum AndroidColor {
    static let names: [String: UInt32] = [
        "black": 0xFF00_0000, "darkgray": 0xFF44_4444, "gray": 0xFF88_8888, "lightgray": 0xFFCC_CCCC,
        "white": 0xFFFF_FFFF, "red": 0xFFFF_0000, "green": 0xFF00_FF00, "blue": 0xFF00_00FF,
        "yellow": 0xFFFF_FF00, "cyan": 0xFF00_FFFF, "magenta": 0xFFFF_00FF, "aqua": 0xFF00_FFFF,
        "fuchsia": 0xFFFF_00FF, "darkgrey": 0xFF44_4444, "grey": 0xFF88_8888, "lightgrey": 0xFFCC_CCCC,
        "lime": 0xFF00_FF00, "maroon": 0xFF80_0000, "navy": 0xFF00_0080, "olive": 0xFF80_8000,
        "purple": 0xFF80_0080, "silver": 0xFFC0_C0C0, "teal": 0xFF00_8080,
    ]

    static func parse(_ s: String) -> UInt32? {
        if s.hasPrefix("#"), let v = UInt32(s.dropFirst(), radix: 16) {
            switch s.count {
            case 7: return 0xFF00_0000 | v
            case 9: return v
            default: return nil
            }
        }
        return names[s.lowercased()]
    }
}

/// An icon as 5.5 names it: an asset the engine reads, a base64:// image,
/// or an Android drawable: the bitmap when macTAK ships it (the style
/// editor's, G4.2c3), else an SF Symbol stands for the ones macTAK's lists
/// use, and anything else shows nothing (a selector, which 5.5's
/// getUriBitmap can't decode). Tinted by multiplying, as 5.5's
/// PorterDuff.MULTIPLY.
struct OverlayIconView: View {
    let uri: String
    let color: UInt32?
    /// Watched: an asset can be read once the map runs.
    @ObservedObject var host: EngineHost

    /// The drawables 5.5 uses here, and the symbols that stand for them.
    static let drawableSymbols = [
        "shape": "square.on.circle", "ruler": "ruler", "ic_route": "point.topleft.down.to.point.bottomright.curvepath",
        "pairing_line_white": "line.diagonal.arrow", "ic_menu_import_file": "square.and.arrow.down.on.square",
        "importmgr_status": "circle.fill", "gpkg": "cylinder.split.1x2",
        "import_folder_icon": "folder", "generic": "mappin", "polyline": "scribble",
        "ic_menu_missionpackage": "shippingbox", "ic_missionpackage_modified": "shippingbox.fill",
        "ic_file": "doc", "ic_circle": "circle", "multipolyline": "scribble.variable", "bullseye": "scope",
        "nav_chatnext": "bubble.left", "ic_video_alias": "video", "pointtype_aircraft": "airplane",
        "enter_location_label_icon": "character.textbox",
    ]

    var body: some View {
        Group {
            if let image = IconCache.shared.image(uri, host: host) {
                Image(nsImage: image).resizable().interpolation(.high).colorMultiply(tint ?? .white)
            } else if let symbol = Self.symbol(uri) {
                Image(systemName: symbol).foregroundStyle(tint ?? .primary)
            } else {
                Color.clear
            }
        }
        .frame(width: 20, height: 20)
    }

    /// The symbol standing for a drawable macTAK's lists use, or nil.
    static func symbol(_ uri: String) -> String? {
        guard uri.hasPrefix(OverlayTree.drawablePrefix) else { return nil }
        return drawableSymbols[String(uri.dropFirst(OverlayTree.drawablePrefix.count))]
    }

    private var tint: Color? {
        guard let c = color else { return nil }
        return Color(.sRGB, red: Double(c >> 16 & 0xFF) / 255, green: Double(c >> 8 & 0xFF) / 255,
                     blue: Double(c & 0xFF) / 255, opacity: Double(c >> 24 & 0xFF) / 255)
    }
}

/// Icons read once; an icon over the web is asked for on each draw, as
/// 5.5's setIcon does on each bind.
@MainActor
final class IconCache {
    static let shared = IconCache()
    private var images: [String: NSImage?] = [:]

    func image(_ uri: String, host: EngineHost) -> NSImage? {
        if let known = images[uri] { return known }
        var bytes: [UInt8]?
        if uri.hasPrefix("asset://") {
            bytes = host.asset(String(uri.dropFirst("asset://".count)))
            if bytes == nil, host.state != .running { return nil }   // not cached: ask again once the map runs
        } else if uri.hasPrefix(OverlayTree.drawablePrefix) {
            // getUriBitmap's resource case: a bitmap drawable macTAK ships (G4.2c3)
            bytes = host.drawable(String(uri.dropFirst(OverlayTree.drawablePrefix.count)))
            if bytes == nil, host.state != .running { return nil }   // not cached: ask again once the map runs
        } else if uri.hasPrefix("zip:") {
            // getUriBitmap's zip scheme, through the bitmap loader (a KMZ's own icons)
            bytes = host.zipEntry(uri)
            if bytes == nil, host.state != .running { return nil }   // not cached: ask again once the map runs
        } else if uri.hasPrefix("http://") || uri.hasPrefix("https://") {
            // setIcon's http case: kept by status only, so asked again on
            // each draw (a loaded icon reloads through the bitmap loader);
            // nothing shows while it loads, and its row isn't redrawn when
            // it arrives (5.5 has nothing that reacts to ICON_LOADING)
            return host.remoteIcon(uri).flatMap { $0.isEmpty ? nil : NSImage(data: Data($0)) }
        } else if uri.hasPrefix("/") || uri.hasPrefix("file:") {
            // getUriBitmap's last resort: a file
            let path = uri.hasPrefix("file:") ? URL(string: uri)?.path : uri
            bytes = path.flatMap { FileManager.default.contents(atPath: $0) }.map { [UInt8]($0) }
        } else if uri.hasPrefix("base64://") {
            let s = String(uri.dropFirst("base64://".count))
                .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let padded = s + String(repeating: "=", count: (4 - s.count % 4) % 4)
            bytes = Data(base64Encoded: padded).map { [UInt8]($0) }
        }
        let image = bytes.flatMap { NSImage(data: Data($0)) }
        images[uri] = image
        return image
    }
}

struct OverlayManagerSection: View {
    @ObservedObject var model: OverlayManagerModel
    @EnvironmentObject private var connections: ServerConnections

    var body: some View {
        Section {
            bar
            if model.rows.isEmpty {
                Text(model.search.isEmpty ? "Nothing on the map" : "No matches").foregroundStyle(.secondary)
            }
            ForEach(model.rows) { node in
                OverlayNodeView(node: node, model: model, depth: 0)
            }
        } header: {
            HStack {
                Text("Overlay Manager")
                Spacer()
                if model.multiSelect, case .dataPackage = model.selectAction {
                    // ButtonMode.ALWAYS_VISIBLE
                    Text("Select Items").foregroundStyle(.secondary)
                    Button("Done") { model.finishPackageSelect() }
                        .buttonStyle(.borderless)
                    Button("Cancel") { model.multiSelect = false }
                        .buttonStyle(.borderless)
                } else if model.multiSelect {
                    switch model.selectAction {
                    case .delete:
                        Button("Delete") { model.confirmingDelete = true }
                            .buttonStyle(.borderless)
                            .disabled(model.checkedItems.isEmpty)
                    case .editFeatures:
                        // ButtonMode.VISIBLE_WHEN_SELECTED
                        if !model.editTargets.isEmpty {
                            Button("Edit") { model.editChecked() }
                                .buttonStyle(.borderless)
                        }
                    case .dataPackage:
                        EmptyView()
                    }
                    Button("Cancel") { model.multiSelect = false }
                        .buttonStyle(.borderless)
                } else {
                    // multiselectPrompt: "Choose Multi-Select Action" (Export comes with G4.8)
                    Menu {
                        Section("Choose Multi-Select Action") {
                            Button("Edit Features") { model.beginMultiSelect(.editFeatures) }
                            Button("Delete") { model.beginMultiSelect(.delete) }
                        }
                    } label: {
                        Image(systemName: "checklist")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Multi-Select")
                }
            }
        }
        .alert("Are you sure?", isPresented: $model.confirmingDelete) {
            Button("Cancel", role: .cancel) { }
            Button("Yes", role: .destructive) { model.deleteChecked() }
        } message: {
            Text("Deleting objects permanently removes them from your device. Continue?")
        }
        .sheet(item: $model.sendingLine) { line in
            SendItemSheet(title: line.title, contacts: connections.contacts) { choice in
                model.sendingLine = nil
                switch choice {
                case .everyone: model.send(line, to: nil)
                case .contacts(let uids): model.send(line, to: uids)
                case .cancel: break
                }
            }
        }
        .alert("Verify Download", isPresented: Binding(get: { model.verifyingDownload != nil },
                                                       set: { if !$0 { model.verifyingDownload = nil } })) {
            if let node = model.verifyingDownload {
                Button(model.downloadVerb(node)) { model.download(node) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(model.verifyingDownload.map(model.downloadMessage) ?? "")
        }
        .alert("Verify Delete", isPresented: Binding(get: { model.verifyingDelete != nil },
                                                     set: { if !$0 { model.verifyingDelete = nil } })) {
            if let node = model.verifyingDelete {
                Button("Local content only") { model.deleteResource(node, contentOnly: true) }
                Button("Content and configuration", role: .destructive) { model.deleteResource(node, contentOnly: false) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(model.verifyingDelete.map(model.deleteMessage) ?? "")
        }
        .alert("Can't send the line", isPresented: Binding(get: { model.sendFailure != nil },
                                                           set: { if !$0 { model.sendFailure = nil } })) {
            Button("OK") { model.sendFailure = nil }
        } message: {
            Text(model.sendFailure ?? "")
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            TextField("Search", text: $model.search)
                .textFieldStyle(.roundedBorder)
            Menu {
                Picker("Sort", selection: $model.sort) {
                    ForEach(OverlayManagerModel.SortChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Sort")
            Menu {
                Toggle("Show All", isOn: $model.showAll)
                Toggle("Self-Authored", isOn: $model.selfAuthored)
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Filter")
        }
    }
}

struct OverlayNodeView: View {
    let node: OverlayTree.Node
    @ObservedObject var model: OverlayManagerModel
    let depth: Int

    var body: some View {
        OverlayRow(node: node, model: model, depth: depth)
        if node.isList, model.expanded.contains(node.id) {
            ForEach(node.children ?? []) { child in
                OverlayNodeView(node: child, model: model, depth: depth + 1)
            }
        }
        if model.isRouteActionsOpen(node), node.item != nil {
            RouteActionsRow(id: node.uid, model: model, depth: depth + 1)
        }
    }
}

struct OverlayRow: View {
    let node: OverlayTree.Node
    @ObservedObject var model: OverlayManagerModel
    let depth: Int

    var body: some View {
        HStack(spacing: 6) {
            if node.isList {
                Image(systemName: model.expanded.contains(node.id) ? "chevron.down" : "chevron.right")
                    .font(.caption)
                    .frame(width: 10)
            } else {
                Spacer().frame(width: 10)
            }
            leading
            if let icon = model.icon(node) {
                OverlayIconView(uri: icon.uri, color: icon.color, host: model.host)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title(node)).lineLimit(1)
                if let d = model.description(node) {
                    Text(d.position).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    if let rb = d.rangeBearing {
                        Text(rb).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if let row = node.file, row.bounds != nil {
                Button { model.goTo(file: row) } label: { Image(systemName: "scope") }
                    .buttonStyle(.borderless)
                    .help("Go to the file")
            }
            if model.hasEditButton(node), !model.multiSelect {
                Button { model.editStyle(node) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .help("Edit")
            }
            if node.remote != nil, !model.multiSelect {
                ResourceButtons(node: node, model: model)
            }
            if node.uid == OverlayTree.dataPackagesID, node.dataPackage == nil, !model.multiSelect {
                DataPackagesListButtons(model: model)
            }
            if let package = node.dataPackage {
                DataPackageButtons(node: node, package: package, model: model)
            }
            if let entry = node.packageEntry, !model.multiSelect {
                DataPackageEntryButtons(node: node, entry: entry, model: model)
            }
            if node.uid == OverlayTree.networkResourcesID, node.remote == nil, !model.multiSelect {
                Button { model.showImportManager?() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Add a Network Resource")
            }
        }
        .padding(.leading, CGFloat(depth) * 12)
        .contentShape(Rectangle())
        .onTapGesture { model.click(node) }
        .listRowBackground(model.selected == node.uid && !node.isList
                           ? Color(.sRGB, red: 0, green: 0xAF / 255.0, blue: 0x4F / 255.0, opacity: 0x80 / 255.0)
                           : nil)
        .contextMenu {
            if let entry = node.packageEntry {
                // MissionPackageFileHierarchyListItem.onLongClick
                if entry.isFile { Button("Details…") { model.dataPackagesUI?.showDetails(node) } }
            } else if let item = node.item {
                OverlayItemMenu(item: item, model: model)
            }
        }
    }

    @ViewBuilder private var leading: some View {
        if model.multiSelect, model.isCheckable(node) {
            Button { model.toggleChecked(node) } label: {
                Image(systemName: Self.checkSymbol(model.checkState(node)))
            }
            .buttonStyle(.borderless)
        } else if model.multiSelect {
            Spacer().frame(width: 16)
        } else if !model.hasVisibility(node) {
            Spacer().frame(width: 16)
        } else {
            Button { model.toggleVisible(node) } label: {
                Image(systemName: Self.eyeSymbol(model.visibility(node)))
                    .opacity(model.visibility(node) == .partial ? 0.5 : 1)
            }
            .buttonStyle(.borderless)
            .help("Show or hide on the map")
        }
    }

    static func eyeSymbol(_ v: OverlayManager.Visibility) -> String { v == .hidden ? "eye.slash" : "eye" }

    static func checkSymbol(_ v: OverlayManager.Visibility) -> String {
        switch v {
        case .visible: "checkmark.square"
        case .partial: "minus.square"
        case .hidden: "square"
        }
    }
}

/// 5.5's Data Package tool (actionbar missionpackage, MISSIONPACKAGE):
/// opens the Data Packages list.
struct DataPackageToolButton: View {
    @ObservedObject var model: OverlayManagerModel

    var body: some View {
        Button { model.showDataPackages([]) } label: {
            Label("Data Package", systemImage: "shippingbox")
        }
        .help("Data Package")
        .disabled(model.dataPackagesUI == nil)
    }
}

/// MissionPackageMapOverlay's header: Download and the transfer log (G5),
/// Create, and Save while a package is modified.
struct DataPackagesListButtons: View {
    @ObservedObject var model: OverlayManagerModel

    var body: some View {
        HStack(spacing: 6) {
            Button { } label: { Image(systemName: "square.and.arrow.down.on.square") }
                .disabled(true)
                .help("Downloading packages from a server comes with G5")
            Button { } label: { Image(systemName: "list.bullet.rectangle") }
                .disabled(true)
                .help("The transfer log comes with G5")
            Button { model.dataPackagesUI?.addItems(to: nil) } label: { Image(systemName: "plus") }
                .help("Create a Data Package")
            if model.overlays.dataPackages?.hasOutstandingChanges == true {
                Button { model.overlays.dataPackages?.saveAll() } label: { Image(systemName: "square.and.arrow.down") }
                    .help("Save")
            }
        }
        .buttonStyle(.borderless)
    }
}

/// MissionPackageHierarchyListItem's extra view (its size; Save, Send,
/// Delete) and its header (Edit, Add, Save, Delete Contents), in a menu.
struct DataPackageButtons: View {
    let node: OverlayTree.Node
    let package: DataPackageList
    @ObservedObject var model: OverlayManagerModel

    var body: some View {
        HStack(spacing: 6) {
            Text(DataPackages.lengthString(package.totalSize))
                .font(.caption.monospacedDigit().weight(package.totalSize >= DataPackages.highThreshold ? .bold : .regular))
                .foregroundStyle(sizeColor)
            if !model.multiSelect {
                if package.modified {
                    Button { model.overlays.dataPackages?.save(package.uid) } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .help("Save")
                }
                if !package.entries.isEmpty, !package.modified {
                    Button { } label: { Image(systemName: "paperplane") }
                        .disabled(true)
                        .help("Sending a Data Package comes with G5")
                }
                Button { model.dataPackagesUI?.deletingPackage = package.uid } label: { Image(systemName: "trash") }
                    .help("Delete")
                Menu {
                    Button("Edit…") { model.dataPackagesUI?.edit(package.uid) }
                    Button("Add Items…") { model.dataPackagesUI?.addItems(to: package.uid) }
                    if package.modified { Button("Save") { model.overlays.dataPackages?.save(package.uid) } }
                    Divider()
                    Button("Delete Contents…") { model.dataPackagesUI?.deletingContents = package.uid }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Package actions")
            }
        }
        .buttonStyle(.borderless)
    }

    /// getManifestSize's colours: grey, yellow (0xFFFFFF66) from the low
    /// threshold, bold red (0xFFFF6666) from the high one.
    private var sizeColor: Color {
        if package.totalSize >= DataPackages.highThreshold { return Color(red: 1, green: 0.4, blue: 0.4) }
        if package.totalSize >= DataPackages.lowThreshold { return Color(red: 1, green: 1, blue: 0.4) }
        return .secondary
    }
}

/// A package content's extra view: "Not Found" and Extract when it isn't
/// here, Open for a file something opens, Delete.
struct DataPackageEntryButtons: View {
    let node: OverlayTree.Node
    let entry: DataPackageEntry
    @ObservedObject var model: OverlayManagerModel

    var body: some View {
        HStack(spacing: 6) {
            if entry.isMissing {
                Text("Not Found").font(.caption).foregroundStyle(.red)
                Button { model.dataPackagesUI?.promptExtract(node) } label: {
                    Image(systemName: "arrow.up.bin")
                }
                .help("Extract")
            }
            if case .file(let path, _) = entry.kind, DataPackagesUI.canOpen(path) {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: { Image(systemName: "folder") }
                    .help("Open")
            }
            Button { model.dataPackagesUI?.promptRemove(node) } label: { Image(systemName: "trash") }
                .help("Delete")
        }
        .buttonStyle(.borderless)
    }
}

/// RemoteResourceListItem's extra view: Download/Stream, Edit, Share, Delete.
struct ResourceButtons: View {
    let node: OverlayTree.Node
    @ObservedObject var model: OverlayManagerModel

    var body: some View {
        HStack(spacing: 6) {
            Button { model.verifyingDownload = node } label: { Image(systemName: "arrow.down.circle") }
                .help(model.downloadVerb(node))
            Button { model.edit(node) } label: { Image(systemName: "pencil") }
                .help("Edit")
            Button { } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(true)
                .help("Share sends a mission package, which comes with mission package export (G4.5c)")
            Button { model.verifyingDelete = node } label: { Image(systemName: "trash") }
                .help("Delete")
        }
        .buttonStyle(.borderless)
    }
}

/// RouteListItem's actions: Details, Send, Edit, Delete.
struct RouteActionsRow: View {
    let id: String
    @ObservedObject var model: OverlayManagerModel
    let depth: Int

    var body: some View {
        HStack(spacing: 10) {
            Button("Details") { model.routeDetails(id) }
            Button("Send…") { model.routeSend(id) }
            Button("Edit") { model.routeEdit(id) }
            Button("Delete…", role: .destructive) { model.routeDelete(id) }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(.leading, CGFloat(depth) * 12 + 26)
    }
}

/// What the item's radial offers on the map, as its row's menu.
struct OverlayItemMenu: View {
    let item: OverlayItem
    @ObservedObject var model: OverlayManagerModel

    var body: some View {
        let c = model.connections
        if c.pointEditor.canEdit(item.id) {
            Button("Details") { model.pointActions.details(item.id) }
            Button("Send…") { model.pointActions.send(item.id) }
            Button("Range & Bearing from Here") { model.pointActions.rangeBearing(from: item.id) }
            Button("Move") { model.pointActions.move(item.id) }.disabled(!c.pointEditor.canMove(item.id))
            Divider()
            Button("Delete…") { model.pointActions.delete(item.id) }
        } else if c.routes[item.id] != nil {
            Button("Route Details") { model.routeDetails(item.id) }
            Button("Edit Route") { model.routeEdit(item.id) }
            Button("Send…") { model.routeSend(item.id) }
            Divider()
            Button("Delete Route…") { model.routeDelete(item.id) }
        } else if let line = c.rangeBearing.lines.first(where: { $0.id == item.id }) {
            Button("Send…") { model.sendingLine = line }
            Divider()
            Button("Delete") { c.rangeBearing.remove(id: line.id) }
        }
    }
}
