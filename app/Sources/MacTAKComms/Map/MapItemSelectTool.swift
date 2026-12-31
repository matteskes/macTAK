// MapItemSelectTool.swift — ATAK 5.5's map select (G4.5c3),
// `com.atakmap.android.missionpackage.MapItemSelectTool`, for a data
// package:
//
// - multi-select is the default. The title is "Add to " and the package
//   name, or "Data Package". The prompt is "Tap to select/deselect map
//   items.";
// - a click on an item toggles it. A click on the ground does nothing.
//   Clear empties the selection. Done ends the tool and keeps the uids.
//   Close ends it and keeps none. Back removes the last item, and ends
//   the tool when the selection is empty;
// - a refused item is left out. The package start disallows keys
//   `atakRoleType`, `emergency` and `nevercot`, and types `b-m-p-s-p-i`
//   and `self`. A `spatialdb` feature with no file is refused the same
//   way ("Cannot select this item.");
// - a route waypoint (`b-m-p-w`) selects its route, as the receiver's
//   `findMapItem` does. A route line and an R&B line select that line.
//
// Shapes and their centre points come with G4.5d and G4.17.

import Foundation
import MacTAKCot

/// One item the map select can offer.
public struct MapSelectCandidate: Equatable, Sendable {
    public var uid: String
    public var type: String
    public var title: String
    /// Meta keys 5.5 tests with `hasMetaValue`: `atakRoleType`,
    /// `emergency`, `nevercot`.
    public var keys: Set<String>
    public var point: CotPoint?

    public init(uid: String, type: String, title: String, keys: Set<String> = [], point: CotPoint? = nil) {
        self.uid = uid
        self.type = type
        self.title = title
        self.keys = keys
        self.point = point
    }
}

/// What a click on the map did.
public enum MapSelectClick: Equatable, Sendable {
    case selected, deselected, refused, ignored
}

/// How the tool ended.
public struct MapSelectFinish: Equatable, Sendable {
    /// The package to add to; nil for a new or existing one.
    public var packageUID: String?
    /// The selected uids, in the order they were chosen. Empty when the
    /// tool closed without Done.
    public var uids: [String]
    public var done: Bool

    public init(packageUID: String?, uids: [String], done: Bool) {
        self.packageUID = packageUID
        self.uids = uids
        self.done = done
    }
}

@MainActor
public final class MapItemSelectTool: ObservableObject {
    /// 5.5's TOOL_NAME.
    public static let toolName = "MapItemSelectTool"
    /// `MissionPackageMapOverlay.startMapSelectTool` disallow lists.
    public static let packageDisallowKeys: Set<String> = ["atakRoleType", "emergency", "nevercot"]
    public static let packageDisallowTypes: Set<String> = ["b-m-p-s-p-i", "self"]
    /// R.string.map_item_multiselect_prompt.
    public static let promptText = "Tap to select/deselect map items."
    /// R.string.cannot_select_item.
    public static let refusedText = "Cannot select this item."
    /// R.string.mission_package_no_map_item_selected.
    public static let noneSelectedText = "No map item selected"

    /// The uid `resolve` is asked for, after a waypoint or a line click
    /// has been mapped to the item a package takes.
    public var resolve: (String) -> MapSelectCandidate? = { _ in nil }
    /// A route's waypoint uid, to the route (MissionPackageReceiver.findMapItem).
    public var routeForWaypoint: (String) -> String? = { _ in nil }
    /// Called when the tool ends, with Done or without it.
    public var finished: ((MapSelectFinish) -> Void)?
    /// Toast.makeText for a refused item.
    public var toast: ((String) -> Void)?

    @Published public private(set) var running = false
    @Published public private(set) var title = "Select Items"
    /// The selection, in the order the items were chosen.
    @Published public private(set) var chosen: [MapSelectCandidate] = []

    /// The package this run adds to; nil for a new or existing one.
    public private(set) var packageUID: String?
    private var disallowKeys = MapItemSelectTool.packageDisallowKeys
    private var disallowTypes = MapItemSelectTool.packageDisallowTypes
    private var doneSelected = false

    public init() {}

    /// The prompt while the tool runs.
    public var prompt: String? { running ? Self.promptText : nil }

    /// Highlight markers, one per selected item that has a point.
    public var highlights: [(uid: String, point: CotPoint)] {
        chosen.compactMap { item in item.point.map { (Self.highlightUID(item.uid), $0) } }
    }

    /// The engine marker uid for a selected item's highlight.
    public static func highlightUID(_ itemUID: String) -> String { highlightPrefix + itemUID }

    /// The item a highlight marker stands for; nil when `uid` is not one.
    public static func itemUID(highlight uid: String) -> String? {
        guard uid.hasPrefix(highlightPrefix) else { return nil }
        return String(uid.dropFirst(highlightPrefix.count))
    }

    private static let highlightPrefix = "mactak-map-select-"

    /// `onToolBegin` for a data package. `title` is "Add to " and the name.
    public func begin(packageUID: String?, title: String) {
        if running { end(done: false) }
        self.packageUID = packageUID
        self.title = title
        disallowKeys = Self.packageDisallowKeys
        disallowTypes = Self.packageDisallowTypes
        chosen = []
        doneSelected = false
        running = true
    }

