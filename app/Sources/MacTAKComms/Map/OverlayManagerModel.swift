// OverlayManagerModel.swift — the Overlay Manager's state and actions
// (G3.11b): the tree it shows, its bar's search, sorts and filters, a
// row's title, icon and description, clicks, and Multi-Select. What 5.5
// does here is told in MacTAK/OverlayManagerView.swift's header.

import Combine
import Foundation
import MacTAKCot

/// What the Overlay Manager needs from the app: the map's view, going to
/// a place, and the editors and Data Packages dialogs it opens.
@MainActor
public protocol OverlayManagerHost: AnyObject {
    /// The map's view on the ground; nil before the engine draws.
    var fieldOfView: FieldOfView? { get }
    /// The map's centre; nil before the engine draws.
    var viewCenter: CotPoint? { get }
    func goTo(_ points: [CotPoint], altitude: Double?, marker: Bool, point: Bool)
    /// A marker's details (what the radial's Details opens).
    func showPointDetails(_ id: String)
    func sendRoute(_ id: String)
    func deleteRoute(_ id: String)
    /// Whether the Data Packages dialogs are there (they are when the
    /// app has a Data Packages list).
    var hasDataPackagesUI: Bool { get }
    func promptExtract(_ node: OverlayTree.Node)
    func goToPackageFile(_ node: OverlayTree.Node)
    /// Asks once to delete checked rows that include a package.
    func deleteCheckedPackages(_ nodes: [OverlayTree.Node])
    func exportPackage(_ export: DataPackageExport)
}

@MainActor
public final class OverlayManagerModel<Host: OverlayManagerHost>: ObservableObject {
    public enum SortChoice: String, CaseIterable, Identifiable {
        case alphabetical = "Alphabetical", distance = "Distance"
        public var id: String { rawValue }
    }

    /// FOVFilter.PREF: true keeps only what is on screen ("Show All" off).
    static var fovFilterKey: String { "fov_filter" }

    @Published public var search = "" { didSet { refresh() } }
    @Published public var sort = SortChoice.alphabetical { didSet { refresh() } }
    @Published public var showAll: Bool {
        didSet {
            settings.set(!showAll, forKey: Self.fovFilterKey)
            refresh()
        }
    }
    @Published public var selfAuthored = false { didSet { refresh() } }
    @Published public var multiSelect = false { didSet { if !multiSelect { checked = [] } } }
    /// The Multi-Select action chosen (multiselectPrompt's tiles).
    @Published public private(set) var selectAction = SelectAction.delete
    public enum SelectAction: Equatable {
        /// HierarchyListUserDelete.
        case delete
        /// FeatureEditListUserSelect (G4.2c3).
        case editFeatures
        /// HierarchyListUserMissionPackage (G4.5c2): for this package, or a
        /// new or existing one.
        case dataPackage(String?)
    }
    /// The rows checked in Multi-Select, by node id.
    @Published public var checked: Set<String> = []
    /// The lists open, by node id.
    @Published public var expanded: Set<String> = []
    /// The File Overlays rows open, by row uid: the store reads their
    /// children (G4.2c).
    private var openFiles: Set<String> = []
    /// The item selected (highlighted), by uid.
    @Published public private(set) var selected: String?
    /// The route whose actions show.
    @Published public private(set) var routeActionsOpen: String?
    @Published public var confirmingDelete = false
    @Published public var sendingLine: RangeBearingLine?
    @Published public var sendFailure: String?
    /// The resource rows waiting on "Verify Download" and "Verify Delete".
    @Published public var verifyingDownload: OverlayTree.Node?
    @Published public var verifyingDelete: OverlayTree.Node?
    /// Whether the Data Package tool has opened the list: it then shows
    /// when empty, so its + can create the first package.
    @Published public private(set) var dataPackagesOpened = false
    /// A row to scroll the sidebar to (the Data Package tool's list).
    @Published public var scrollTarget: String?
    /// Opens the Import Manager (the list's add button) and the edit dialog.
    public var showImportManager: (() -> Void)?
    public var editResource: ((RemoteResource) -> Void)?
    /// The tree as last built: the lists, or a search's results.
    @Published public private(set) var rows: [OverlayTree.Node] = []

    public let connections: ServerConnections
    public let overlays: OverlayManager
    public let host: Host
    public let units: UnitPreferences
    private let settings: UserDefaults
    /// A feature row's click opens its details (G4.2c2).
    private let featureInspector: FeatureInspector
    /// A row's edit button and Edit Features open the style editor (G4.2c3).
    private let featureEditor: FeatureEditor
    private let icon: (String) -> MarkerIcon?
    private var watches: [AnyCancellable] = []
    private var timer: Timer?
    private var refreshPending = false

