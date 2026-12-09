// G5, #310 part b: 5.5's PreferenceControl.loadSettings, ImportPrefResolver
// and the mesh key file, read at the pin (git -C src show 9f6893d:atak/ATAK/
// app/src/main/java/com/atakmap/app/preferences/PreferenceControl.java,
// .../android/importfiles/sort/ImportPrefResolver.java and
// .../app/preferences/NetworkConnectionPreferenceFragment.java).

import Foundation
import XCTest
@testable import MacTAKComms

/// What a Sendable callback saw, in order.
private final class Seen<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    func add(_ item: T) { lock.withLock { items.append(item) } }
    var all: [T] { lock.withLock { items } }
}

final class PreferenceControlTests: XCTestCase {
    private var dir: URL!
    private var settings: MemorySettings!
    private var control: PreferenceControl!
    private let meshKeys = Seen<String>()
    private let connections = Seen<PreferenceControl.Connection>()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mactak-prefs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        settings = MemorySettings()
        control = PreferenceControl(settings: settings, atakDir: atak)
        let meshKeys = meshKeys, connections = connections
        control.keyHandlers["networkMeshKey"] = { meshKeys.add($0) }
        control.addConnection = { connections.add($0) }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var atak: URL { dir.appendingPathComponent("atak") }

    private static func document(_ blocks: [(String, String)]) -> String {
        "<?xml version='1.0' standalone='yes'?>\n<preferences>\n"
            + blocks.map { "<preference version='1' name='\($0.0)'>\n\($0.1)</preference>\n" }.joined()
            + "</preferences>\n"
    }

    private static func entry(_ key: String, _ className: String, _ value: String) -> String {
        "<entry key='\(key)' class='class java.lang.\(className)'>\(value)</entry>\n"
    }

    private func load(_ text: String, type: PreferenceControl.LoadType = .all) throws -> [String] {
        try control.loadSettings(Data(text.utf8), name: "test.pref", type: type)
    }

    // MARK: - the file

    func testThePreferenceFileKeepsEachEntrysClassValueAndElements() throws {
        let file = try PreferenceFile(data: Data(Self.document([("com.atakmap.app_preferences", """
            <entry key='a' class='class java.lang.String'>  spaced  </entry>
            <entry key='s' class='class java.util.HashSet'><element>x</element><element></element><element>y</element></entry>

            """)]).utf8), name: "t.pref")
        let items = try XCTUnwrap(file.block(named: "com.atakmap.app_preferences")).items
        XCTAssertEqual(items.map(\.key), ["a", "s"])
        XCTAssertEqual(items[0].className, "class java.lang.String")
        XCTAssertEqual(items[0].value, "  spaced  ", "the text as written")
        XCTAssertEqual(items[1].elements, ["x", "y"], "an empty element is skipped")
    }

    // MARK: - loadSettings

    func testEachClassIsStoredAsMacTAKKeepsIt() throws {
        let loaded = try load(Self.document([("com.atakmap.app_preferences",
            Self.entry("locationCallsign", "String", "ALPHA \\u0026 \\u0027B\\u0027")
            + Self.entry("displayGrid", "Boolean", "TRUE")
            + Self.entry("ttl", "Integer", "7")
            + Self.entry("scale", "Float", "1.5f")
            + Self.entry("since", "Long", "1700000000000")
            + "<entry key='set' class='class java.util.HashSet'><element>b</element><element>a</element><element>b</element></entry>\n"
            + Self.entry("ignored", "Double", "1.0"))]))
        XCTAssertEqual(loaded, ["locationCallsign", "displayGrid", "ttl", "scale", "since", "set"],
                       "a class 5.5 doesn't store is skipped")
        XCTAssertEqual(settings.string(forKey: "locationCallsign"), "ALPHA & 'B'", "decoded")
        XCTAssertEqual(settings.string(forKey: "displayGrid"), "true")
        XCTAssertEqual(settings.string(forKey: "ttl"), "7")
        XCTAssertEqual(settings.string(forKey: "scale"), "1.5")
        XCTAssertEqual(settings.string(forKey: "since"), "1700000000000")
        XCTAssertEqual(control.string(forKey: "ignored"), nil)
    }

    func testOtherGroupsAreKeptUnderTheirNameAndCivIsTheDefault() throws {
        _ = try load(Self.document([
            ("com.atakmap.civ_preferences", Self.entry("locationTeam", "String", "Cyan")),
            ("plugin_x", Self.entry("mode", "String", "on")),
        ]))
        XCTAssertEqual(settings.string(forKey: "locationTeam"), "Cyan")
        XCTAssertEqual(settings.string(forKey: "plugin_x/mode"), "on")
        XCTAssertNil(settings.string(forKey: "mode"))
    }

