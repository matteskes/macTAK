// The import resolvers (G4.1b): 5.5's ImportResolver rules, the KML
// resolver, GetKernelSorters' order, the callback registry, ImportFileTask
// and ImportFilesTask, and a KML imported through the whole chain to the
// overlay store.

import Foundation
import XCTest
@testable import MacTAKComms

final class ImportResolverTests: XCTestCase {
    private var dir: URL!
    private let kml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document/></kml>
        """

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-resolvers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var atak: URL { dir.appendingPathComponent("atak") }
    private var overlays: URL { atak.appendingPathComponent("overlays") }

    @discardableResult
    private func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - ImportResolver

    func testMatchIsByExtensionInAnyCase() {
        let r = PlainResolver(ext: ".abc", destinationDir: overlays)
        XCTAssertTrue(r.match(URL(fileURLWithPath: "/x/a.ABC")))
        XCTAssertFalse(r.match(URL(fileURLWithPath: "/x/a.abcd")))
        XCTAssertFalse(PlainResolver(ext: nil, destinationDir: overlays).match(URL(fileURLWithPath: "/x/a")))
    }

    func testDestinationAppendsTheExtensionCaseSensitively() {
        let r = PlainResolver(ext: ".kml", destinationDir: overlays)
        XCTAssertEqual(r.destinationPath(for: URL(fileURLWithPath: "/x/a.kml"))?.lastPathComponent, "a.kml")
        XCTAssertEqual(r.destinationPath(for: URL(fileURLWithPath: "/x/A.KML"))?.lastPathComponent, "A.KML.kml")
        XCTAssertEqual(r.destinationPath(for: URL(fileURLWithPath: "/x/notes"))?.path, overlays.appendingPathComponent("notes.kml").path)
    }

    func testCopyBeatsMoveBeatsInPlace() throws {
        let r = PlainResolver(ext: ".abc", destinationDir: overlays)
        let src = try file("in/a.abc")
        XCTAssertTrue(r.beginImport(src, flags: [.importCopy, .importMove, .importInPlace]))
        XCTAssertTrue(exists(src), "copied, not moved")
        XCTAssertEqual(r.sorted.last?.dst.path, overlays.appendingPathComponent("a.abc").path)

        let moved = try file("in/b.abc")
        XCTAssertTrue(r.beginImport(moved, flags: [.importMove, .importInPlace]))
        XCTAssertFalse(exists(moved), "moved")
        XCTAssertTrue(exists(overlays.appendingPathComponent("b.abc")))

        let kept = try file("in/c.abc")
        XCTAssertTrue(r.beginImport(kept, flags: []))
        XCTAssertEqual(r.sorted.last?.dst.path, kept.path, "no strategy: used in place")
        XCTAssertFalse(exists(overlays.appendingPathComponent("c.abc")))
    }

    func testACopyOrMoveReplacesTheFileAtTheDestination() throws {
        let r = PlainResolver(ext: ".abc", destinationDir: overlays)
        try file("atak/overlays/a.abc", "old")
        XCTAssertTrue(r.beginImport(try file("in/a.abc", "new"), flags: [.importMove]))
        XCTAssertEqual(try String(contentsOf: overlays.appendingPathComponent("a.abc"), encoding: .utf8), "new")
        XCTAssertTrue(r.beginImport(try file("in/a.abc", "newer"), flags: [.importCopy]))
        XCTAssertEqual(try String(contentsOf: overlays.appendingPathComponent("a.abc"), encoding: .utf8), "newer")
    }

    func testADirectoryIsAlwaysUsedInPlace() throws {
        let r = PlainResolver(ext: ".abc", destinationDir: overlays)
        let d = dir.appendingPathComponent("folder.abc")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        XCTAssertTrue(r.beginImport(d, flags: [.importCopy]))
        XCTAssertEqual(r.sorted.last?.dst.path, d.path)
    }

    func testListenersHearTheSortedFileThenTheImport() throws {
        let r = ImportKMLResolver(displayName: "KML File", destinationDir: overlays)
        let log = Log()
        r.addFileSortedListener(log)
        r.addFileSortedListener(log)   // a set: once
        r.addFileImportedListener(log)
        let src = try file("in/a.kml", kml)
        XCTAssertTrue(r.beginImport(src, flags: [.importCopy, .zoomToFile]))
        XCTAssertTrue(r.fileSorted)
        XCTAssertEqual(log.events, ["sorted KML application/vnd.google-earth.kml+xml", "imported"])
        XCTAssertEqual(log.notifications.first?.dstUri, overlays.appendingPathComponent("a.kml").absoluteString)
        XCTAssertEqual(log.notifications.first?.srcUri, src.absoluteString)
        XCTAssertEqual(log.notifications.first?.sortFlags, [.importCopy, .zoomToFile])
        r.removeFileSortedListener(log)
        XCTAssertTrue(r.beginImport(src, flags: [.importCopy]))
        XCTAssertEqual(log.events.count, 3, "only the import listener is left")
    }

    // MARK: - ImportKMLResolver

    func testKmlMatchesByExtensionThenContent() throws {
        let r = ImportKMLResolver(displayName: "KML File", destinationDir: overlays)
        XCTAssertTrue(r.match(try file("a.kml", kml)))
        XCTAssertTrue(r.match(try file("b.KML", "<?xml?><k:kml xmlns:k=\"http://www.opengis.net/kml/2.2\"/>")))
        XCTAssertFalse(r.match(try file("c.kml", "<gpx/>")), "not KML inside")
        XCTAssertFalse(r.match(try file("d.xml", kml)), "not a .kml")
        XCTAssertFalse(r.match(try file("e.kml", "")), "empty")
        let late = String(repeating: " ", count: ImportKMLResolver.probeCharacters) + "<kml/>"
        XCTAssertFalse(r.match(try file("f.kml", late)), "only the first 2048 characters are read")
        XCTAssertEqual(r.contentType, "KML")
        XCTAssertEqual(r.mimeType, "application/vnd.google-earth.kml+xml")
        XCTAssertEqual(r.destinationPath(for: URL(fileURLWithPath: "/x/a.kml"))?.path,
                       overlays.appendingPathComponent("a.kml").path)
    }

    // MARK: - GetKernelSorters

    @MainActor
    func testKernelSortersAreInFivePointFivesOrder() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let extra = PlainResolver(ext: ".abc", destinationDir: overlays)
        resolvers.addImporterClass(extra)
        resolvers.addImporterClass(extra)
        let sorters = resolvers.kernelSorters()
        XCTAssertTrue(sorters.first is ImportKMLResolver, "KML is first in 5.5's list")
        XCTAssertEqual(sorters.filter { $0 === extra }.count, 1, "a dynamically registered one is in once")
        let at = try XCTUnwrap(sorters.firstIndex { $0 === extra })
        XCTAssertTrue(sorters[at - 1] is ImportMissionV2PackageResolver, "after the built-in ones up to the TXT resolvers")
        XCTAssertTrue(sorters[at + 1] is ImportKMZResolver, "before the yet-to-be-ported ones, KMZ among them")
        XCTAssertEqual(sorters.count, 22)
        // the ported built-ins keep 5.5's relative order; a class 5.5 lists
        // twice is named by its extension the second time ("X(.ext)"), and
        // the non-strict data package resolver as "(non-strict)"
        let names = sorters.compactMap { r -> String? in
            if r is PlainResolver { return nil }
            let name = String(describing: type(of: r))
            if let p = r as? ImportMissionPackageResolver, !p.strict { return name + "(non-strict)" }
            let byExt = "\(name)(\(r.ext ?? ""))"
            return ImportResolvers.kernelOrder.contains(byExt) ? byExt : name
        }
        var cursor = ImportResolvers.kernelOrder.startIndex
        for name in names {
            let at = ImportResolvers.kernelOrder[cursor...].firstIndex(of: name)
            XCTAssertNotNil(at, "\(name) out of 5.5's order")
            cursor = (at ?? cursor) + 1
        }
        XCTAssertFalse(sorters[0] === resolvers.kernelSorters()[0], "a fresh list each time")
    }

    // MARK: - the callback registry

    func testRegistryCallbacksReachSubclassesAndImportListenersReachEveryResolver() {
        let registry = ImportResolverCallbackRegistry()
        let base = Log(), kml = Log(), all = Log()
        registry.register(ImportResolver.self, .init(fileSorted: [base]))
        registry.register(ImportKMLResolver.self, .init(match: [kml]))
        let k = ImportKMLResolver(displayName: "KML File", destinationDir: overlays)
        let p = PlainResolver(ext: ".abc", destinationDir: overlays)
        registry.registerResolver(k)
        registry.registerResolver(p)
        registry.registerImportListener(all)
        XCTAssertTrue(k.notifyMatchListeners(URL(fileURLWithPath: "/x/a.kml")))
        XCTAssertEqual(kml.events, ["match a.kml"])
        p.notifyMatchListeners(URL(fileURLWithPath: "/x/a.abc"))
        XCTAssertEqual(kml.events.count, 1, "the KML callback isn't PlainResolver's")
        for r in [k, p] {
            XCTAssertTrue(r.hasFileImportedListener(all), "registered before the listener, still given it")
        }
        registry.unregisterResolver(k)
        XCTAssertFalse(k.hasFileImportedListener(all))
        _ = base
    }

    // MARK: - ImportFileTask

    @MainActor
    func testAKmlImportsThroughTheWholeChainToTheStore() async throws {
        let manager = ImporterManager()
        let overlaysModel = FileOverlays(atakDir: atak, importers: manager)
        let engine = FakeOverlayEngine()
        engine.stored = []
        var scanned = false
        overlaysModel.onScanned = { scanned = true }
        XCTAssertTrue(overlaysModel.scanWhenReady(engine))
        try await waitUntil { scanned }
        XCTAssertTrue(engine.added.isEmpty, "nothing in overlays/ yet")
        let task = ImportFileTask(resolvers: ImportResolvers(atakDir: atak, importers: manager))
        let src = try file("Downloads/route.kml", kml)

        let result = await task.run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        let dest = overlays.appendingPathComponent("route.kml")
        XCTAssertEqual(result.file?.path, dest.path)
        XCTAssertEqual(result.type, "KML")
        XCTAssertFalse(exists(src), "moved by default (no FlagCopyFile)")
        XCTAssertTrue(exists(dest))
        try await waitUntil { !engine.imported.isEmpty }
        XCTAssertEqual(engine.imported.map(\.path), [dest.path])
        XCTAssertEqual(engine.imported.first?.hint, "ogr")
        XCTAssertEqual(engine.imported.first?.hide, false)

        // again, as a copy, hidden: the engine drops the stored one and parses it again
        engine.stored = [(dest.path, "kml")]
        let again = try file("Downloads/route.kml", kml)
        let copied = await ImportFileTask(resolvers: task.resolvers, flags: [.copyFile, .hideFile]).run(again.path)
        XCTAssertTrue(copied.isSuccess)
        XCTAssertTrue(exists(again), "copied")
        try await waitUntil { engine.imported.count == 2 }
        XCTAssertEqual(engine.imported.last?.hide, true, "HIDE_FILE reaches the engine")
        XCTAssertTrue(engine.removed.isEmpty, "the engine drops the stored copy itself (importData)")
    }

    @MainActor
    func testAnUnsupportedOrMissingFileSaysSo() async throws {
        let task = ImportFileTask(resolvers: ImportResolvers(atakDir: atak, importers: ImporterManager()))
        let txt = try file("notes.kml", "plain text")
        var r = await task.run(txt.path)
        XCTAssertEqual(r.error, "Did not import unsupported file: notes.kml")
        r = await task.run(dir.appendingPathComponent("gone.kml").path)
        XCTAssertEqual(r.error, "Import file not found: gone.kml")
        r = await task.run("")
        XCTAssertEqual(r.error, "No file specified")
        r = await task.run(URL(fileURLWithPath: txt.path).absoluteString)
        XCTAssertEqual(r.error, "Did not import unsupported file: notes.kml", "a file: URI is read as its path")
    }

    @MainActor
    func testAnUnchangedFileIsDroppedWhenAskedAndAnOverwriteCanBeRefused() async throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let existing = try file("atak/overlays/a.kml", kml)
        let same = try file("in/a.kml", kml)
        let r = await ImportFileTask(resolvers: resolvers, flags: [.skipDeleteOnMD5Match]).run(same.path)
        XCTAssertTrue(r.isSuccess)
        XCTAssertEqual(r.file?.path, existing.path)
        XCTAssertEqual(r.fileMD5, ImportFileTask.md5(existing))
        XCTAssertFalse(exists(same), "the unchanged copy is deleted")

        let changed = try file("in/a.kml", kml + "\n<!-- changed -->")
        let refused = await ImportFileTask(resolvers: resolvers, flags: [.promptOverwrite],
                                           confirmOverwrite: { _ in false }).run(changed.path)
        XCTAssertEqual(refused.error, "Cancelled import: a.kml")
        XCTAssertTrue(exists(changed))
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), kml)
    }

    @MainActor
    func testSeveralMatchesAreTrimmedThenTheUserPicks() async throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let other = PlainResolver(ext: ".kml", destinationDir: dir.appendingPathComponent("other"), name: "Other")
        let twin = PlainResolver(ext: ".kml", destinationDir: dir.appendingPathComponent("twin"), name: "Other")
        resolvers.addImporterClass(other)
        resolvers.addImporterClass(twin)
        let src = try file("in/a.kml", kml)
        let offered = Offered()
        let task = ImportFileTask(resolvers: resolvers, flags: [.promptOnMultipleMatch, .copyFile],
                                  choose: { _, candidates in
                                      await offered.set(candidates.map(\.displayableName))
                                      return 1
                                  })
        let r = await task.run(src.path)
        let names = await offered.names
        XCTAssertEqual(names, ["KML File", "Other"], "one entry per name, in list order")
        XCTAssertTrue(r.resolver === other, "the pick goes first")
        XCTAssertTrue(exists(dir.appendingPathComponent("other/a.kml")))

        let cancelled = await ImportFileTask(resolvers: resolvers, flags: [.promptOnMultipleMatch],
                                             choose: { _, _ in nil }).run(src.path)
        XCTAssertEqual(cancelled.error, "Cancelled import: a.kml")

        // a resolver may trim the others away (filterFoundResolvers)
        let greedy = PlainResolver(ext: ".kml", destinationDir: dir.appendingPathComponent("greedy"), name: "Greedy")
        greedy.takesAll = true
        resolvers.addImporterClass(greedy)
        let trimmed = await ImportFileTask(resolvers: resolvers, flags: [.promptOnMultipleMatch, .copyFile],
                                           choose: { _, _ in XCTFail("one left: nobody is asked"); return nil })
            .run(src.path)
        XCTAssertTrue(trimmed.resolver === greedy)
    }

    func testSortFlagsFollowTheTaskFlags() {
        let r = ImportResolvers(atakDir: atak, importers: MainActor.assumeIsolated { ImporterManager() })
        XCTAssertEqual(ImportFileTask(resolvers: r).sortFlags, [.importMove])
        XCTAssertEqual(ImportFileTask(resolvers: r, flags: [.importInPlace]).sortFlags, [.importInPlace])
        XCTAssertEqual(ImportFileTask(resolvers: r, flags: [.importInPlace, .copyFile]).sortFlags, [.importCopy])
        XCTAssertEqual(ImportFileTask(resolvers: r, flags: [.showNotificationsDuringImport, .zoomToFile, .hideFile]).sortFlags,
                       [.showNotifications, .zoomToFile, .hideFile, .importMove])
    }

    // MARK: - ImportFilesTask

    @MainActor
    func testADirectorySortImportsInPlaceAndNeverTwiceToOneDestination() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let log = Log()
        resolvers.registry.registerImportListener(log)
        let first = try file("atakdata/a/x.kml", kml)
        try file("atakdata/b/x.kml", kml)
        try file("atakdata/c/readme.txt")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("atakdata/empty"),
                                                withIntermediateDirectories: true)
        let count = ImportFilesTask(resolvers: resolvers).run(dir.appendingPathComponent("atakdata"))
        XCTAssertEqual(count, 1, "b/x.kml would go where a/x.kml went")
        XCTAssertEqual(log.events, ["imported \(first.path) -> \(first.path)"], "in place")
        XCTAssertTrue(exists(first))
        XCTAssertFalse(exists(dir.appendingPathComponent("atakdata/empty")), "an empty directory is deleted")
        XCTAssertTrue(exists(dir.appendingPathComponent("atakdata/c/readme.txt")), "an unsupported file stays")
    }

    @MainActor
    private func waitUntil(_ done: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !done() {
            if Date() > deadline { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// A resolver with only the base rules, recording what it sorted.
private final class PlainResolver: ImportResolver, @unchecked Sendable {
    var sorted: [(src: URL, dst: URL)] = []
    var takesAll = false

    init(ext: String?, destinationDir: URL, name: String = "Plain") {
        super.init(ext: ext, destinationDir: destinationDir, displayName: name)
    }

    override func onFileSorted(src: URL, dst: URL, flags: Set<SortFlag>) {
        sorted.append((src, dst))
        super.onFileSorted(src: src, dst: dst, flags: flags)
    }

    override func filterFoundResolvers(_ resolvers: inout [ImportResolver], file: URL) {
        if takesAll { resolvers.removeAll { $0 !== self } }
    }
}

private final class Log: MatchListener, FileSortedListener, ImportListener, @unchecked Sendable {
    var events: [String] = []
    var notifications: [ImportResolver.FileSortedNotification] = []

    func onMatch(_ file: URL) -> Bool {
        events.append("match \(file.lastPathComponent)")
        return true
    }

    func onFileSorted(_ n: ImportResolver.FileSortedNotification) {
        notifications.append(n)
        events.append("sorted \(n.contentType) \(n.mimeType)")
    }

    func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>) {
        events.append(flags.isEmpty ? "imported \(src.path) -> \(dst.path)" : "imported")
    }
}

private actor Offered {
    var names: [String] = []
    func set(_ n: [String]) { names = n }
}
