// MapMarkerSync.swift — the map's markers follow the contacts, the CoT
// markers heard (G3.7c) and the self position (G3.7b).
//
// Once a second it works out every marker the map should show, as ATAK 5.5
// draws them (MarkerIcons), and sends the engine only what changed:
//   - each contact at its point, its icon, its callsign as the label; grey
//     once stale, gone once the contact store drops it
//   - each CoT marker likewise, labelled with its callsign (or uid), in
//     5.5's icon for its type and details
//   - the self marker: 5.5's self icon (SelfIcon on the engine side), turned
//     by the track's course, no label
//   - each route (G3.10b, RouteGraphics): its line, through the markers it
//     runs through where they are now, and its waypoints as markers; the
//     route the tool edits (G3.10c) its control points too, as vertices.
//     `routeLines` keeps where each line is, for a click on one.
// The tick also catches contacts and markers going stale, which publishes
// nothing.
// An item hidden in the Overlay Manager (G3.11b, MapVisibility) is sent
// nothing, so the engine takes it off the map, and can't be clicked; it
// still counts where it is (a line tied to it, a route through it).
// While the map isn't running nothing is sent; when it starts, everything is
// (the engine's marker layer starts empty).

import Foundation
import MacTAKComms
import MacTAKCore
import MacTAKCot

@MainActor
final class MapMarkerSync {
    /// One marker as the engine was last told it.
    struct Marker: Equatable {
        var lat, lon: Double
        var hae: Double?
        var icon: MarkerIcon
        var rotation: Double?
        var label: String?
    }

    static let tick: TimeInterval = 1

    private let host: EngineHost
    private let contacts: ContactStore
    private let cotMarkers: CotMarkerStore
    private let me: SelfReporter
    private let rangeBearing: RangeBearingLines
    private let routes: Routes
    private let routeEditor: RouteEditor
    private let units: UnitPreferences
    private let visibility: MapVisibility
    /// Map Select's highlights (G4.5c3); nil until the app sets it.
    var mapSelect: MapItemSelectTool?
    private var timer: Timer?
    /// What the engine has, by uid; nil until the map takes markers.
    private var sent: [String: Marker]?
    private var sentLines: [String: Line] = [:]
    /// Each marker's icon as last worked out, hidden ones too (the
    /// Overlay Manager's rows show it, G3.11b).
    private(set) var icons: [String: MarkerIcon] = [:]
    /// Each route's line where it was last drawn, by route id.
    private(set) var routeLines: [(route: String, points: [CotPoint])] = []
    /// Each R&B line where it was last drawn, by line id (G4.5c3).
    private(set) var rangeBearingLines: [(id: String, points: [CotPoint])] = []

    /// One line as the engine was last told it.
    struct Line: Equatable {
        var points: [CotPoint]
        var label: String?
        var color: UInt32
        var width: Float
        var style: EngineBridge.LineStyle = .solid
        var arrow = false
    }

    /// The R&B tool's start point: 5.5's shape_marker, red, not clickable.
    static let rabStartUID = "mactak-rab-start"
    /// 5.5's R&B start point: rab_color_pref "red" (each line draws in its
    /// own colour and weight: 5.5's red and 3, or what a received one says).
    static let rabColor: UInt32 = 0xFFFF_0000
    private var symbols: CotSymbols?
    private var symbolIcons: [String: String?] = [:]
    private var selfIcon: String?

    init(host: EngineHost, items: MapItems, me: SelfReporter, routeEditor: RouteEditor, units: UnitPreferences) {
        self.host = host
        contacts = items.contacts
        cotMarkers = items.markers
        self.me = me
        rangeBearing = items.rangeBearing
        routes = items.routes
        self.routeEditor = routeEditor
        self.units = units
        visibility = items.visibility
        host.unclickable = [Self.rabStartUID]
    }

    /// Send what changed now, not at the next tick (after a click).
    func refresh() { sync() }