    func testTheMeshKeyGoesToItsHandlerAndPasswordsAreNotStored() throws {
        let key = MeshKeyTests.generated()
        let loaded = try load(Self.document([("com.atakmap.app_preferences",
            Self.entry("networkMeshKey", "String", key)
            + Self.entry("clientPassword", "String", "secret")
            + Self.entry("caPassword", "String", "secret"))]))
        XCTAssertEqual(loaded, ["networkMeshKey", "clientPassword", "caPassword"], "all returned as loaded")
        XCTAssertEqual(meshKeys.all, [key])
        XCTAssertNil(settings.string(forKey: "networkMeshKey"), "the key is the Keychain's")
        XCTAssertNil(settings.string(forKey: "clientPassword"))
        XCTAssertNil(settings.string(forKey: "caPassword"))
    }

    func testAWriteOncePreferenceAlreadySetIsKept() throws {
        settings.set("first", forKey: "exclusiveConnection")
        let loaded = try load(Self.document([("com.atakmap.app_preferences",
            Self.entry("exclusiveConnection", "String", "second"))]))
        XCTAssertEqual(settings.string(forKey: "exclusiveConnection"), "first")
        XCTAssertEqual(loaded, [])
    }

    func testABadValueStopsTheLoadWithTheEntriesBeforeItStored() throws {
        let text = Self.document([
            ("com.atakmap.app_preferences",
             Self.entry("before", "String", "kept") + Self.entry("n", "Integer", "seven")
                + Self.entry("after", "String", "never")),
            ("cot_streams", Self.entry("count", "String", "1") + Self.entry("connectString0", "String", "h:8089:ssl")),
        ])
        XCTAssertThrowsError(try load(text))
        XCTAssertEqual(settings.string(forKey: "before"), "kept")
        XCTAssertNil(settings.string(forKey: "after"))
        XCTAssertTrue(connections.all.isEmpty, "nothing after the bad entry, the connections included")
    }

    func testConnectionsComeByCountAndIndexWithTheFilesDefaultCertificates() throws {
        let streams = Self.entry("count", "String", "2")
            + Self.entry("connectString0", "String", "a.example:8089:ssl")
            + Self.entry("description0", "String", "A") + Self.entry("enabled0", "String", "TRUE")
            + Self.entry("connectString1", "String", "b.example:8089:ssl")
            + Self.entry("caLocation1", "String", "cert/own.p12") + Self.entry("expiration1", "String", "42")
            + Self.entry("enrollUseTrust1", "String", "true")
        _ = try load(Self.document([
            ("cot_streams", streams),
            ("cot_inputs", Self.entry("count", "String", "0")),
            ("com.atakmap.app_preferences",
             Self.entry("caLocation", "String", "cert/truststore.p12") + Self.entry("caPassword", "String", "pw")),
        ]))
        let all = connections.all
        XCTAssertEqual(all.map(\.connectString), ["a.example:8089:ssl", "b.example:8089:ssl"])
        XCTAssertEqual(all[0].group, "cot_streams")
        XCTAssertEqual(all[0].description, "A")
        XCTAssertTrue(all[0].enabled)
        XCTAssertEqual(all[0].caLocation, "cert/truststore.p12", "the file's default")
        XCTAssertEqual(all[0].caPassword, "pw")
        XCTAssertEqual(all[0].expiration, -1)
        XCTAssertNil(all[0].enrollUseTrust)
        XCTAssertEqual(all[1].caLocation, "cert/own.p12", "its own wins")
        XCTAssertNil(all[1].caPassword)
        XCTAssertEqual(all[1].expiration, 42)
        XCTAssertEqual(all[1].enrollUseTrust, true)
    }

    func testTheLoadTypeChoosesConnectionsOrTheRest() throws {
        let text = Self.document([
            ("cot_streams", Self.entry("count", "String", "1") + Self.entry("connectString0", "String", "h:8089:ssl")),
            ("com.atakmap.app_preferences", Self.entry("locationCallsign", "String", "B")),
        ])
        XCTAssertEqual(try load(text, type: .connections), [])
        XCTAssertNil(settings.string(forKey: "locationCallsign"))
        XCTAssertEqual(connections.all.count, 1)
        XCTAssertEqual(try load(text, type: .other), ["locationCallsign"])
        XCTAssertEqual(connections.all.count, 1, "no connection the second time")
    }

