// Data package import (G4.5b): 5.5's three ImportMissionPackageResolvers
// and MissionPackageCallback, the manifest, both extractors, the event
// processor's handlers and the data package watcher. The gate: the
// fixture package, imported through the Import Manager's task, lands
// where 5.5 puts each of its contents.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

final class MissionPackageTests: XCTestCase {
    private var dir: URL!
    /// What the chain needs kept alive for a test.
    private var kept: [AnyObject] = []

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        kept = []
        try? FileManager.default.removeItem(at: dir)
    }

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("dev/g4/fixtures")
    static let packageUID = "9b6f4a52-3c1e-4d8a-9f0b-6a2e1c5d7e80"

    private var atak: URL { dir.appendingPathComponent("atak") }
    private var overlays: URL { atak.appendingPathComponent("overlays") }
    private var datapackage: URL { atak.appendingPathComponent("tools/datapackage") }

    private func copyFixture(_ name: String, to path: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent(name), to: url)
        return url
    }

    // MARK: - the manifest

    func testTheManifestIsReadAsSimpleXMLReadsIt() throws {
        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <MissionPackageManifest version="2">
               <Configuration>
                  <Parameter name="uid" value="u1"/>
                  <Parameter name="name" value="n1"/>
                  <Parameter name="onReceiveDelete" value="TRUE"/>
               </Configuration>
               <Contents>
                  <Content ignore="false" zipEntry="a/b.kml"><Parameter name="contentType" value="KML"/></Content>
                  <Content ignore="false" zipEntry="a/b.kml"><Parameter name="contentType" value="KML"/></Content>
                  <Content zipEntry="c/d.COT"/>
                  <Content ignore="true" zipEntry="e/f.dbf"/>
               </Contents>
            </MissionPackageManifest>
            """
        let m = try XCTUnwrap(MissionPackageManifest.fromXml(xml, path: "/x.zip"))
        XCTAssertTrue(m.isValid)
        XCTAssertEqual(m.uid, "u1")
        XCTAssertEqual(m.name, "n1")
        XCTAssertEqual(m.contents.count, 3, "a duplicate content is kept once")
        XCTAssertEqual(m.contents[0].parameters[MissionPackageContent.parameterContentType], "KML")
        XCTAssertTrue(m.contents[1].isCoT, ".cot in any case")
        XCTAssertTrue(m.contents[2].ignore)
        XCTAssertEqual(m.mapItems.map(\.manifestUid), ["c/d.COT"])
        XCTAssertEqual(m.importInstructions, .importDelete, "Boolean.parseBoolean: any case")
        XCTAssertNotNil(MissionPackageManifest.fromXml(m.toXml(local: true), path: "/x.zip"), "it reads its own XML")

        XCTAssertNil(MissionPackageManifest.fromXml(xml.replacingOccurrences(of: " version=\"2\"", with: ""),
                                                    path: ""), "version is required")
        XCTAssertNil(MissionPackageManifest.fromXml(xml.replacingOccurrences(of: "<Contents>", with: "<Contents x=\"1\">"),
                                                    path: ""), "an unknown attribute fails it")
        XCTAssertNil(MissionPackageManifest.fromXml(xml.replacingOccurrences(of: "</Contents>",
                                                                             with: "<Other/></Contents>"),
                                                    path: ""), "an unknown element fails it")
        let unnamed = try XCTUnwrap(MissionPackageManifest.fromXml(
            xml.replacingOccurrences(of: #"<Parameter name="name" value="n1"/>"#, with: ""), path: ""))
        XCTAssertFalse(unnamed.isValid, "a name is required to be valid")

        var located = m
        located.setManifestLocation("top/MANIFEST/manifest.xml")
        XCTAssertEqual(located.zipPath("a/b.kml"), "top/a/b.kml", "entries sit under the manifest's directory")
        XCTAssertEqual(MissionPackageManifest.fromXml(xml.replacingOccurrences(of: "TRUE", with: "no"), path: "")?
            .importInstructions, .importNoDelete)
    }

    func testGetXmlAttributeAndURLEncoderAreCopied() {
        XCTAssertEqual(MissionPackageExtractor.xmlAttribute(#"<event version="2.0" uid="abc" type="a">"#, "uid"), "abc")
        XCTAssertEqual(MissionPackageExtractor.xmlAttribute("<event uid='x\"y'>", "uid"), "x",
                       "the nearer quote of either kind ends it")
        XCTAssertEqual(MissionPackageExtractor.xmlAttribute(#"uid="first" "#, "uid"), "", "not at the very start")
        XCTAssertEqual(MissionPackageEventProcessor.urlEncode("a b/c*_.-é"), "a+b%2Fc*_.-%C3%A9")
    }

    // MARK: - the resolvers

    @MainActor
    func testTheThreeResolversTake55sPlacesAndMatchAs55Does() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let sorters = resolvers.kernelSorters()
        defer { resolvers.cleanup(sorters) }
        let packages = sorters.enumerated().filter { $0.element is ImportMissionPackageResolver }
        XCTAssertEqual(packages.count, 3)
        XCTAssertTrue(sorters[packages[0].offset - 1] is ImportSHPZResolver, "strict ones after the zipped shapefile")
        XCTAssertTrue(packages[0].element is ImportMissionV1PackageResolver)
        XCTAssertTrue(packages[1].element is ImportMissionV2PackageResolver)
        XCTAssertEqual(packages[2].offset, sorters.count - 1, "the non-strict one last")
        for (_, r) in packages {
            let r = try XCTUnwrap(r as? ImportMissionPackageResolver)
            XCTAssertEqual(r.displayableName, "Data Package")
            XCTAssertEqual(r.contentType, "Data Package")
            XCTAssertEqual(r.mimeType, "application/zip")
            XCTAssertEqual(r.destinationDir?.path, datapackage.path)
        }
        let strictZip = packages[0].element, strictDpk = packages[1].element, plain = packages[2].element
        let package = try copyFixture("mission-package.zip", to: "in/a.zip")
        let dpk = try copyFixture("mission-package.zip", to: "in/a.DPK")
        let plainZip = try copyFixture("plain-package.zip", to: "in/plain.zip")
        XCTAssertTrue(strictZip.match(package))
        XCTAssertTrue(strictDpk.match(dpk), "the extension in any case")
        XCTAssertFalse(strictZip.match(plainZip), "strict: a manifest is needed")
        XCTAssertTrue(plain.match(plainZip), "non-strict: a zip nothing else takes")
        var found: [ImportResolver] = [plain, strictZip]
        strictZip.filterFoundResolvers(&found, file: package)
        XCTAssertTrue(found.count == 1 && found[0] === strictZip, "a strict match is the only resolver used")
        let notZip = dir.appendingPathComponent("in/b.zip")
        try Data("not a zip".utf8).write(to: notZip)
        XCTAssertFalse(plain.match(notZip))
        let shpz = ZipFileWriter()
        try shpz.add("a.shp", Data([0, 0, 0x27, 0x0A]))
        try shpz.add("a.shx", Data())
        try shpz.add("a.dbf", Data())
        let zippedShapefile = dir.appendingPathComponent("in/shp.zip")
        try shpz.archive().write(to: zippedShapefile)
        XCTAssertFalse(plain.match(zippedShapefile), "a zipped shapefile is a zipped shapefile")
    }

    // MARK: - through the chain

    /// The app's set-up, as MacTAKApp makes it.
    @MainActor
    private func chain() async throws -> (FakeOverlayEngine, ImportResolvers, MissionPackageFileIO, MapItems, Extracted) {
        let manager = ImporterManager()
        let model = FileOverlays(atakDir: atak, importers: manager)
        let engine = FakeOverlayEngine()
        engine.stored = []
        var scanned = false
        model.onScanned = { scanned = true }
        XCTAssertTrue(model.scanWhenReady(engine))
        try await waitFor("the store's scan") { scanned }
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        resolvers.fileSortedListener = model.sortedListener
        let files = try FileInfoStore(url: dir.appendingPathComponent("fileinfodb.sqlite"))
        resolvers.missionPackageFiles = files
        let env = MissionPackageEnvironment(atakRoot: atak, resolvers: resolvers, files: files)
        let settings = MemorySettings()
        let items = MapItems(me: .testing(settings))
        env.importCot = { xml in
            let take = { MainActor.assumeIsolated { items.importPackaged(xml) } }
            return Thread.isMainThread ? take() : DispatchQueue.main.sync(execute: take)
        }
        env.hasMapItem = { uid in DispatchQueue.main.sync { MainActor.assumeIsolated { items.hasItem(uid) } } }
        let io = MissionPackageFileIO(env: env, registry: resolvers.registry) { "TESTER" }
        let extracted = Extracted()
        io.extracted = { zip, ok in extracted.add(zip.lastPathComponent, ok) }
        io.enableFileWatching()
        kept = [model, items, manager]
        return (engine, resolvers, io, items, extracted)
    }

    /// The gate.
    @MainActor
    func testAPackageImportedThroughTheImportManagerLandsWhere55PutsIt() async throws {
        let (engine, resolvers, io, items, extracted) = try await chain()
        defer { io.disableFileWatching() }
        let src = try copyFixture("mission-package.zip", to: "in/fixture.zip")
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        let package = datapackage.appendingPathComponent("fixture.zip")
        XCTAssertEqual(result.file?.path, package.path, "the package is copied into tools/datapackage")
        try await waitFor("the extraction") { extracted.list == ["fixture.zip true"] }

        // the KML through the resolvers into overlays/ and the store
        let kml = overlays.appendingPathComponent("overlay-line.kml")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kml.path))
        try await waitFor("the KML's import") { engine.imported.contains { $0.path == kml.path } }
        // the marker on the map
        let marker = try XCTUnwrap(items.markers["g4-package-marker"])
        XCTAssertEqual(marker.label, "PACKAGE MARKER")
        // the shapefile and its members copied into overlays/, unimported until the next scan
        for name in ["line.shp", "line.shx", "line.dbf", "line.prj", "line.cpg"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: overlays.appendingPathComponent(name).path), name)
        }
        XCTAssertFalse(engine.imported.contains { $0.path.hasSuffix("line.shp") }, "5.5's handler tells no one")
        // the attachment under the marker's uid
        let note = atak.appendingPathComponent("attachments/g4-package-marker/note.txt")
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "An attachment of the package's marker.\n")
        // the file nothing takes, left where it was unzipped
        let readme = datapackage.appendingPathComponent("files/\(Self.packageUID)/readme/readme.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: readme.path))
        // the package kept, with its extracted manifest, and the import logged
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
        let info = try XCTUnwrap(io.env.files.fileInfo(for: package))
        XCTAssertEqual(info.userName, "TESTER")
        XCTAssertEqual(info.userLabel, "fixture")
        let local = try XCTUnwrap(MissionPackageManifest.fromXml(try XCTUnwrap(info.fileMetadata), path: package.path))
        XCTAssertEqual(local.contents.first { $0.manifestUid.hasSuffix(".kml") }?
            .parameters[MissionPackageContent.parameterLocalPath], kml.path)
        XCTAssertEqual(io.env.files.log().first?.description, "Data Package imported from SD card: \(package.path)")
    }

    @MainActor
    func testARelaunchDoesntExtractAgainAndADeletedPackageLeavesTheStore() async throws {
        let (_, resolvers, io, _, extracted) = try await chain()
        let src = try copyFixture("mission-package.zip", to: "in/fixture.zip")
        _ = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        try await waitFor("the extraction") { extracted.list.count == 1 }
        io.disableFileWatching()

        // the next launch's watcher: the store knows it
        let again = Extracted()
        let relaunched = MissionPackageFileIO(env: io.env, registry: resolvers.registry) { "TESTER" }
        relaunched.extracted = { zip, ok in again.add(zip.lastPathComponent, ok) }
        relaunched.enableFileWatching()
        defer { relaunched.disableFileWatching() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(again.list, [], "a package the store knows isn't extracted again")

        // deleted while watched: it leaves the store
        let package = datapackage.appendingPathComponent("fixture.zip")
        try FileManager.default.removeItem(at: package)
        try await waitFor("the store to drop it", timeout: 5) { io.env.files.fileInfo(for: package) == nil }

        // dropped in by hand: extracted once it has settled
        _ = try copyFixture("mission-package.zip", to: "atak/tools/datapackage/dropped.zip")
        try await waitFor("the dropped package", timeout: 10) { again.list == ["dropped.zip true"] }
    }

    @MainActor
    func testOnReceiveDeleteDeletesThePackageOnceExtracted() async throws {
        let (_, resolvers, io, items, extracted) = try await chain()
        defer { io.disableFileWatching() }
        let w = ZipFileWriter()
        try w.add("MANIFEST/manifest.xml", Data("""
            <MissionPackageManifest version="2"><Configuration>
            <Parameter name="uid" value="del-1"/><Parameter name="name" value="deleted"/>
            <Parameter name="onReceiveDelete" value="true"/></Configuration><Contents>
            <Content zipEntry="m/m.cot"/></Contents></MissionPackageManifest>
            """.utf8))
        try w.add("m/m.cot", try Data(contentsOf: Self.fixtures.appendingPathComponent("cot-marker.cot")))
        let src = dir.appendingPathComponent("in/deleted.dpk")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try w.archive().write(to: src)
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        try await waitFor("the extraction") { extracted.list == ["deleted.dpk true"] }
        XCTAssertNotNil(items.markers["g4-cot-file-marker"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: datapackage.appendingPathComponent("deleted.dpk").path))
        XCTAssertTrue(io.env.files.log().isEmpty, "only a kept package is logged")
    }

    func testIsInsideResolvesDotDotAndComparesWholeComponents() {
        let base = URL(fileURLWithPath: "/a/b", isDirectory: true)
        XCTAssertTrue(MissionPackageExtractor.isInside(base.appendingPathComponent("c.shp"), base))
        XCTAssertTrue(MissionPackageExtractor.isInside(base.appendingPathComponent("x/y.shp"), base))
        XCTAssertTrue(MissionPackageExtractor.isInside(base.appendingPathComponent("x/../c.shp"), base))
        XCTAssertTrue(MissionPackageExtractor.isInside(base.appendingPathComponent("/c.shp"), base),
                      "a leading slash is appended, not absolute")
        XCTAssertFalse(MissionPackageExtractor.isInside(base.appendingPathComponent("../c.shp"), base))
        XCTAssertFalse(MissionPackageExtractor.isInside(base.appendingPathComponent("x/../../c.shp"), base))
        XCTAssertFalse(MissionPackageExtractor.isInside(URL(fileURLWithPath: "/a/bc/c.shp"), base),
                       "compared by whole component")
        XCTAssertFalse(MissionPackageExtractor.isInside(base, base), "a directory isn't inside itself")
        XCTAssertFalse(MissionPackageExtractor.isInside(base.appendingPathComponent("."), base))
    }

    @MainActor
    func testAShapefilePartThatClimbsOutIsRefusedAndTheRestImports() async throws {
        let (_, resolvers, io, _, extracted) = try await chain()
        defer { io.disableFileWatching() }
        let w = ZipFileWriter()
        try w.add("shp/ok.shp", Data([0, 0, 0x27, 0x0A]))
        try w.add("shp/ok.dbf", Data([1]))
        try w.add("shp/evil.dbf", Data([2]))
        try w.add("../../escape.shp", Data([0, 0, 0x27, 0x0A]))
        try w.add("MANIFEST/manifest.xml", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <MissionPackageManifest version="2">
               <Configuration>
                  <Parameter name="uid" value="363-climb"/>
                  <Parameter name="name" value="climb"/>
               </Configuration>
               <Contents>
                  <Content ignore="false" zipEntry="shp/ok.shp"/>
                  <Content ignore="true" zipEntry="shp/ok.dbf">
                     <Parameter name="refContent" value="shp/ok.shp"/>
                     <Parameter name="name" value="ok.dbf"/>
                  </Content>
                  <Content ignore="true" zipEntry="shp/evil.dbf">
                     <Parameter name="refContent" value="shp/ok.shp"/>
                     <Parameter name="name" value="../../../../escaped.dbf"/>
                  </Content>
                  <Content ignore="false" zipEntry="../../escape.shp"/>
               </Contents>
            </MissionPackageManifest>
            """.utf8))
        let src = dir.appendingPathComponent("in/climb.zip")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try w.archive().write(to: src)
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        try await waitFor("the extraction") { extracted.list == ["climb.zip true"] }
        for name in ["ok.shp", "ok.dbf"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: overlays.appendingPathComponent(name).path), name)
        }
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
        for case let file as URL in files {
            XCTAssertNotEqual(file.lastPathComponent, "escaped.dbf")
            XCTAssertNotEqual(file.lastPathComponent, "escape.shp")
        }
    }

    @MainActor
    func testAPlainZipIsRewrittenAsAPackageThenExtracted() async throws {
        let (engine, resolvers, io, items, extracted) = try await chain()
        defer { io.disableFileWatching() }
        let src = try copyFixture("plain-package.zip", to: "in/plain.zip")
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        try await waitFor("the extraction") { extracted.list == ["plain.zip true"] }
        let package = datapackage.appendingPathComponent("plain.zip")
        let manifest = try XCTUnwrap(MissionPackageExtractorFactory.manifest(package), "rewritten in place")
        XCTAssertEqual(manifest.name, "plain.zip", "named after the zip's whole file name")
        XCTAssertEqual(Set(manifest.contents.map(\.manifestUid)), ["plain/overlay-line.kml", "plain/plain-marker.cot"])
        XCTAssertEqual(manifest.contents.first { $0.isCoT }?.parameters[MissionPackageContent.parameterUID],
                       "g4-plain-marker")
        XCTAssertEqual(ImportResolver.zipArchive(package)?.entries.last?.name, "MANIFEST/manifest.xml")
        XCTAssertNotNil(items.markers["g4-plain-marker"])
        let kml = overlays.appendingPathComponent("overlay-line.kml")
        try await waitFor("the KML's import") { engine.imported.contains { $0.path == kml.path } }
    }

    @MainActor
    func testAFailedExtractionSaysSo() async throws {
        let (_, _, io, _, _) = try await chain()
        defer { io.disableFileWatching() }
        let said = Extracted()
        io.alert = { title, message in said.add("\(title): \(message)", true) }
        io.toast = { text in said.add(text, true) }
        // a package gone by the time the task runs: a toast
        let gone = datapackage.appendingPathComponent("gone.zip")
        ExtractMissionPackageTask(gone, io: io).run()
        // a plain zip that can't be rewritten (incoming/ can't be made): the alert
        let incoming = datapackage.appendingPathComponent("incoming")
        try FileManager.default.removeItem(at: incoming)
        try Data().write(to: incoming)
        let plain = try copyFixture("plain-package.zip", to: "atak/tools/datapackage/plain.zip")
        ExtractMissionPackageTask(plain, io: io).run()
        XCTAssertEqual(said.list, ["Failed to extract Data Package: \(gone.path) true",
                                   "Failed to process Data Package: Failed to extract Data Package true"])
    }
}

private final class Extracted: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var list: [String] { lock.withLock { items } }
    func add(_ name: String, _ ok: Bool) { lock.withLock { items.append("\(name) \(ok)") } }
}
