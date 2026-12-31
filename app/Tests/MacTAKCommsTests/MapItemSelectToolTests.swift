// G4.5c3: 5.5's map select for a data package (MapItemSelectTool,
// MissionPackageMapOverlay.startMapSelectTool, MissionPackageReceiver
// findMapItem): toggle, refuse, a waypoint as its route, Clear, Done, close.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class MapItemSelectToolTests: XCTestCase {
    private let here = CotPoint(lat: 37.795, lon: -122.445)
    private let there = CotPoint(lat: 37.8044, lon: -122.4194)

    private func tool(_ items: [String: MapSelectCandidate]) -> MapItemSelectTool {
        let tool = MapItemSelectTool()
        tool.resolve = { items[$0] }
        tool.begin(packageUID: "pkg", title: "Add to Pack")
        return tool
    }

    private func marker(_ uid: String, type: String = "a-h-G", keys: Set<String> = []) -> MapSelectCandidate {
        MapSelectCandidate(uid: uid, type: type, title: uid, keys: keys, point: here)
    }

    func testAClickTogglesTheItem() {
        let tool = tool(["hostile": marker("hostile")])
        XCTAssertEqual(tool.click(uid: "hostile"), .selected)
        XCTAssertEqual(tool.chosen.map(\.uid), ["hostile"])
        XCTAssertEqual(tool.click(uid: "hostile"), .deselected)
        XCTAssertTrue(tool.chosen.isEmpty)
        XCTAssertEqual(tool.prompt, MapItemSelectTool.promptText)
    }

    func testTheGroundDoesNothing() {
        let tool = tool(["hostile": marker("hostile")])
        tool.click(uid: "hostile")
        tool.clickGround()
        XCTAssertEqual(tool.chosen.map(\.uid), ["hostile"])
    }

    func testSelfSPIAndTheDisallowKeysAreRefused() {
        var toasts: [String] = []
        let tool = tool([
            "me": marker("me", type: "self"),
            "spi": marker("spi", type: "b-m-p-s-p-i"),
            "role": marker("role", keys: ["atakRoleType"]),
            "911": marker("911", keys: ["emergency"]),
            "local": marker("local", keys: ["nevercot"]),
            "hostile": marker("hostile"),
        ])
        tool.toast = { toasts.append($0) }
        for uid in ["me", "spi", "role", "911", "local"] {
            XCTAssertEqual(tool.click(uid: uid), .refused, uid)
        }
        XCTAssertTrue(tool.chosen.isEmpty)
        XCTAssertEqual(toasts, Array(repeating: MapItemSelectTool.refusedText, count: 5))
        XCTAssertEqual(tool.click(uid: "hostile"), .selected, "a marker with none of those keys is kept")
    }

    func testAFeatureIsRefused() {
        var toast: String?
        let tool = tool([:])
        tool.toast = { toast = $0 }
        XCTAssertEqual(tool.clickFeature(hasFile: false), .refused, "spatialdb with no file")
        XCTAssertEqual(toast, MapItemSelectTool.refusedText)
        XCTAssertEqual(tool.clickFeature(hasFile: true), .refused, "a feature is not a package map item here")
    }

    func testAWaypointSelectsItsRoute() {
        let tool = tool(["route-1": MapSelectCandidate(uid: "route-1", type: "b-m-r", title: "Route 1", point: there)])
        tool.routeForWaypoint = { $0 == "wp-1" ? "route-1" : nil }
        XCTAssertEqual(tool.click(uid: "wp-1"), .selected)
        XCTAssertEqual(tool.chosen.map(\.uid), ["route-1"])
        XCTAssertEqual(tool.chosen.first?.title, "Route 1")
    }

    func testClearRemoveAndBack() {
        let tool = tool([
            "a": marker("a"),
            "b": marker("b"),
        ])
        tool.click(uid: "a")
        tool.click(uid: "b")
        tool.remove("a")
        XCTAssertEqual(tool.chosen.map(\.uid), ["b"])
        XCTAssertTrue(tool.removeLast())
        XCTAssertTrue(tool.chosen.isEmpty)
        XCTAssertFalse(tool.removeLast(), "an empty selection ends the tool")
        tool.click(uid: "a")
        tool.click(uid: "b")
        tool.clear()
        XCTAssertTrue(tool.chosen.isEmpty)
        XCTAssertTrue(tool.running, "Clear leaves the tool running")
    }

    func testDoneKeepsTheUidsAndCloseDropsThem() {
        var finishes: [MapSelectFinish] = []
        let tool = tool(["a": marker("a"), "b": marker("b")])
        tool.finished = { finishes.append($0) }
        tool.click(uid: "a")
        tool.click(uid: "b")
        tool.done()
        XCTAssertEqual(finishes, [MapSelectFinish(packageUID: "pkg", uids: ["a", "b"], done: true)])
        XCTAssertFalse(tool.running)

        tool.begin(packageUID: nil, title: "Add to Data Package")
        tool.click(uid: "a")
        tool.close()
        XCTAssertEqual(finishes.last, MapSelectFinish(packageUID: nil, uids: [], done: false))
    }

    func testDoneWithNothingSelectedKeepsNoUids() {
        var finish: MapSelectFinish?
        let tool = tool([:])
        tool.finished = { finish = $0 }
        tool.done()
        XCTAssertEqual(finish, MapSelectFinish(packageUID: "pkg", uids: [], done: true))
    }

    func testLookupMapsAWaypointToItsRouteAndNamesTheDisallowKeys() throws {
        let markers = CotMarkerStore(selfUID: "me") { _ in false }
        let routes = Routes(newID: { "route-1" })
        let route = routes.add(points: [
            .waypoint(here, uid: "wp-a", callsign: "SP"),
            .waypoint(there, uid: "wp-b", callsign: "VDO"),
        ])
        let waypoint = try XCTUnwrap(route.points.first { $0.isWaypoint })
        XCTAssertEqual(MapSelectLookup.route(containingWaypoint: waypoint.uid, in: routes)?.id, route.id)

        let now = Date()
        var detail = CotDetail("detail")
        detail.add(CotDetail("emergency"))
        let event = CotEvent(uid: "hostile-1", type: "a-h-G", time: now, stale: now.addingTimeInterval(3600),
                             how: "h-g-i-g-o", point: here, detail: detail)
        XCTAssertTrue(markers.receive(event, xml: event.xml()))
        let marker = try XCTUnwrap(markers["hostile-1"])
        XCTAssertEqual(MapSelectLookup.keys(of: marker), ["emergency"])
    }
}