    func testLoadingPostsPreferencesLoaded() throws {
        let posted = expectation(forNotification: PreferenceControl.preferencesLoaded, object: control)
        _ = try load(Self.document([("com.atakmap.app_preferences", "")]))
        wait(for: [posted], timeout: 1)
    }

    func testJavasNumberAndBooleanRules() {
        XCTAssertEqual(PreferenceControl.javaFloat(" 2.5d "), 2.5)
        XCTAssertNil(PreferenceControl.javaFloat("x"))
        XCTAssertTrue(PreferenceControl.javaBoolean("tRuE"))
        XCTAssertFalse(PreferenceControl.javaBoolean("yes"))
        XCTAssertFalse(PreferenceControl.javaBoolean(nil))
        XCTAssertTrue(PreferenceControl.isSetClass("class java.util.TreeSet"))
        XCTAssertFalse(PreferenceControl.isSetClass("class java.util.ArrayList"))
    }

    // MARK: - ImportPrefResolver

    private func resolver(action: String?, prompt: ImportPrefResolver.Prompt? = nil) -> ImportPrefResolver {
        ImportPrefResolver(displayName: "Preference File", control: control, action: { action }, prompt: prompt)
    }

    @discardableResult
    private func file(_ name: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent("incoming").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private static let secretKey = MeshKeyTests.generated()
    private static let withSecrets = document([
        ("com.atakmap.app_preferences",
         entry("locationCallsign", "String", "PREF-1") + entry("networkMeshKey", "String", secretKey)
            + entry("caPassword", "String", "pw")),
        ("cot_streams",
         entry("count", "String", "1") + entry("connectString0", "String", "h:8089:ssl")
            + entry("caLocation0", "String", "cert/t.p12") + entry("clientPassword0", "String", "pw")),
        ("plugin_x", entry("networkMeshKey", "String", "left alone")),
    ])

    /// One import as ImportFileTask runs it: match, sort, finalize.
    private func importFile(_ url: URL, with r: ImportPrefResolver) -> URL? {
        guard r.match(url), r.beginImport(url, flags: []) else { return nil }
        r.finalizeImport()
        return control.directory.appendingPathComponent(url.lastPathComponent)
    }

    func testItMatchesAPrefWithPreferencesInItsFirst8192Characters() throws {
        let r = resolver(action: "ALLOW")
        XCTAssertTrue(r.match(try file("a.pref", Self.withSecrets)))
        XCTAssertFalse(r.match(try file("b.xml", Self.withSecrets)), "only .pref")
        XCTAssertFalse(r.match(try file("c.pref", "<preferences></preferences>")), "no entry")
        let late = "<!--" + String(repeating: " ", count: 8192) + "-->" + Self.withSecrets
        XCTAssertFalse(r.match(try file("d.pref", late)), "past the first 8192 characters")
    }

    func testAllowLoadsTheCopyAndScrubsItsSecrets() throws {
        let src = try file("site.pref", Self.withSecrets)
        let dst = try XCTUnwrap(importFile(src, with: resolver(action: nil)), "ALLOW by default")
        XCTAssertEqual(settings.string(forKey: "locationCallsign"), "PREF-1")
        XCTAssertEqual(meshKeys.all, [Self.secretKey])
        XCTAssertEqual(connections.all.count, 1)
        let scrubbed = try String(contentsOf: dst, encoding: .utf8)
        XCTAssertTrue(scrubbed.contains("locationCallsign"))
        XCTAssertTrue(scrubbed.contains("connectString0"))
        for key in [Self.secretKey, "caPassword", "caLocation0", "clientPassword0"] {
            XCTAssertFalse(scrubbed.contains(key), "\(key) scrubbed")
        }
        XCTAssertTrue(scrubbed.contains("left alone"), "another block's entry stays")
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path), "the source is copied, not moved")
    }

    func testDenyLoadsNothingButStillScrubs() throws {
        let dst = try XCTUnwrap(importFile(try file("site.pref", Self.withSecrets), with: resolver(action: "DENY")))
        XCTAssertNil(settings.string(forKey: "locationCallsign"))
        XCTAssertTrue(meshKeys.all.isEmpty)
        XCTAssertTrue(connections.all.isEmpty)
        XCTAssertFalse(try String(contentsOf: dst, encoding: .utf8).contains("caPassword"))
    }

    func testPromptLoadsConnectionsAtOnceAndTheRestOnYes() throws {
        let asked = Seen<String>()
        let answers = Seen<@Sendable (Bool) -> Void>()
        let r = resolver(action: "PROMPT") { name, answer in
            asked.add(name)
            answers.add(answer)
        }
        _ = try XCTUnwrap(importFile(try file("site.pref", Self.withSecrets), with: r))
        XCTAssertEqual(asked.all, ["site.pref"])
        XCTAssertEqual(connections.all.count, 1, "the connections before the question")
        XCTAssertNil(settings.string(forKey: "locationCallsign"))
        try XCTUnwrap(answers.all.first)(true)
        XCTAssertEqual(settings.string(forKey: "locationCallsign"), "PREF-1", "loaded from the unscrubbed copy")
        XCTAssertEqual(meshKeys.all.count, 1)
    }

    func testPromptAnsweredNoLoadsOnlyTheConnections() throws {
        let r = resolver(action: "PROMPT") { _, answer in answer(false) }
        _ = try XCTUnwrap(importFile(try file("site.pref", Self.withSecrets), with: r))
        XCTAssertEqual(connections.all.count, 1)
        XCTAssertNil(settings.string(forKey: "locationCallsign"))
        XCTAssertTrue(meshKeys.all.isEmpty)
    }

    func testAnEnterprisePrefIsOfferedEvenWhenDenied() throws {
        let asked = Seen<String>()
        let r = resolver(action: "DENY") { name, _ in asked.add(name) }
        _ = try XCTUnwrap(importFile(try file("enterprise.pref", Self.withSecrets), with: r))
        XCTAssertEqual(asked.all, ["enterprise.pref"])
    }

    func testTheScrubRefusesADoctype() throws {
        let url = try file("x.pref", "<!DOCTYPE p [<!ENTITY e SYSTEM 'file:///etc/passwd'>]>" + Self.withSecrets)
        XCTAssertThrowsError(try ImportPrefResolver.scrub(url))
    }

    @MainActor
    func testTheResolverIsListedOnlyWithAPreferenceControl() {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        XCTAssertFalse(resolvers.kernelSorters().contains { $0 is ImportPrefResolver })
        resolvers.preferenceControl = control
        let sorters = resolvers.kernelSorters()
        let at = sorters.firstIndex { $0 is ImportPrefResolver }
        XCTAssertNotNil(at)
        XCTAssertEqual(at.map { sorters[$0].displayableName }, "Preference File")
        XCTAssertTrue(at.map { sorters[$0 + 1] is ImportSHPResolver } ?? false, "before SHP, as 5.5")
    }

    // MARK: - the mesh key file

    func testAGeneratedKeyFileLoadsItsKey() throws {
        let key = try MeshKeyFile.generateKey()
        XCTAssertEqual(key.count, 64)
        XCTAssertNotNil(MeshKey.keys(from: key))
        let saved = MeshKeyFile.save(MeshKeyFile.document(key: key), name: " team key ", in: control.directory)
        guard case let .saved(file) = saved else { return XCTFail("\(saved)") }
        XCTAssertEqual(file.lastPathComponent, "team key.pref", "trimmed, spaces kept")
        XCTAssertTrue(resolver(action: "ALLOW").match(file), "the file is a .pref 5.5 imports")
        XCTAssertTrue(MeshKeyFile.readKey(file, with: control))
        XCTAssertEqual(meshKeys.all, [key])
    }

    func testABadKeyFileNameIsRefused() {
        XCTAssertEqual(MeshKeyFile.save("x", name: "../escape", in: control.directory), .badName)
        XCTAssertEqual(MeshKeyFile.save("x", name: "a/b", in: control.directory), .badName)
    }

    func testAFileWithNoKeyLoadsNoKey() throws {
        let url = try file("other.pref", Self.document([("com.atakmap.app_preferences",
            Self.entry("locationCallsign", "String", "C"))]))
        XCTAssertFalse(MeshKeyFile.readKey(url, with: control))
        XCTAssertFalse(MeshKeyFile.readKey(dir.appendingPathComponent("missing.pref"), with: control))
        XCTAssertEqual(settings.string(forKey: "locationCallsign"), "C", "the rest of it still loads, as 5.5")
    }
}