    func start() {
        let t = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func sync(now: Date = Date()) {
        guard let engine = host.markerEngine else {
            sent = nil   // a map that starts again starts empty
            sentLines = [:]
            routeLines = []
            rangeBearingLines = []
            return
        }
        var have = sent ?? [:]
        var want = markers(engine, now: now)
        let places = want.mapValues { CotPoint(lat: $0.lat, lon: $0.lon, hae: $0.hae ?? CotPoint.unknown) }
        let drawn = routes.routes.map { r in
            (id: r.id, graphics: RouteGraphics(r, editing: r.id == routeEditor.editing) { places[$0] })
        }
        for w in drawn.flatMap({ $0.graphics.waypoints + $0.graphics.vertices }) where want[w.uid] == nil {
            // a marker with its uid draws as itself
            want[w.uid] = Marker(lat: w.point.lat, lon: w.point.lon, hae: w.point.validAltitude, icon: w.icon,
                                 rotation: nil, label: w.label)
        }
        // 5.5's outline highlight, not clickable, under the items it marks
        var highlightUIDs: Set<String> = []
        for highlight in mapSelect?.highlights ?? [] {
            highlightUIDs.insert(highlight.uid)
            want[highlight.uid] = Marker(lat: highlight.point.lat, lon: highlight.point.lon,
                                         hae: highlight.point.validAltitude,
                                         icon: MarkerIcon(uri: "asset://icons/outline.png", width: 50, height: 50),
                                         rotation: nil, label: nil)
        }
        host.unclickable = highlightUIDs.union([Self.rabStartUID])
        icons = want.mapValues(\.icon)
        let shown = drawn.filter { visibility.isVisible($0.id) }
        routeLines = shown.compactMap { d in d.graphics.line.map { (d.id, $0.points) } }
        want = want.filter { visibility.isVisible($0.key) }
        for (uid, m) in want where have[uid] != m {
            engine.putMarker(uid: uid, lat: m.lat, lon: m.lon, hae: m.hae, iconURI: m.icon.uri, color: m.icon.color,
                             width: m.icon.width, height: m.icon.height, rotation: m.rotation, label: m.label)
            have[uid] = m
        }
        for uid in have.keys where want[uid] == nil {
            engine.removeMarker(uid: uid)
            have[uid] = nil
        }
        sent = have
        syncLines(engine, places: places, routes: shown.compactMap(\.graphics.line), now: now)
    }

    private func syncLines(_ engine: EngineBridge, places: [String: CotPoint], routes: [RouteGraphics.Line],
                           now: Date) {
        let style = units.rangeBearingStyle
        var want: [String: Line] = [:]
        var labels: [String: String] = [:]
        var drawnLines: [(id: String, points: [CotPoint])] = []
        for (line, start, end) in rangeBearing.ends(markers: places) {
            let label = RangeBearing(from: start, to: end).label(style, magnetic: units.magnetic, at: now)
            labels[line.id] = label
            guard visibility.isVisible(line.id) else { continue }
            drawnLines.append((line.id, [start, end]))
            want["mactak-rab-" + line.id] = Line(points: [start, end], label: label, color: UInt32(bitPattern: line.color),
                                                 width: Float(line.weight), arrow: true)
        }
        rangeBearingLines = drawnLines
        for r in routes {
            want[r.uid] = Line(points: r.points, label: r.label, color: r.color, width: r.width,
                               style: EngineBridge.LineStyle(rawValue: Int32(r.style.rawValue)) ?? .solid)
        }
        for (uid, l) in want where sentLines[uid] != l {
            engine.putLine(uid: uid, points: l.points.map { ($0.lat, $0.lon) }, color: l.color, width: l.width,
                           style: l.style, arrow: l.arrow, label: l.label)
        }
        for uid in sentLines.keys where want[uid] == nil { engine.removeMarker(uid: uid) }
        sentLines = want
        rangeBearing.setLabels(labels)
    }

    private func markers(_ engine: EngineBridge, now: Date) -> [String: Marker] {
        var want: [String: Marker] = [:]
        for m in cotMarkers.markers {
            let icon = MarkerIcons.icon(m.traits, stale: m.isStale(at: now)) { symbolIcon($0, engine) }
            want[m.uid] = Marker(lat: m.point.lat, lon: m.point.lon, hae: m.point.validAltitude, icon: icon,
                                 rotation: nil, label: m.label)
        }
        for c in contacts.contacts {
            let icon = MarkerIcons.contact(c, stale: c.isStale(at: now)) { symbolIcon($0, engine) }
            want[c.uid] = Marker(lat: c.point.lat, lon: c.point.lon, hae: c.point.validAltitude, icon: icon,
                                 rotation: nil, label: c.callsign)
        }
        if let p = rangeBearing.startPoint {
            want[Self.rabStartUID] = Marker(lat: p.lat, lon: p.lon, hae: p.validAltitude,
                                            icon: MarkerIcon(uri: "asset://icons/reference_point.png",
                                                             color: Self.rabColor),
                                            rotation: nil, label: nil)
        }
        if let location = me.location {
            let uri = selfIcon ?? engine.selfIconURI(fill: SelfMarker.fill, stroke: SelfMarker.stroke)
            selfIcon = uri
            let course = me.track.course
            want[me.details.uid] = Marker(
                lat: location.point.lat, lon: location.point.lon, hae: location.point.validAltitude,
                icon: MarkerIcon(uri: uri, width: SelfMarker.width, height: SelfMarker.height),
                rotation: course.isFinite ? course : nil, label: nil)
        }
        return want
    }

    /// A CoT type's 2525C symbol icon, for a data package's item not on
    /// the map (G4.5c2); nil before the map takes markers.
    func symbolIcon(forType type: String) -> String? {
        host.markerEngine.flatMap { symbolIcon(type, $0) }
    }

    /// A CoT type's 2525C symbol as a base64:// icon, or nil when none draws.
    private func symbolIcon(_ type: String, _ engine: EngineBridge) -> String? {
        if let known = symbolIcons[type] { return known }
        let mapper = symbols ?? CotSymbols { engine.canRenderSymbol($0) }
        symbols = mapper
        let code = mapper.mil2525C(fromCotType: type).uppercased()
        let uri = code.isEmpty ? nil : engine.symbolPNG(code).map(Self.base64URI)
        symbolIcons[type] = uri
        return uri
    }

    /// The engine's base64:// loader decodes URL-safe Base64.
    static func base64URI(_ png: [UInt8]) -> String {
        let s = Data(png).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return "base64://" + s
    }
}

/// 5.5's self marker (LocationMapComponent): 32 x 43, its default colours.
enum SelfMarker {
    static let width = 32, height = 43
    static let fill: UInt32 = 0xFF44_B2DD
    static let stroke: UInt32 = 0xFFFF_FFFF
}
