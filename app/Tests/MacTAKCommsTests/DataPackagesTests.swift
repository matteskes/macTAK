// The Data Packages list (G4.5c2): 5.5's MissionPackageMapOverlay, its
// tasks and MissionPackageExportMarshal, without the dialogs.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class DataPackagesTests: XCTestCase {
    private var dir: URL!
    private var kept: [AnyObject] = []

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("dps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        kept = []
        try? FileManager.default.removeItem(at: dir)
    }

    private let here = CotPoint(lat: 37.795, lon: -122.445)

    private func write(_ text: String, to path: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func markerXml(_ uid: String, _ callsign: String) -> String {
        let now = Date()
        var detail = CotDetail("detail")
        var contact = CotDetail("contact")
        contact["callsign"] = callsign
        detail.add(contact)
        detail.add(CotDetail("archive"))
        return CotEvent(uid: uid, type: "a-f-G", time: now, stale: now.addingTimeInterval(3600), how: "h-g-i-g-o",
                        point: here, detail: detail).xml()
    }

    /// A list over one app's map and file store, with a marker on the map.
    private func list() throws -> (DataPackages, MapItems, PackageEvents) {
        let atak = dir.appendingPathComponent("atak")
        try FileManager.default.createDirectory(at: atak, withIntermediateDirectories: true)
        let manager = ImporterManager()
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        let files = try FileInfoStore(url: atak.appendingPathComponent("fileinfodb.sqlite"))
        resolvers.missionPackageFiles = files
        let env = MissionPackageEnvironment(atakRoot: atak, resolvers: resolvers, files: files)
        // the watcher's folder, which the app has
        try FileManager.default.createDirectory(at: env.missionPackageDir, withIntermediateDirectories: true)
        let items = MapItems(me: .testing(MemorySettings()))
        env.importCot = { xml in onMain { items.importPackaged(xml) } }
        env.hasMapItem = { uid in onMain { items.hasItem(uid) } }
        env.exportCot = { uid in onMain { items.packageEvent(uid, style: .atak) } }
        env.describeMapItem = { uid in onMain { items.packageDescription(uid) } }
        env.routePoints = { uid in onMain { items.routePointCount(uid) } }
        env.routePointUIDs = { uid in onMain { items.routePointUIDs(uid) } }
        let io = MissionPackageFileIO(env: env, registry: resolvers.registry) { "TESTER" }
        let packages = DataPackages(io: io)
        let events = PackageEvents()
        packages.postNotice = { _, text in events.add("notify: " + text) }
        packages.toast = { events.add("toast: " + $0) }
        packages.taskFailed = { events.add("failed: " + $0) }
        packages.removeMapItem = { uid in events.add("removed: " + uid) }
        XCTAssertEqual(items.importPackaged(markerXml("dp-marker", "DP MARKER")), .success)
        kept += [manager, items, io, packages]
        return (packages, items, events)
    }

    /// Builds a package and waits until the list has it.
    private func build(_ packages: DataPackages, _ name: String, _ export: DataPackageExport,
                       attachments: Bool = false) async throws -> String {
        var shown = false
        packages.showList = { _ in shown = true }
        XCTAssertNil(packages.build(name: name, export: export, includeAttachments: attachments))
        try await waitFor("the build") { shown }
        return try XCTUnwrap(packages.packages.first { $0.manifest.name == name }?.manifest.uid)
    }

    private func saved(_ packages: DataPackages, _ uid: String) async throws {
        let done = expectation(description: "saved")
        packages.save(uid) { ok in
            XCTAssertTrue(ok)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 10)
    }

    // MARK: - the export flow

    // MissionPackageMapOverlay.toast: START (62222) to END (62226), then START again
    func testTheToastsTakeTheirFiveIdsInTurn() throws {
        let (packages, _, _) = try list()
        var ids: [String] = []
        packages.postNotice = { id, _ in ids.append(id) }
        for _ in 0..<7 { packages.notify("a notice") }
        XCTAssertEqual(ids, ["62222", "62223", "62224", "62225", "62226", "62222", "62223"])
    }

    func testANewPackageIsBuiltSavedAndListed() async throws {
        let (packages, _, events) = try list()
        let photo = try write("a photo", to: "atak/attachments/dp-marker/photo.txt")
        XCTAssertEqual(packages.newPackageName(), "DP-TESTER")
        let uid = try await build(packages, "DP-TESTER", DataPackageExport(uids: ["dp-marker"]), attachments: true)
        let group = try XCTUnwrap(packages.group(uid))
        XCTAssertFalse(group.isModified)
        XCTAssertEqual(group.manifest.mapItems.count, 1)
        XCTAssertEqual(group.manifest.files.map { $0.parameters[MissionPackageContent.parameterLocalPath] },
                       [photo.standardizedFileURL.path], "the marker's attachment went with it")
        XCTAssertEqual(packages.newPackageName(), "DP-TESTER-1", "getUniqueName against the saved one")

        XCTAssertEqual(packages.build(name: "  ", export: DataPackageExport(uids: ["dp-marker"]),
                                      includeAttachments: false), "Data Package name cannot be blank.")
        XCTAssertEqual(packages.build(name: "DP-TESTER", export: DataPackageExport(uids: ["dp-marker"]),
                                      includeAttachments: false), "Data Package DP-TESTER already exists.")
        XCTAssertEqual(DataPackages.filteredName("a/b:c?" + String(repeating: "x", count: 80)).count, 64)
        XCTAssertFalse(DataPackages.filteredName("a/b").contains("/"))
        XCTAssertEqual(events.list, [])
    }

    func testAnExistingPackageTakesTheItemsWithAttachmentsAndIsSaved() async throws {
        let (packages, _, _) = try list()
        let file = try write("<kml/>", to: "elsewhere/a.kml")
        let uid = try await build(packages, "first", DataPackageExport(paths: [file.path]))
        let photo = try write("a photo", to: "atak/attachments/dp-marker/photo.txt")
        XCTAssertEqual(packages.existingPackages().map(\.name), ["first"])
        XCTAssertEqual(packages.existingPackages().first?.items, "0 Map Items, 1 Files")

        var shown = false
        packages.showList = { _ in shown = true }
        packages.update(uid, export: DataPackageExport(uids: ["dp-marker"]), save: true, display: true)
        try await waitFor("the update's save") { shown }
        let group = try XCTUnwrap(packages.group(uid))
        XCTAssertFalse(group.isModified, "saved")
        XCTAssertEqual(group.manifest.files.count, 2, "Update always takes the attachments")
        XCTAssertTrue(group.manifest.files.contains {
            $0.parameters[MissionPackageContent.parameterLocalPath] == photo.standardizedFileURL.path
        })
    }

    func testAPackagesOwnSelectAddsWithoutSaving() async throws {
        let (packages, _, events) = try list()
        let uid = try await build(packages, "own", DataPackageExport(uids: ["dp-marker"]))
        let file = try write("<kml/>", to: "elsewhere/b.kml")
        packages.update(uid, export: DataPackageExport(paths: [file.path]), save: false, display: false)
        XCTAssertTrue(try XCTUnwrap(packages.group(uid)).isModified)
        XCTAssertTrue(packages.hasOutstandingChanges)
        packages.refresh()
        XCTAssertTrue(try XCTUnwrap(packages.group(uid)).isModified, "refreshImpl keeps a modified package")

        packages.update("no-such", export: DataPackageExport(uids: ["dp-marker"]), save: true, display: true)
        XCTAssertEqual(events.list, ["notify: Failed to update Data Package"])
    }

    // MARK: - the list's rows

    func testSavingRebasesSoThePackageIsNoLongerModified() async throws {
        let (packages, _, _) = try list()
        let uid = try await build(packages, "rebase", DataPackageExport(uids: ["dp-marker"]))
        let file = try write("<kml/>", to: "elsewhere/c.kml")
        packages.addFiles(uid, autoImport: false, [file.path])
        XCTAssertTrue(try XCTUnwrap(packages.group(uid)).isModified)
        try await saved(packages, uid)
        XCTAssertFalse(try XCTUnwrap(packages.group(uid)).isModified)
        packages.refresh()
        XCTAssertEqual(packages.group(uid)?.manifest.files.count, 1, "the saved file lists the added file")
    }

    func testAddingRefusesThePackageItselfAndAFileItHas() async throws {
        let (packages, _, events) = try list()
        let file = try write("<kml/>", to: "elsewhere/d.kml")
        let uid = try await build(packages, "refuse", DataPackageExport(paths: [file.path]))
        let path = try XCTUnwrap(packages.group(uid)).manifest.path
        packages.addFiles(uid, autoImport: false, [path, file.path])
        XCTAssertEqual(events.list, ["notify: Cannot add Data Package to itself: refuse.zip",
                                     "toast: Data Package already contains file with name: d.kml"])
        XCTAssertFalse(try XCTUnwrap(packages.group(uid)).isModified)
    }

    func testRemovingAnItemChangesThePackageOnlyUnlessAskedToRemoveItsContent() async throws {
        let (packages, _, events) = try list()
        let file = try write("<kml/>", to: "elsewhere/e.kml")
        let uid = try await build(packages, "remove", DataPackageExport(uids: ["dp-marker"], paths: [file.path]))
        let group = try XCTUnwrap(packages.group(uid))
        let marker = try XCTUnwrap(group.manifest.mapItems.first).manifestUid
        let kml = try XCTUnwrap(group.manifest.files.first).manifestUid

        packages.remove(uid, manifestUid: marker, fromPackage: true, fromMap: false)
        XCTAssertEqual(events.list, ["notify: Removing item from package…"])
        XCTAssertTrue(try XCTUnwrap(packages.group(uid)).isModified)
        packages.remove(uid, manifestUid: kml, fromPackage: false, fromMap: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the file left the device")
        XCTAssertEqual(packages.group(uid)?.manifest.files.count, 1, "but not the package")
        XCTAssertEqual(packages.removeMessage(uid, title: "e.kml"), "Remove 'e.kml' from Data Package: remove?")
    }

    func testLeaveContentsDeletesThePackageAndRemoveContentsItsItemsToo() async throws {
        let (packages, _, events) = try list()
        let file = try write("<kml/>", to: "elsewhere/f.kml")
        let leave = try await build(packages, "leave", DataPackageExport(uids: ["dp-marker"], paths: [file.path]))
        let leavePath = try XCTUnwrap(packages.group(leave)).manifest.path
        let unzipped = packages.env.filesDir.appendingPathComponent(leave)
        try FileManager.default.createDirectory(at: unzipped, withIntermediateDirectories: true)
        packages.deleteLeavingContents(leave)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leavePath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: unzipped.path), "files/<uid> goes")
        XCTAssertNil(packages.group(leave))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "its contents stay")
        XCTAssertEqual(events.list, ["notify: Deleting Data Package…"])

        let remove = try await build(packages, "remove all", DataPackageExport(uids: ["dp-marker"], paths: [file.path]))
        packages.deleteWithContents(remove)
        XCTAssertNil(packages.group(remove))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(events.list.contains("removed: dp-marker"))
    }

    func testExtractWritesAMissingFileBackAndAMapItemOntoTheMap() async throws {
        let (packages, items, _) = try list()
        let file = try write("<kml/>", to: "elsewhere/g.kml")
        let uid = try await build(packages, "extract", DataPackageExport(uids: ["dp-marker"], paths: [file.path]))
        let group = try XCTUnwrap(packages.group(uid))
        try FileManager.default.removeItem(at: file)
        packages.extract(uid, manifestUid: try XCTUnwrap(group.manifest.files.first).manifestUid)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "<kml/>")

        XCTAssertTrue(items.markers.remove(uid: "dp-marker"))
        let marker = try XCTUnwrap(group.manifest.mapItems.first).manifestUid
        let prompt = try XCTUnwrap(packages.extractPrompt(uid, manifestUid: marker, name: "DP MARKER") { _ in "HERE" })
        XCTAssertEqual(prompt.title, "Extract Item")
        XCTAssertTrue(prompt.message.hasPrefix("Extract DP MARKER from package?\n\nCallsign: DP MARKER\nUID: dp-marker"))
        XCTAssertTrue(prompt.message.hasSuffix("Location: HERE\nCoT Type/How: a-f-G / h-g-i-g-o"))
        packages.extract(uid, manifestUid: marker)
        XCTAssertEqual(items.markers["dp-marker"]?.label, "DP MARKER")
    }

    func testTheEditDialogNeedsANameAndMakesAChangedOneUnique() async throws {
        let (packages, _, _) = try list()
        let a = try await build(packages, "alpha", DataPackageExport(uids: ["dp-marker"]))
        _ = try await build(packages, "beta", DataPackageExport(uids: ["dp-marker"]))
        XCTAssertEqual(packages.edit(a, name: " ", remarks: "").error, "Please specify a name for the Package")
        let result = packages.edit(a, name: "beta", remarks: " a note ")
        XCTAssertNil(result.error)
        XCTAssertEqual(result.name, "beta-1")
        let group = try XCTUnwrap(packages.group(a))
        XCTAssertEqual(group.manifest.name, "beta-1")
        XCTAssertEqual(group.manifest.remarks, "a note")
        XCTAssertTrue(group.manifest.path.hasSuffix("/alpha.zip"), "setName: the name only, not the path")
        XCTAssertTrue(group.isModified)
    }

    func testTheTreeListsPackagesWithTheirItemsAndAMissingMapItemByItsCoT() async throws {
        let (packages, items, _) = try list()
        let file = try write("<kml/>", to: "elsewhere/h.kml")
        let uid = try await build(packages, "tree", DataPackageExport(uids: ["dp-marker"], paths: [file.path]))
        XCTAssertTrue(items.markers.remove(uid: "dp-marker"))
        let lists = packages.lists(items: [])
        let listed = try XCTUnwrap(lists.first { $0.uid == uid })
        XCTAssertEqual(listed.title, "tree")
        XCTAssertEqual(listed.userName, "TESTER")
        let marker = try XCTUnwrap(listed.entries.first { !$0.isFile })
        XCTAssertNil(marker.item)
        XCTAssertEqual(marker.title, "DP MARKER", "the callsign in its CoT")
        XCTAssertEqual(marker.point?.lat ?? 0, here.lat, accuracy: 1e-7)
        XCTAssertEqual(marker.iconColor, 0xFFFF_FFFF)
        let kml = try XCTUnwrap(listed.entries.first(where: \.isFile))
        XCTAssertEqual(kml.fileSize, 6)

        let tree = OverlayTree.build([], dataPackages: lists)
        let node = try XCTUnwrap(tree.first { $0.uid == OverlayTree.dataPackagesID })
        XCTAssertEqual(node.title, "Data Packages")
        XCTAssertEqual(node.children?.map(\.title), ["tree"])
        XCTAssertEqual(node.children?.first?.children?.count, 2)

        // hideIfEmpty, unless the Data Package tool opened it (navigateTo, isRootList)
        XCTAssertFalse(OverlayTree.build([]).contains { $0.uid == OverlayTree.dataPackagesID })
        XCTAssertTrue(OverlayTree.build([], showEmptyDataPackages: true).contains { $0.uid == OverlayTree.dataPackagesID })
    }

    func testSizesAndNamesAreShownAs55ShowsThem() {
        XCTAssertEqual(DataPackages.lengthString(512), "512 B")
        XCTAssertEqual(DataPackages.lengthString(1536), "1.5 KB")
        XCTAssertEqual(DataPackages.lengthString(3 * 1024 * 1024), "3.0 MB")
        XCTAssertEqual(DataPackages.lowThreshold, 6_990_507)
        XCTAssertEqual(DataPackages.highThreshold, 13_981_014)
        XCTAssertEqual(DataPackages.abbreviate("averyveryverylongname", limit: 15), "aver...ongname")
        XCTAssertEqual(DataPackages.abbreviate("short", limit: 15), "short")
        XCTAssertEqual(DataPackages.defaultName(callsign: nil), "Data Package")
        XCTAssertEqual(DataPackageExport.merged([DataPackageExport(uids: ["a"], paths: ["/x"]),
                                                 DataPackageExport(uids: ["a", "b"])]),
                       DataPackageExport(uids: ["a", "b"], paths: ["/x"]))
    }
}
