// Audit S5: the Overlay Manager's model, tested on its own with a fake
// app (OverlayManagerHost) — a row's title, a click's select and go-to,
// Multi-Select's Delete, and the distance sort's reference point.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class OverlayManagerModelTests: XCTestCase {
    private var keychain: TemporaryKeychain?
    private var url: URL!
    private let here = CotPoint(lat: 37.795, lon: -122.445)
    private let there = CotPoint(lat: 37.8044, lon: -122.4194)

    override func setUp() async throws {
        keychain = try TemporaryKeychain()
        url = FileManager.default.temporaryDirectory.appendingPathComponent("statesaver-\(UUID().uuidString).sqlite")
    }

    override func tearDown() async throws {
        keychain?.delete()
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }

    /// One launch of the app's connections on the store file.
    private func launch() throws -> ServerConnections {
        let settings = MemorySettings()
        return ServerConnections(settings: settings, identities: try XCTUnwrap(keychain).store,
                                 me: .testing(settings), mapItemStore: try MapItemStore(url: url))
    }

    private func marker(_ uid: String, at p: CotPoint? = nil, type: String = "a-h-G", archive: Bool = true) -> String {
        let now = Date()
        var detail = CotDetail("detail")
        if archive { detail.add(CotDetail("archive")) }
        return CotEvent(uid: uid, type: type, time: now, stale: now.addingTimeInterval(60), how: "h-g-i-g-o",
                        point: p ?? there, detail: detail).xml()
    }

    private func receive(_ c: ServerConnections, _ xml: String) {
        c.handle(.cot(xml: xml, endpoint: "test"))
    }

    private func node(_ uid: String, in nodes: [OverlayTree.Node]) -> OverlayTree.Node? {
        for n in nodes {
            if n.uid == uid { return n }
            if let found = node(uid, in: n.children ?? []) { return found }
        }
        return nil
    }

    @MainActor
    final class FakeHost: OverlayManagerHost {
        var center: CotPoint?
        var wentTo: [[CotPoint]] = []
        var fieldOfView: FieldOfView? { nil }
        var viewCenter: CotPoint? { center }
        func goTo(_ points: [CotPoint], altitude: Double?, marker: Bool, point: Bool) { wentTo.append(points) }
        func showPointDetails(_ id: String) {}
        func sendRoute(_ id: String) {}
        func deleteRoute(_ id: String) {}
        var hasDataPackagesUI: Bool { false }
        func promptExtract(_ node: OverlayTree.Node) {}
        func goToPackageFile(_ node: OverlayTree.Node) {}
        func deleteCheckedPackages(_ nodes: [OverlayTree.Node]) {}
        func exportPackage(_ export: DataPackageExport) {}
    }

    private func model(_ c: ServerConnections, _ host: FakeHost) -> OverlayManagerModel<FakeHost> {
        let defaults = UserDefaults(suiteName: "overlay-model-\(UUID().uuidString)")!
        return OverlayManagerModel(connections: c, host: host,
                                   units: UnitPreferences(settings: MemorySettings(), geoid: nil),
                                   settings: defaults,
                                   featureInspector: FeatureInspector(overlays: nil, settings: defaults),
                                   featureEditor: FeatureEditor(overlays: nil, settings: defaults),
                                   icon: { _ in nil })
    }

    func testATitleIsTheTrimmedNameUntitledWhenBlankAndTheCallsignForThisDevice() throws {
        let c = try launch()
        let host = FakeHost()
        let m = model(c, host)
        receive(c, marker("h1"))
        m.refresh()
        let n = try XCTUnwrap(node("h1", in: m.rows))
        XCTAssertEqual(m.title(n), n.title.trimmingCharacters(in: .whitespaces))

        var blank = n
        blank.title = "  "
        XCTAssertEqual(m.title(blank), "[Untitled Item]")

        var own = n
        own.title = c.uid
        XCTAssertEqual(m.title(own), c.callsign)
    }

    func testClickingAMarkerSelectsItAndGoesThereAndASecondClickUnselects() throws {
        let c = try launch()
        let host = FakeHost()
        let m = model(c, host)
        receive(c, marker("h1"))
        m.refresh()
        m.click(try XCTUnwrap(node("h1", in: m.rows)))
        XCTAssertEqual(m.selected, "h1")
        XCTAssertEqual(host.wentTo.count, 1)

        m.click(try XCTUnwrap(node("h1", in: m.rows)))
        XCTAssertNil(m.selected)
    }

    func testDeleteCheckedRemovesTheCheckedMarkers() throws {
        let c = try launch()
        let host = FakeHost()
        let m = model(c, host)
        receive(c, marker("h1"))
        receive(c, marker("h2"))
        m.refresh()
        m.beginMultiSelect(.delete)
        m.toggleChecked(try XCTUnwrap(node("h1", in: m.rows)))
        m.toggleChecked(try XCTUnwrap(node("h2", in: m.rows)))
        XCTAssertEqual(m.checkedItems.count, 2)
        m.deleteChecked()
        XCTAssertNil(node("h1", in: OverlayTree.build(c.overlays.items())))
        XCTAssertNil(node("h2", in: OverlayTree.build(c.overlays.items())))
    }

    func testTheReferenceIsTheMapCentreWhenThisDeviceHasNoPosition() throws {
        let c = try launch()
        let host = FakeHost()
        host.center = CotPoint(lat: 1, lon: 2)
        let m = model(c, host)
        let reference = try XCTUnwrap(m.reference)
        XCTAssertEqual(reference.lat, 1)
        XCTAssertEqual(reference.lon, 2)
    }
}