    /// A click on the item, route or line with this uid.
    @discardableResult
    public func click(uid: String) -> MapSelectClick {
        guard running else { return .ignored }
        let resolved = routeForWaypoint(uid) ?? uid
        guard let item = resolve(resolved) else { return .ignored }
        if refused(item) {
            toast?(Self.refusedText)
            return .refused
        }
        if let index = chosen.firstIndex(where: { $0.uid == item.uid }) {
            chosen.remove(at: index)
            return .deselected
        }
        chosen.append(item)
        return .selected
    }

    /// A click on the ground: 5.5 registers MAP_CLICK and handles only
    /// ITEM_CLICK, so the ground does nothing.
    public func clickGround() {}

    /// A feature click. 5.5 refuses a `spatialdb` item with no `file`.
    /// A feature with a file is not a package map item here.
    @discardableResult
    public func clickFeature(hasFile: Bool) -> MapSelectClick {
        guard running else { return .ignored }
        _ = hasFile
        toast?(Self.refusedText)
        return .refused
    }

    /// Clear: the selection goes, the tool stays.
    public func clear() {
        guard running else { return }
        chosen = []
    }

    /// The row's delete.
    public func remove(_ uid: String) {
        guard running else { return }
        chosen.removeAll { $0.uid == uid }
    }

    /// Back: the last item goes. False when the selection was already empty,
    /// and the caller ends the tool.
    @discardableResult
    public func removeLast() -> Bool {
        guard running, !chosen.isEmpty else { return false }
        chosen.removeLast()
        return true
    }

    /// Done: the tool ends and the selection is kept.
    public func done() {
        guard running else { return }
        end(done: true)
    }

    /// Close, or another tool starting: the tool ends and the selection
    /// is dropped, as 5.5 sends no itemUIDs unless Done was chosen.
    public func close() {
        guard running else { return }
        end(done: false)
    }

    private func refused(_ item: MapSelectCandidate) -> Bool {
        if disallowTypes.contains(item.type) { return true }
        return !item.keys.isDisjoint(with: disallowKeys)
    }

    private func end(done: Bool) {
        doneSelected = done
        let finish = MapSelectFinish(packageUID: packageUID,
                                     uids: doneSelected ? chosen.map(\.uid) : [],
                                     done: doneSelected)
        running = false
        chosen = []
        packageUID = nil
        doneSelected = false
        finished?(finish)
    }
}

/// What a uid on the map is, for the map select (G4.5c3).
public enum MapSelectLookup {
    /// The item a package takes for `uid`: a route, an R&B line, a marker,
    /// a contact, or this client. A route waypoint is the route.
    @MainActor
    public static func candidate(uid: String, items: MapItems, selfUID: String, selfPoint: CotPoint?,
                                 selfTitle: String) -> MapSelectCandidate? {
        if let route = route(containingWaypoint: uid, in: items.routes) ?? items.routes[uid] {
            return MapSelectCandidate(uid: route.id, type: Route.type, title: route.title, point: route.center)
        }
        if let line = items.rangeBearing[uid] {
            return MapSelectCandidate(uid: line.id, type: RangeBearingEvent.type, title: line.title,
                                      point: linePoint(line, items: items, selfUID: selfUID, selfPoint: selfPoint))
        }
        if uid == selfUID {
            return MapSelectCandidate(uid: uid, type: "self", title: selfTitle, point: selfPoint)
        }
        if let marker = items.markers[uid] {
            return MapSelectCandidate(uid: marker.uid, type: marker.type, title: marker.label ?? marker.uid,
                                      keys: keys(of: marker), point: marker.point)
        }
        if let contact = items.contacts[uid] {
            var keys: Set<String> = []
            if let role = contact.group?.role, !role.isEmpty { keys.insert("atakRoleType") }
            return MapSelectCandidate(uid: contact.uid, type: contact.type, title: contact.callsign,
                                      keys: keys, point: contact.point)
        }
        return nil
    }

    /// The route whose waypoint has this uid (findMapItem, type `b-m-p-w`).
    @MainActor
    public static func route(containingWaypoint uid: String, in routes: Routes) -> Route? {
        routes.routes.first { route in route.points.contains { $0.uid == uid && $0.isWaypoint } }
    }

    /// 5.5's disallow keys on a marker: a role, an emergency, never CoT.
    public static func keys(of marker: CotMarker) -> Set<String> {
        var keys: Set<String> = []
        if let role = marker.traits.group?.role, !role.isEmpty { keys.insert("atakRoleType") }
        if marker.event.detail?.child("emergency") != nil { keys.insert("emergency") }
        if marker.event.detail?.child("nevercot") != nil { keys.insert("nevercot") }
        return keys
    }

    @MainActor
    private static func linePoint(_ line: RangeBearingLine, items: MapItems, selfUID: String,
                                  selfPoint: CotPoint?) -> CotPoint? {
        let start = place(line.start, items: items, selfUID: selfUID, selfPoint: selfPoint)
        let end = place(line.end, items: items, selfUID: selfUID, selfPoint: selfPoint)
        if let start, let end { return CotPoint.average([start, end]) }
        return start ?? end
    }

    @MainActor
    private static func place(_ end: RangeBearingEnd, items: MapItems, selfUID: String,
                              selfPoint: CotPoint?) -> CotPoint? {
        switch end {
        case .point(let point): return point
        case .item(let uid):
            return items.markers[uid]?.point ?? items.contacts[uid]?.point
                ?? (uid == selfUID ? selfPoint : nil)
        }
    }
}
