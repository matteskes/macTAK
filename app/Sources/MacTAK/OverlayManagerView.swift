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
    @ObservedObject var model: OverlayModel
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
                    ForEach(OverlayModel.SortChoice.allCases) { Text($0.rawValue).tag($0) }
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
    @ObservedObject var model: OverlayModel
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
    @ObservedObject var model: OverlayModel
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
                OverlayIconView(uri: icon.uri, color: icon.color, host: model.host.engine)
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
                if entry.isFile { Button("Details…") { model.host.dataPackagesUI?.showDetails(node) } }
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
    @ObservedObject var model: OverlayModel

    var body: some View {
        Button { model.showDataPackages([]) } label: {
            Label("Data Package", systemImage: "shippingbox")
        }
        .help("Data Package")
        .disabled(model.host.dataPackagesUI == nil)
    }
}

/// MissionPackageMapOverlay's header: Download and the transfer log (G5),
/// Create, and Save while a package is modified.
struct DataPackagesListButtons: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        HStack(spacing: 6) {
            Button { } label: { Image(systemName: "square.and.arrow.down.on.square") }
                .disabled(true)
                .help("Downloading packages from a server comes with G5")
            Button { } label: { Image(systemName: "list.bullet.rectangle") }
                .disabled(true)
                .help("The transfer log comes with G5")
            Button { model.host.dataPackagesUI?.addItems(to: nil) } label: { Image(systemName: "plus") }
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
    @ObservedObject var model: OverlayModel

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
                Button { model.host.dataPackagesUI?.deletingPackage = package.uid } label: { Image(systemName: "trash") }
                    .help("Delete")
                Menu {
                    Button("Edit…") { model.host.dataPackagesUI?.edit(package.uid) }
                    Button("Add Items…") { model.host.dataPackagesUI?.addItems(to: package.uid) }
                    if package.modified { Button("Save") { model.overlays.dataPackages?.save(package.uid) } }
                    Divider()
                    Button("Delete Contents…") { model.host.dataPackagesUI?.deletingContents = package.uid }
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
    @ObservedObject var model: OverlayModel

    var body: some View {
        HStack(spacing: 6) {
            if entry.isMissing {
                Text("Not Found").font(.caption).foregroundStyle(.red)
                Button { model.host.dataPackagesUI?.promptExtract(node) } label: {
                    Image(systemName: "arrow.up.bin")
                }
                .help("Extract")
            }
            if case .file(let path, _) = entry.kind, DataPackagesUI.canOpen(path) {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: { Image(systemName: "folder") }
                    .help("Open")
            }
            Button { model.host.dataPackagesUI?.promptRemove(node) } label: { Image(systemName: "trash") }
                .help("Delete")
        }
        .buttonStyle(.borderless)
    }
}

/// RemoteResourceListItem's extra view: Download/Stream, Edit, Share, Delete.
struct ResourceButtons: View {
    let node: OverlayTree.Node
    @ObservedObject var model: OverlayModel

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
    @ObservedObject var model: OverlayModel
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
    @ObservedObject var model: OverlayModel

    var body: some View {
        let c = model.connections
        if c.pointEditor.canEdit(item.id) {
            Button("Details") { model.host.pointActions.details(item.id) }
            Button("Send…") { model.host.pointActions.send(item.id) }
            Button("Range & Bearing from Here") { model.host.pointActions.rangeBearing(from: item.id) }
            Button("Move") { model.host.pointActions.move(item.id) }.disabled(!c.pointEditor.canMove(item.id))
            Divider()
            Button("Delete…") { model.host.pointActions.delete(item.id) }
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
