// MapItems.swift — the map's items in one place (G3 clean-code re-audit,
// N1): the contacts, the CoT markers, the R&B lines, the routes, which of
// them are hidden, and where a click or an end is (MapLocator). This client
// counts as an item too: a line's end can be tied to it.
//
// Everything that follows the items used to list the stores one by one
// (ServerConnections, the archive, the Overlay Manager, the map). It now
// asks this type, so a new kind of item joins here:
//
// - `changed` fires once after any of them changed (this client's position
//   and details included), on the main queue after the change has landed,
//   coalesced to one per turn of the queue: objectWillChange fires before
//   a change, so each follower used to defer its own work the same way;
// - `receive` reads a CoT event commo heard once and hands it to each
//   kind, or, a delete task, takes it as 5.5's CotDeleteImporter does
//   (`importDelete`); `expire` and `removeHeard` do the stale-time and
//   stop work;
// - the archive (G3.9a): what is kept across launches (`archivedItems`)
//   and how a kept one comes back (`importKept`), with the events 5.5
//   writes for a line and a route, which Send uses too.

import Combine
import Foundation
import MacTAKCot

@MainActor
public final class MapItems {
    /// Who this client hears, on any server or the mesh (G3.4c).
    public let contacts: ContactStore
    /// The CoT markers it hears or places that aren't contacts (G3.7c).
    public let markers: CotMarkerStore
    /// Range and bearing lines, made here or heard (G3.8c/d).
    public let rangeBearing = RangeBearingLines()
    /// Routes, made here or heard (G3.10a).
    public let routes = Routes()
    /// Which items are hidden (G3.11b), kept across launches for the
    /// archived ones.
    public let visibility = MapVisibility()
    /// Where a click on the map is, and an item's place (G3.9d); the app
    /// gives it the engine's altitude source.
    public let locator: MapLocator
    /// Fires after any item changed; see the header.
    public var changed: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }

    private let me: SelfReporter
    private var selfUID: String { me.details.uid }
    private let changes = PassthroughSubject<Void, Never>()
    private var changePending = false
    private var watches: [AnyCancellable] = []
    /// Keeps the archived items across launches, when a store was given.
    private var archive: MapItemSync?

    /// With a `store`, the kept items come back now and are kept from then on.
    public init(me: SelfReporter, store: MapItemStore? = nil) {
        self.me = me
        let contacts = ContactStore(selfUID: me.details.uid)
        self.contacts = contacts
        markers = CotMarkerStore(selfUID: me.details.uid) { contacts[$0] != nil }
        locator = MapLocator(markers: markers, contacts: contacts, me: me)
        watches = [contacts.objectWillChange, markers.objectWillChange, rangeBearing.objectWillChange,
                   routes.objectWillChange, visibility.objectWillChange, me.objectWillChange]
            .map { $0.sink { [weak self] _ in self?.scheduleChanged() } }
        archive = store.map { store in
            MapItemSync(archive: MapItemArchive(store: store, selfUID: me.details.uid),
                        importer: { [unowned self] item in importKept(item) },
                        items: { [unowned self] in archivedItems() },
                        changed: changed)
        }
        archive?.restore()
    }

    private func scheduleChanged() {
        guard !changePending else { return }
        changePending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.changePending = false
                self?.changes.send()
            }
        }
    }

    // MARK: - what commo hears

    /// Hands a CoT event heard `via` a server or the mesh, or imported
    /// from a file (no path), to each kind, or takes it as a delete task.
    public func receive(_ xml: String, via path: Contact.Path?, at now: Date = Date()) {
        guard let event = try? CotEvent.parse(xml, now: now) else { return }
        if let task = CotDelete.parse(event) {
            importDelete(task, at: now)
            return
        }
        contacts.receive(event, via: path, at: now)
        markers.receive(event, xml: xml, at: now)
        rangeBearing.receive(event, isMarker: isMapItem)
        routes.receive(event, isItem: isMapItem)
    }

    /// CotMapComponent.processCotEvent with "from" MissionPackage (G4.5b): a
    /// data package's event, taken by the map's importers only, as 5.5's
    /// MissionPackageExtractor hands it over; chat and Network Resources
    /// don't hear it. A contact's SA adds a contact with no path. Routes
    /// and lines are taken as the archive takes its own, so a line whose
    /// end isn't on the map yet is added and defers: the extractor offers
    /// those again once everything else is in, and their ends are then
    /// tied (5.5's RangeAndBearingImporter).
    public func importPackaged(_ xml: String, at now: Date = Date()) -> ImportResult {
        guard let event = try? CotEvent.parse(xml, now: now) else { return .failure }
        if let task = CotDelete.parse(event) {
            importDelete(task, at: now)
            return .success
        }
        let contact = contacts.receive(event, via: nil, at: now)
        let marker = markers.receive(event, xml: xml, at: now)
        if routes.restore(event, isItem: isMapItem, selfUID: selfUID) == .success { return .success }
        switch rangeBearing.restore(event, isMarker: isMapItem, selfUID: selfUID) {
        case .success: return .success
        case .deferred: return .deferred
        case .failure: return contact || marker ? .success : .failure
        }
    }

    /// 5.5's CotDeleteImporter: a force delete removes the item the task
    /// names, whatever kind it is; otherwise a marker or contact it names
    /// goes stale now (staleRemoteDisconnects, on by default). 5.5 also
    /// takes the stale step after a force delete that finds no item; here
    /// that step then finds nothing either.
    ///
    /// Not as 5.5: there is no findAssocShape step, which swaps a shape's
    /// part (a shape's centre marker, an R&B end marker) for the shape, as
    /// no part of an item is an item of its own here yet; and no item here
    /// sets remoteDelete false (5.5's own location marker does, which isn't
    /// one of these).
    func importDelete(_ task: CotDelete, at now: Date) {
        if task.force, remove(task.uid) { return }
        // A uid is a marker's or a contact's, never both.
        _ = markers.forceStale(task.uid, at: now) || contacts.forceStale(task.uid, at: now)
    }

    /// Removes the item `uid` of any kind; returns whether one was here.
    private func remove(_ uid: String) -> Bool {
        markers.remove(uid: uid) || contacts.remove(uid) || rangeBearing.remove(id: uid) || routes.remove(id: uid)
    }

    /// Whether a uid is something a line's end or a route's point can be
    /// tied to here: a CoT marker, a contact or this client.
    public func isMapItem(_ uid: String) -> Bool {
        markers[uid] != nil || contacts[uid] != nil || uid == selfUID
    }

    /// MapGroup.deepFindUID: whether any item here has the uid.
    public func hasItem(_ uid: String) -> Bool {
        isMapItem(uid) || routes[uid] != nil || rangeBearing[uid] != nil
    }

    /// Removes the contacts and markers whose time is up.
    func expire() {
        contacts.expire()
        markers.expire()
    }

    /// Forgets the contacts and markers when commo stops; the archived
    /// markers come back with the next `startKeeping`.
    func removeHeard() {
        contacts.removeAll()
        markers.removeAll()
    }

    // MARK: - the events 5.5 writes

    /// The line as 5.5 writes it (u-rb-a, RangeBearingEvent), its ends
    /// where they are now, for a style and a time; nil when an end has no
    /// place here (its contact just went).
    func lineEvent(_ line: RangeBearingLine) -> ((RangeBearing.Style, Date) -> CotEvent)? {
        guard let start = place(line.start), let end = place(line.end) else { return nil }
        let startUID = namedUID(line.start), endUID = namedUID(line.end)
        return { style, now in
            RangeBearingEvent.make(uid: line.id, title: line.title, start: start, end: end,
                                   startUID: startUID, endUID: endUID, style: style,
                                   color: line.color, weight: line.weight, archive: line.archived,
                                   creator: line.creator, now: now)
        }
    }

    /// The route as 5.5 writes it, with where its centre's altitude comes from.
    func routeEvent(_ route: Route, at now: Date) -> CotEvent {
        RouteEvent.make(route, center: route.center.map(locator.elevationSource), now: now)
    }

    /// Where an end is now: its place, or its marker's, contact's or this client's.
    private func place(_ end: RangeBearingEnd) -> CotPoint? {
        switch end {
        case .point(let p): return p
        case .item(let id):
            return markers[id]?.point ?? contacts[id]?.point ?? (id == selfUID ? me.location?.point : nil)
        }
    }

    /// 5.5's isEndpointSerializable: only a CoT marker's uid is written.
    private func namedUID(_ end: RangeBearingEnd) -> String? {
        if case .item(let id) = end, markers[id] != nil { return id }
        return nil
    }

    // MARK: - kept across launches

    /// Whether the archived items are being kept.
    var isKeeping: Bool { archive?.isKeeping ?? false }

    /// Takes the kept items back again after `suspendKeeping`.
    func startKeeping() {
        if archive?.isKeeping == false { archive?.restore() }
    }

    /// Writes once more, then stops keeping until `startKeeping`.
    func suspendKeeping() { archive?.suspend() }

    /// Writes the archived items that changed now.
    func syncArchive() { archive?.sync() }

    /// Takes one kept item back through the importers: the markers, the
    /// routes, then the lines, which defer while a marker they name isn't
    /// in yet. Each takes the row's `visible` as 5.5's importers take the
    /// StateSaver's extra: a marker always (MarkerImporter), a route as a
    /// shape, its points with it (DrawingImporter), a line when it is
    /// first added (RangeAndBearingImporter), which a kept one is.
    private func importKept(_ kept: StoredMapItem) -> ImportResult {
        let xml = kept.event
        guard let event = try? CotEvent.parse(xml) else { return .failure }
        let marker = markers.receive(event, xml: xml)
        if marker { visibility.set(kept.uid, visible: kept.visible) }
        if routes.restore(event, isItem: isMapItem, selfUID: selfUID) == .success {
            if let route = routes[kept.uid], visibility.isVisible(route.id) != kept.visible {
                visibility.set([route.id] + route.points.map(\.uid), visible: kept.visible)
            }
            return .success
        }
        switch rangeBearing.restore(event, isMarker: isMapItem, selfUID: selfUID) {
        case .success:
            visibility.set(kept.uid, visible: kept.visible)
            return .success
        case .deferred: return .deferred
        case .failure: return marker ? .success : .failure
        }
    }

    /// The archived markers as they came, the routes as 5.5 writes them,
    /// and the archived lines as 5.5 stores them (u-rb-a, units as 5.5's
    /// defaults: a line keeps none of its own here). A line with an end
    /// that has no place right now (its contact just went) is left as last
    /// stored.
    private func archivedItems() -> [ArchivedItem] {
        let kept = markers.markers.compactMap { m in
            m.archivedEvent.map { xml in
                ArchivedItem(uid: m.uid, type: m.type, signature: xml, visible: visibility.isVisible(m.uid)) { xml }
            }
        }
        let lines = rangeBearing.lines.filter(\.archived).map { line -> ArchivedItem in
            guard let event = lineEvent(line) else {
                return ArchivedItem(uid: line.id, type: RangeBearingEvent.type, signature: nil) { "" }
            }
            return ArchivedItem(uid: line.id, type: RangeBearingEvent.type,
                                signature: event(.atak, Date(timeIntervalSince1970: 0)).xml(),
                                visible: visibility.isVisible(line.id)) { event(.atak, Date()).xml() }
        }
        // the centre's altitude source is looked up only when a route is written
        // a route the tool is still drawing, under two points, isn't kept: 5.5
        // removes it if the tool ends there (RouteEditTool.onToolEnd)
        let keptRoutes = routes.routes.filter { $0.archived && $0.points.count >= 2 }.map { route in
            ArchivedItem(uid: route.id, type: Route.type,
                         signature: RouteEvent.make(route, center: nil, now: Date(timeIntervalSince1970: 0)).xml(),
                         visible: visibility.isVisible(route.id)) {
                self.routeEvent(route, at: Date()).xml()
            }
        }
        return kept + lines + keptRoutes
    }
}