    public init(connections: ServerConnections, host: Host, units: UnitPreferences, settings: UserDefaults,
                featureInspector: FeatureInspector,
                featureEditor: FeatureEditor, icon: @escaping (String) -> MarkerIcon?) {
        self.connections = connections
        self.featureInspector = featureInspector
        self.featureEditor = featureEditor
        overlays = connections.overlays
        self.host = host
        self.units = units
        self.settings = settings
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

    public func refresh() {
        var filters = OverlayTree.Filters()
        if !showAll, let fov = host.fieldOfView { filters.fieldOfView = fov }
        if selfAuthored { filters.author = connections.uid }
        let sort = treeSort()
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

    private func treeSort() -> OverlayTree.Sort {
        switch sort {
        case .alphabetical: return .alphabetical
        case .distance: return reference.map { .distance(from: $0) } ?? .alphabetical
        }
    }

    /// HierarchyListAdapter.getCurrentLocation: you, else the map's centre.
    public var reference: CotPoint? { connections.me.location?.point ?? host.viewCenter }

    private static func contains(_ nodes: [OverlayTree.Node], uid: String) -> Bool {
        nodes.contains { $0.uid == uid && !$0.isList || contains($0.children ?? [], uid: uid) }
    }

    // MARK: - a row

    /// The row's title as HierarchyListAdapter writes it.
    public func title(_ node: OverlayTree.Node) -> String {
        let t = node.title.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "[Untitled Item]" }
        return t == connections.uid ? connections.callsign : t
    }

    /// The item's icon: a marker's as the map draws it, a line's and a
    /// route's 5.5 drawables in their colour; a list's from its overlay.
    public func icon(_ node: OverlayTree.Node) -> (uri: String, color: UInt32?)? {
        if let entry = node.packageEntry, entry.isFile || entry.item == nil {
            return (node.icon ?? OverlayTree.drawable(entry.isFile ? "ic_file" : "generic"),
                    node.iconColor.flatMap(AndroidColor.parseColor))
        }
        if let row = node.remote {
            return row.valid ? (OverlayTree.drawable("importmgr_status"), row.downloaded ? 0xFF00_C000 : 0xFFE0_0000) : nil
        }
        guard let item = node.item else {
            return node.icon.map { ($0, node.iconColor.flatMap(AndroidColor.parseColor)) }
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
    public func description(_ node: OverlayTree.Node) -> (position: String, rangeBearing: String?)? {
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

    public func visibility(_ node: OverlayTree.Node) -> OverlayManager.Visibility { overlays.visibility(of: node) }

    public func hasVisibility(_ node: OverlayTree.Node) -> Bool { overlays.hasVisibility(node) }

    /// The eye: anything shown hides, a hidden one shows.
    public func toggleVisible(_ node: OverlayTree.Node) {
        overlays.setVisible(node, overlays.visibility(of: node) == .hidden)
    }

    // MARK: - clicks

    public func click(_ node: OverlayTree.Node) {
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
        if connections.pointEditor.canEdit(item.id) { host.showPointDetails(item.id) }
    }

    /// A package's file row (MissionPackageFileHierarchyListItem.onClick:
    /// extract it when it isn't here, else go to it), or a map item row
    /// whose item isn't on the map (goTo: pan to where its CoT puts it).
    private func click(entry: DataPackageEntry, _ node: OverlayTree.Node) {
        if entry.isFile {
            if entry.isMissing { host.promptExtract(node) } else { host.goToPackageFile(node) }
            return
        }
        if let p = entry.point { host.goTo([p], altitude: nil, marker: false, point: true) }
    }

    /// MissionPackageMapOverlay.navigateTo: the list open, and these packages in it.
    public func showDataPackages(_ packageUIDs: [String]) {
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
    public func downloadVerb(_ node: OverlayTree.Node) -> String {
        (resource(node)?.refreshSeconds ?? 0) < 1 ? "Download" : "Stream"
    }

    public func downloadMessage(_ node: OverlayTree.Node) -> String {
        let name = resource(node)?.name ?? ""
        return downloadVerb(node) == "Download" ? "Download remote Resource '\(name)' to local device?"
            : "Begin streaming remote Resource '\(name)' to local device?"
    }

    public func download(_ node: OverlayTree.Node) {
        if let r = resource(node) { overlays.resources?.download(r, showNotifications: true) }
    }

    public func edit(_ node: OverlayTree.Node) {
        if let r = resource(node) { editResource?(r) }
    }

    public func deleteMessage(_ node: OverlayTree.Node) -> String {
        "Delete '\(resource(node)?.name ?? "")' local content only, or remove the resource configuration also?"
    }

    public func deleteResource(_ node: OverlayTree.Node, contentOnly: Bool) {
        if let r = resource(node) { overlays.resources?.delete(r, contentOnly: contentOnly) }
    }

    /// MANAGE_HIERARCHY to Network Resources: the list opened.
    public func openNetworkResources() {
        search = ""
        expanded.insert("/" + OverlayTree.networkResourcesID)
        refresh()
    }

    /// A File Overlays row's pan button: FileOverlayContentHandler.goTo.
    public func goTo(file row: FileOverlayRow) { overlays.files?.goTo(path: row.path) }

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

    public func isRouteActionsOpen(_ node: OverlayTree.Node) -> Bool { routeActionsOpen == node.uid }

    public func routeDetails(_ id: String) { connections.routeEditor.inspect(id) }
    public func routeSend(_ id: String) { host.sendRoute(id) }
    public func routeEdit(_ id: String) { connections.routeEditor.edit(id) }
    public func routeDelete(_ id: String) { host.deleteRoute(id) }

    // MARK: - multi-select

    /// A Multi-Select started from elsewhere (a data package's Overlays or
    /// Delete Contents): the list open, its check boxes showing.
    public func startSelect(_ action: SelectAction) {
        checked = []
        beginMultiSelect(action)
        refresh()
    }

    /// A Multi-Select action chosen: its check boxes show.
    public func beginMultiSelect(_ action: SelectAction) {
        selectAction = action
        multiSelect = true
    }

    /// Whether a row takes a check box in Multi-Select: every row to
    /// delete; to edit, what FeatureEditListUserSelect.accept takes (File
    /// Overlays, and what has the FeatureEdit action: a source list, a
    /// folder row and a feature of the file overlays' store, which edits
    /// styles; a GeoPackage's store doesn't).
    public func isCheckable(_ node: OverlayTree.Node) -> Bool {
        switch selectAction {
        case .delete: return true
        case .editFeatures: return FeatureEditor.accepts(node)
        case .dataPackage: return true
        }
    }

    /// What Edit Features would edit (FeatureEditor.targets).
    public var editTargets: [FeatureEditTarget] { FeatureEditor.targets(in: rows, checked: checked) }

    /// Edit Features' Edit: the select handler clears (CLEAR_HIERARCHY),
    /// then the editor opens on what was checked.
    public func editChecked() {
        let targets = editTargets
        multiSelect = false
        featureEditor.edit(selection: targets)
    }

    /// A folder row's or a feature row's edit button: shown where the store
    /// edits styles (and a folder's list isn't MVT's).
    public func hasEditButton(_ node: OverlayTree.Node) -> Bool { FeatureEditor.hasEditButton(node) }

    /// The edit button: FeatureSetHierarchyListItem's (its feature sets,
    /// up to 500 features) or FeatureHierarchyListItem's (the feature).
    public func editStyle(_ node: OverlayTree.Node) {
        if let row = node.file {
            featureEditor.edit(row: row, title: row.title)
        } else if let f = node.feature {
            featureEditor.edit(feature: f.fid, title: f.name)
        }
    }

    /// A row's check: a list is checked when all of it is.
    public func checkState(_ node: OverlayTree.Node) -> OverlayManager.Visibility {
        if checked.contains(node.id) { return .visible }
        guard let children = node.children, !children.isEmpty else { return .hidden }
        let states = children.map(checkState)
        if states.allSatisfy({ $0 == .visible }) { return .visible }
        return states.contains { $0 != .hidden } ? .partial : .hidden
    }

    public func toggleChecked(_ node: OverlayTree.Node) {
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
    public var checkedItems: [OverlayTree.Node] {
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

    public func deleteChecked() {
        let nodes = checkedItems
        multiSelect = false
        // a package's Delete2 asks once for the whole transaction
        if nodes.contains(where: { $0.dataPackage != nil }), host.hasDataPackagesUI {
            host.deleteCheckedPackages(nodes)
            return
        }
        overlays.delete(nodes)
    }

    /// HierarchyListUserMissionPackage.processUserSelections: the checked
    /// rows' items and files into the package (unsaved), or to a new or
    /// existing one; then the list, at the package.
    public func finishPackageSelect() {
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
            host.exportPackage(export)
        }
    }

    // MARK: - an R&B line's Send

    /// `to` nil is everyone.
    public func send(_ line: RangeBearingLine, to: [String]?) {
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
