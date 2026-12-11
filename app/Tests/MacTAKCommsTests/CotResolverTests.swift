// The CoT file import (G4.5a): 5.5's ImportCotResolver and CotCallback.
// A .cot file holding "<event" and "<point" in its first 384 characters
// matches; its sort hands the text to CotCallback, which sends it to
// IMPORT_COT (ServerConnections.importCot) and deletes a file under
// atakdata. The gate: dev/g4/fixtures/cot-marker.cot, sorted from
// atakdata at start-up as 5.5 sorts it, is a marker on the map.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

final class CotResolverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("cot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// dev/g4/fixtures/cot-marker.cot: a hostile ground marker, "COT FILE".
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("dev/g4/fixtures/cot-marker.cot")
    static let fixtureUID = "g4-cot-file-marker"

    private var atak: URL { dir.appendingPathComponent("atak") }

    private func file(_ path: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func resolver() -> ImportCotResolver {
        ImportCotResolver(displayName: "CoT Event", destinationDir: atak)
    }

    // MARK: - match

    func testItMatchesACotFileWithAnEventAndAPointInItsFirst384Characters() throws {
        let r = resolver()
        let event = #"<event uid="a" type="a-f-G" how="m-g"><point lat="1" lon="2"/></event>"#
        XCTAssertTrue(r.match(try file("a.cot", event)))
        XCTAssertTrue(r.match(try file("b.COT", event)), "the extension in any case")
        XCTAssertFalse(r.match(try file("c.xml", event)), "only .cot")
        XCTAssertFalse(r.match(try file("d.cot", #"<event uid="a"></event>"#)), "no <point")
        XCTAssertFalse(r.match(try file("e.cot", "<point/>")), "no <event")
        let late = "<event>" + String(repeating: " ", count: ImportCotResolver.probeSize) + "<point/></event>"
        XCTAssertFalse(r.match(try file("f.cot", late)), "the point past the probe")
        XCTAssertFalse(r.match(try file("g.cot", "")), "empty")
        XCTAssertFalse(r.match(dir.appendingPathComponent("missing.cot")))
        XCTAssertEqual(r.contentType, "CoT Event")
        XCTAssertEqual(r.mimeType, "application/cot+xml")
    }

    // MARK: - the sort

    func testItsSortHandsTheTextToCotCallbackAndNothingElse() throws {
        let r = resolver()
        let imported = Texts()
        let sorted = SortedCount()
        r.addBeginImportListener(CotCallback(atakdata: { nil }) { imported.add($0) })
        r.addFileSortedListener(sorted)
        let text = try String(contentsOf: Self.fixture, encoding: .utf8)
        let cot = try file("in/marker.cot", text)
        XCTAssertTrue(r.beginImport(cot, flags: [.importCopy]))
        XCTAssertEqual(imported.list, [text], "the whole file, as read")
        XCTAssertEqual(sorted.count, 0, "no file-sorted or import listener hears of it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cot.path), "outside atakdata, the file stays")
        XCTAssertEqual(r.destinationPath(for: cot), cot, "its destination is itself")
        XCTAssertFalse(FileManager.default.fileExists(atPath: atak.path), "nothing is copied")
        XCTAssertFalse(r.beginImport(try file("empty.cot", ""), flags: []), "an empty file isn't sorted")
        XCTAssertTrue(resolver().beginImport(cot, flags: []), "with no listener it still answers true, as 5.5's does")
    }

    func testCotCallbackDeletesAFileUnderAtakdataOnly() throws {
        let atakdata = dir.appendingPathComponent("atakdata")
        let callback = CotCallback(atakdata: { atakdata }) { _ in }
        let inside = try file("atakdata/sub/a.cot", "<event><point/></event>")
        let outside = try file("elsewhere/a.cot", "<event><point/></event>")
        XCTAssertTrue(callback.onBeginImport(inside, flags: [], opaque: "<event/>"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path), "under atakdata: deleted")
        XCTAssertTrue(callback.onBeginImport(outside, flags: [], opaque: "<event/>"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path), "elsewhere: kept")
        XCTAssertFalse(callback.onBeginImport(outside, flags: [], opaque: nil), "no text, no import")
    }

    // MARK: - GetKernelSorters

    @MainActor
    func testItIsThirdIn55sListAfterKMLWithItsCallback() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let imported = Texts()
        resolvers.importCot = { imported.add($0) }
        let sorters = resolvers.kernelSorters()
        defer { resolvers.cleanup(sorters) }
        // 5.5: KML, the contact CSV (G4.7c), then CoT
        let cot = try XCTUnwrap(sorters.firstIndex { $0 is ImportCotResolver })
        XCTAssertEqual(cot, 1)
        XCTAssertEqual(sorters[cot].displayableName, "CoT Event")
        XCTAssertEqual(sorters[cot].destinationDir?.path, atak.path, "FileSystemUtils.getRoot()")
        XCTAssertTrue(sorters[cot].beginImport(try file("a.cot", "<event><point/></event>"), flags: []))
        XCTAssertEqual(imported.list, ["<event><point/></event>"], "the registry gave it CotCallback")
        XCTAssertTrue(resolvers.supportedExtensions.contains("cot"))
    }

    // MARK: - IMPORT_COT

    /// The gate: the fixture, left in atakdata, is sorted at start-up
    /// (ImportFilesTask), taken in as if heard, and is a marker on the map;
    /// the file is gone, so the next start-up doesn't import it again.
    @MainActor
    func testACotFileInAtakdataIsAMarkerOnTheMap() async throws {
        let keychain = try TemporaryKeychain()
        defer { keychain.delete() }
        let settings = MemorySettings()
        let connections = ServerConnections(settings: settings, identities: keychain.store, me: .testing(settings))
        let atakdata = dir.appendingPathComponent("atakdata")
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        resolvers.atakdata = atakdata
        resolvers.importCot = { xml in Task { @MainActor in connections.importCot(xml) } }
        let cot = atakdata.appendingPathComponent("marker.cot")
        try FileManager.default.createDirectory(at: atakdata, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixture, to: cot)

        let sorted = await Task.detached { ImportFilesTask(resolvers: resolvers).run(atakdata) }.value
        XCTAssertEqual(sorted, 1)
        try await waitFor("the file's marker") { connections.items.markers[Self.fixtureUID] != nil }
        let marker = try XCTUnwrap(connections.items.markers[Self.fixtureUID])
        XCTAssertEqual(marker.label, "COT FILE")
        XCTAssertEqual(marker.traits.type, "a-h-G")
        XCTAssertEqual(marker.point.lat, 38.8977, accuracy: 1e-9)
        XCTAssertEqual(marker.point.lon, -77.0365, accuracy: 1e-9)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cot.path), "deleted from atakdata")
    }

    @MainActor
    func testAnInvalidEventIsDroppedAndAContactsSAAddsAContactWithNoPath() throws {
        let keychain = try TemporaryKeychain()
        defer { keychain.delete() }
        let settings = MemorySettings()
        let connections = ServerConnections(settings: settings, identities: keychain.store, me: .testing(settings))
        connections.importCot(#"<event uid="x" type="a-h-G" time="2026-12-05T12:00:00Z" start="2026-12-05T12:00:00Z""#
            + #" stale="2026-12-05T12:05:00Z"><point lat="1" lon="2"/></event>"#)
        connections.importCot("not CoT")
        XCTAssertNil(connections.items.markers["x"], "no how: CotEvent.isValid fails")
        let sa = #"<event version="2.0" uid="peer" type="a-f-G-U-C" how="m-g""#
            + #" time="2026-12-05T12:00:00Z" start="2026-12-05T12:00:00Z" stale="2026-12-05T12:05:00Z">"#
            + #"<point lat="1" lon="2" hae="0" ce="9" le="9"/>"#
            + #"<detail><contact callsign="PEER" endpoint="*:-1:stcp"/></detail></event>"#
        connections.importCot(sa)
        let contact = try XCTUnwrap(connections.items.contacts["peer"], "5.5's ContactListDetailHandler adds it")
        XCTAssertEqual(contact.callsign, "PEER")
        XCTAssertTrue(contact.paths.isEmpty, "heard over no server or mesh")
        XCTAssertNil(connections.items.markers["peer"], "a contact, not a marker")
    }
}

private final class Texts: @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String] = []
    var list: [String] { lock.withLock { texts } }
    func add(_ text: String) { lock.withLock { texts.append(text) } }
}

private final class SortedCount: FileSortedListener, @unchecked Sendable {
    private(set) var count = 0
    func onFileSorted(_ notification: ImportResolver.FileSortedNotification) { count += 1 }
}