/// A loaded .pref's stream reaching the servers, and a package's
/// preferences, through ServerConnections.
@MainActor
final class PreferenceServerTests: XCTestCase {
    private var keychain: TemporaryKeychain?
    private var dir: URL!

    override func setUp() async throws {
        keychain = try TemporaryKeychain()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mactak-prefsrv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        keychain?.delete()
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeConnections(_ settings: MemorySettings) throws -> ServerConnections {
        ServerConnections(settings: settings, identities: try XCTUnwrap(keychain).store, me: .testing(settings))
    }

    private func stream(_ connect: String, description: String?, enabled: Bool = false) -> PreferenceControl.Connection {
        PreferenceControl.Connection(group: "cot_streams", connectString: connect, description: description,
                                     enabled: enabled, useAuth: true, compress: false, cacheCreds: "Cache credentials",
                                     caPassword: nil, clientPassword: nil, caLocation: nil, certificateLocation: nil,
                                     enrollForCertificateWithTrust: true, enrollUseTrust: nil, expiration: -1)
    }

    func testAStreamAddsAServerOrUpdatesTheOneAtItsAddress() throws {
        let connections = try makeConnections(MemorySettings())
        connections.addStream(stream("tak.example:8089:ssl", description: "first"), certificates: nil)
        XCTAssertEqual(connections.servers.count, 1)
        let id = try XCTUnwrap(connections.servers.first?.id)
        XCTAssertEqual(connections.servers.first?.description, "first")
        XCTAssertEqual(connections.servers.first?.useAuth, true)
        XCTAssertEqual(connections.servers.first?.enrollForCertificate, true)

        connections.addStream(stream("tak.example:8089:ssl", description: "second"), certificates: nil)
        XCTAssertEqual(connections.servers.map(\.id), [id], "the same address is the same server")
        XCTAssertEqual(connections.servers.first?.description, "second")

        connections.addStream(stream("nonsense", description: "bad"), certificates: nil)
        XCTAssertEqual(connections.servers.count, 1, "no server without a connect string")
    }

    func testAStreamsCertificatesComeFromTheCertDirectoryByName() throws {
        let pki = try TestPKI.make(clients: ["a"])
        defer { pki.remove() }
        let credentials = try pki.credentials("a")
        let certs = dir.appendingPathComponent("cert")
        try FileManager.default.createDirectory(at: certs, withIntermediateDirectories: true)
        try credentials.ca.write(to: certs.appendingPathComponent("truststore.p12"))
        try credentials.identity.write(to: certs.appendingPathComponent("a.p12"))
        var c = stream("tak.example:8089:ssl", description: "pki")
        c.caLocation = "/sdcard/atak/cert/truststore.p12"
        c.caPassword = TestPKI.password
        c.certificateLocation = "cert/a.p12"
        c.clientPassword = TestPKI.password
        let connections = try makeConnections(MemorySettings())
        connections.addStream(c, certificates: certs)
        XCTAssertNotNil(connections.servers.first?.truststore)
        XCTAssertNotNil(connections.servers.first?.identity)

        var noPassword = stream("other.example:8089:ssl", description: "none")
        noPassword.caLocation = "cert/truststore.p12"
        connections.addStream(noPassword, certificates: certs)
        XCTAssertNil(connections.servers.last?.truststore, "no password, no certificate")
    }

    func testAPackagesPreferencesLoadAndItsKeyEncryptsTheMesh() throws {
        let settings = MemorySettings()
        let connections = try makeConnections(settings)
        let control = PreferenceControl(settings: settings, atakDir: dir)
        control.keyHandlers["networkMeshKey"] = { [weak connections] value in
            MainActor.assumeIsolated { try? connections?.setMeshKey(value) }
        }
        connections.preferences = control
        let key = MeshKeyTests.generated()
        var zip = ZipWriter()
        zip.add("MANIFEST/manifest.xml", "<MissionPackageManifest version='2'/>")
        zip.add("prefs/site.pref", ImportParsingTests.pref(streams: [[
            "connectString": "127.0.0.1:8087:tcp", "description": "plain", "enabled": "false",
        ]], app: [
            "networkMeshKey": key, "displayRed": "true",
        ]))
        let package = dir.appendingPathComponent("site.zip")
        try zip.archive().write(to: package)
        XCTAssertFalse(connections.hasMeshKey)
        _ = try connections.importPackage(at: package)
        XCTAssertTrue(connections.hasMeshKey)
        XCTAssertEqual(try XCTUnwrap(keychain).store.meshKey(), key)
        XCTAssertEqual(settings.string(forKey: "displayRed"), "true")
    }
}
