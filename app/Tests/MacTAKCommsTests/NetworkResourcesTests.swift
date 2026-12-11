// G4.1d: ATAK 5.5's remote import — KML Link and HTTP URL — against a
// local HTTP server:
//
// - import_links.xml as Simple XML 2.7.1 writes and reads it (checked
//   against the jar at the pin);
// - KMLUtil's network-link parse and its quirks; RemoteResourceResolver's
//   match and the resources it makes;
// - a file (HTTP URL) downloaded, sorted into overlays/ by ImportFileTask,
//   and the resource updated and saved; a failure's notice;
// - a network link downloaded with the link inside it, both imported in
//   place, the inner link a child; one refresh of the link, and the inner
//   onInterval link refreshing as its own resource;
// - basic auth: a 401, the login asked once and saved, then used without
//   asking; three wrong logins fail; after a redirect to another host, the
//   prompt and the login go to the redirect's target (#366);
// - the list's rules (renaming, soft update, MD5 duplicates, delete, quit),
//   NetworkLinkRefresh's kept cancelled task, CoT b-i-r-r, the dialog's
//   checks and outcomes, and the Overlay Manager's list.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class NetworkResourcesTests: XCTestCase {
    private var dir: URL!
    private var server: TestHTTPServer!
    private var settings: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("network-resources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("overlays"),
                                                withIntermediateDirectories: true)
        server = try TestHTTPServer()
        suiteName = "network-resources-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        settings.removePersistentDomain(forName: suiteName)
        server = nil
    }

    /// The pieces, over a fake engine whose store is open.
    private struct World {
        let resources: NetworkResources
        let engine: FakeOverlayEngine
        let overlays: FileOverlays
        let notices: Notices
        let ui: UI
        let resolvers: ImportResolvers
    }

    private func world(fetcher: RemoteFetcher? = nil, timeUnit: TimeInterval = 1) async throws -> World {
        let engine = FakeOverlayEngine(), importers = ImporterManager()
        engine.stored = []
        let overlays = FileOverlays(atakDir: dir, importers: importers)
        var scanned = false
        overlays.onScanned = { scanned = true }
        overlays.scanWhenReady(engine)
        try await until { scanned }
        let resolvers = ImportResolvers(atakDir: dir, importers: importers)
        let resources = NetworkResources(atakDir: dir, fetcher: fetcher ?? RemoteHTTP(credentials: MemoryLogins()),
                                         resolvers: resolvers, importers: importers, settings: settings,
                                         timeUnit: timeUnit)
        let notices = Notices(), ui = UI()
        resources.files = overlays
        resources.notifier = notices
        resources.ui = ui
        overlays.notifier = notices
        return World(resources: resources, engine: engine, overlays: overlays, notices: notices, ui: ui,
                     resolvers: resolvers)
    }

    private func until(_ timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - import_links.xml

    /// What Simple XML 2.7.1 wrote for these resources (the jar at the pin).
    private static let simpleOutput = """
        <remoteResources>
           <RemoteResource>
              <name>Quakes &amp; more</name>
              <type>KML</type>
              <url>https://example.com/q.kml?a=1&amp;b=&lt;2&gt;</url>
              <deleteOnExit>false</deleteOnExit>
              <refreshSeconds>300</refreshSeconds>
              <ChildResource>
                 <name>child</name>
                 <type>KMZ</type>
                 <url>http://x/c.kmz</url>
                 <localPath>/tmp/c.kmz</localPath>
                 <md5>abc</md5>
                 <deleteOnExit>false</deleteOnExit>
                 <refreshSeconds>60</refreshSeconds>
              </ChildResource>
           </RemoteResource>
           <RemoteResource>
              <name>Other</name>
              <type>OTHER</type>
              <url>http://x/f.gpx</url>
              <deleteOnExit>true</deleteOnExit>
           </RemoteResource>
           <version>1</version>
        </remoteResources>
        """

    func testTheFileIsWhatSimpleWrites() {
        let r = RemoteResource(name: "Quakes & more", type: "KML", url: "https://example.com/q.kml?a=1&b=<2>")
        r.refreshSeconds = 300
        let c = RemoteResource(name: "child", type: "KMZ", url: "http://x/c.kmz")
        c.localPath = "/tmp/c.kmz"
        c.md5 = "abc"
        c.refreshSeconds = 60
        r.addChild(c)
        let o = RemoteResource(name: "Other", type: "OTHER", url: "http://x/f.gpx")
        o.deleteOnExit = true
        XCTAssertEqual(RemoteResourcesFile.xml([r, o]), Self.simpleOutput)
        XCTAssertEqual(RemoteResourcesFile.xml([]), "<remoteResources>\n   <version>1</version>\n</remoteResources>")
        XCTAssertEqual(RemoteResourcesFile.escape("q\"uo'te"), "q&quot;uo&apos;te")
    }

    func testTheFileReadsBackAndItsChildrenKnowTheirParent() throws {
        let read = try XCTUnwrap(RemoteResourcesFile.parse(Data(Self.simpleOutput.utf8)))
        XCTAssertEqual(read.map(\.name), ["Quakes & more", "Other"])
        XCTAssertEqual(read[0].url, "https://example.com/q.kml?a=1&b=<2>")
        XCTAssertEqual(read[0].refreshSeconds, 300)
        XCTAssertTrue(read[0].children[0].parent === read[0])
        XCTAssertEqual(read[0].children[0].localPath, "/tmp/c.kmz")
        XCTAssertTrue(read[1].deleteOnExit)
        XCTAssertEqual(RemoteResourcesFile.xml(read), Self.simpleOutput)
    }

    /// Simple's strictness, as the jar showed it.
    func testTheReaderFailsWhereSimpleFails() {
        func read(_ body: String, version: Bool = true) -> [RemoteResource]? {
            RemoteResourcesFile.parse(Data(("<remoteResources>" + body + (version ? "<version>1</version>" : "")
                + "</remoteResources>").utf8))
        }
        let base = "<name>n</name><type>KML</type><url>http://x</url>"
        XCTAssertNotNil(read("<RemoteResource>" + base + "<deleteOnExit>false</deleteOnExit></RemoteResource>"))
        XCTAssertNil(read("<RemoteResource>" + base + "<deleteOnExit>false</deleteOnExit></RemoteResource>",
                          version: false), "no version")
        XCTAssertNil(read("<RemoteResource>" + base + "<deleteOnExit>false</deleteOnExit>"
            + "<refreshSeconds> 300 </refreshSeconds></RemoteResource>"), "a padded number")
        XCTAssertNil(read("<RemoteResource>" + base + "<deleteOnExit>false</deleteOnExit>"
            + "<refreshSeconds>1.5</refreshSeconds></RemoteResource>"), "a fraction")
        XCTAssertNil(read("<RemoteResource><name></name><type>KML</type><url>http://x</url>"
            + "<deleteOnExit>false</deleteOnExit></RemoteResource>"), "an empty name")
        XCTAssertNil(read("<RemoteResource><name>n</name><url>http://x</url><deleteOnExit>false</deleteOnExit>"
            + "</RemoteResource>"), "no type")
        XCTAssertNil(read("<RemoteResource foo='1'>" + base + "<deleteOnExit>false</deleteOnExit></RemoteResource>"),
                     "an attribute")
        XCTAssertNil(read("<RemoteResource>" + base + "<extra/><deleteOnExit>false</deleteOnExit></RemoteResource>"),
                     "an unknown element")
        XCTAssertEqual(read("<RemoteResource>" + base + "<deleteOnExit>TRUE</deleteOnExit></RemoteResource>")?
            .first?.deleteOnExit, true)
        XCTAssertEqual(read("<RemoteResource>" + base + "<deleteOnExit>yes</deleteOnExit></RemoteResource>")?
            .first?.deleteOnExit, false)
        XCTAssertEqual(read("<RemoteResource><name>  a b  </name><type>kml</type><url>http://x</url>"
            + "<deleteOnExit>false</deleteOnExit></RemoteResource>")?.first.map { [$0.name, $0.type] },
                       ["  a b  ", "kml"], "kept as written, the type too")
    }

    // MARK: - KMLUtil

    func testNetworkLinksParseAs55Does() {
        let kml = """
            <kml><Document>
            <NetworkLink id="one"><name>First</name><visibility>0</visibility>
              <Link><href>http://a.example/x.kml</href><httpQuery>a=1&amp;amp;b=2</httpQuery>
              <refreshMode>onInterval</refreshMode><refreshInterval> 30.7 </refreshInterval></Link></NetworkLink>
            <NetworkLink><name><![CDATA[Second]]></name><Link><href>ftp://b.example/y.kml</href></Link></NetworkLink>
            <kml:NetworkLink><name>prefixed</name></kml:NetworkLink>
            <NetworkLink><name/><Link><href>http://c.example/z.kml</href><refreshInterval>soon</refreshInterval></Link>
            </NetworkLink>
            <NetworkLink><name>after</name></NetworkLink>
            </Document></kml>
            """
        let links = NetworkLinks.parse(Data(kml.utf8))
        XCTAssertEqual(links.count, 2, "a bad refreshInterval stops the parse")
        XCTAssertEqual(links[0].id, "one")
        XCTAssertEqual(links[0].name, "First")
        XCTAssertEqual(links[0].visibility, false)
        XCTAssertEqual(links[0].link?.httpQuery, "a=1&b=2", "entities decoded twice")
        XCTAssertEqual(links[0].link?.refreshInterval, 30.7)
        XCTAssertEqual(NetworkLinks.url(links[0].link), "http://a.example/x.kml?a=1&b=2")
        XCTAssertEqual(links[1].name, "Second")
        XCTAssertNil(NetworkLinks.url(links[1].link), "only http(s)")
        XCTAssertEqual(NetworkLinks.name(parent: "top", links[0]), "top-First")
        XCTAssertEqual(RemoteResource.javaLong(30.7), 30)
    }

    func testTheResolverMatchesLinkFilesOnly() async throws {
        let w = try await world()
        let resolver = w.resources.resolver!
        func file(_ name: String, _ text: String) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            return url
        }
        XCTAssertTrue(resolver.match(try file("a.kml", "<kml><NetworkLink/></kml>")))
        XCTAssertFalse(resolver.match(try file("b.kml", "<kml><Placemark/></kml>")))
        XCTAssertTrue(resolver.match(try file("c.xml", "<remoteResources><RemoteResource>")))
        XCTAssertFalse(resolver.match(try file("d.kmz", "<kml><NetworkLink/></kml>")), "5.5's KMZ branch is dead")
        let padded = String(repeating: " ", count: NetworkLinks.bufferCharacters - 3) + "<kml><NetworkLink/></kml>"
        XCTAssertFalse(resolver.match(try file("e.kml", padded)), "a match across two buffers is missed")
    }

    func testAKMLOfLinksBecomesResources() async throws {
        let w = try await world()
        let kml = dir.appendingPathComponent("links.kml")
        try Data("""
            <kml><Document>
            <NetworkLink id="feed"><name>Feed</name><Link><href>http://h/a/data.kmz?x=1</href>
            <refreshInterval>45</refreshInterval></Link></NetworkLink>
            <NetworkLink><Link><href>http://h/b/plain</href></Link></NetworkLink>
            </Document></kml>
            """.utf8).write(to: kml)
        XCTAssertFalse(w.resources.resolver.beginImport(kml, flags: [.importMove]), "always false")
        try await until { !w.ui.toasts.isEmpty }
        XCTAssertEqual(w.ui.toasts, ["Added 2 KML network links"])
        XCTAssertEqual(w.ui.opened, 1)
        let feed = try XCTUnwrap(w.resources.resource(named: "Feed"))
        XCTAssertEqual(feed.url, "http://h/a/data.kmz?x=1", "the href, its query not added")
        // sanitizeFilename drops the '?' before 5.5 looks for it
        XCTAssertEqual(feed.type, "KMZX=1")
        XCTAssertEqual(feed.localPath, dir.appendingPathComponent("tools/import/cache/feed.kmzx=1").path)
        XCTAssertEqual(feed.refreshSeconds, 45)
        let plain = try XCTUnwrap(w.resources.resource(named: "plain"))
        XCTAssertEqual(plain.type, "OTHER")
        // the KML itself is imported where it is
        try await until { !w.engine.imported.isEmpty }
        XCTAssertEqual(w.engine.imported.map(\.path), [kml.path])
    }

    func testOneLinkOpensTheDialogShownAsNew() async throws {
        let w = try await world()
        let kml = dir.appendingPathComponent("one.kml")
        try Data("<kml><NetworkLink><name>Only</name><Link><href>http://h/o.kml</href></Link></NetworkLink></kml>"
            .utf8).write(to: kml)
        _ = w.resources.resolver.beginImport(kml, flags: [])
        try await until { !w.ui.edits.isEmpty }
        XCTAssertEqual(w.ui.edits.first?.name, "Only")
        XCTAssertEqual(w.ui.edits.first?.forceUpdate, true)
        XCTAssertNil(w.resources.resource(named: "Only"), "added only when the dialog's Add is pressed")
    }

    func testAnXMLWithoutItsVersionAddsNone() async throws {
        let w = try await world()
        let xml = dir.appendingPathComponent("r.xml")
        try Data("<remoteResources><RemoteResource><name>n</name><type>KML</type><url>http://x</url>"
            .appending("<deleteOnExit>false</deleteOnExit></RemoteResource></remoteResources>").utf8).write(to: xml)
        XCTAssertTrue(w.resources.resolver.match(xml))
        _ = w.resources.resolver.beginImport(xml, flags: [])
        try await until { !w.ui.toasts.isEmpty }
        XCTAssertEqual(w.ui.toasts, ["Added 0 KML network links"], "5.5's message for none")
    }

    // MARK: - HTTP URL

    func testAFileIsDownloadedSortedAndRemembered() async throws {
        server.route("/quakes", .init(contentType: "application/vnd.google-earth.kml+xml",
                                      body: Data("<kml><Document/></kml>".utf8)))
        let w = try await world()
        let r = RemoteResource(name: "quakes", type: "OTHER", url: server.url("/quakes"))
        XCTAssertTrue(w.resources.addResource(r))
        w.resources.download(r, showNotifications: true)
        let sorted = dir.appendingPathComponent("overlays/quakes.kml").path
        try await until { w.engine.imported.contains { $0.path == sorted } }
        try await until { r.localPath == sorted }
        XCTAssertEqual(r.type, "KML")
        XCTAssertGreaterThan(r.lastRefreshed, 0)
        XCTAssertEqual(w.notices.titles, ["Remote File Download Started…", "Remote Import Download Complete"])
        // saved: read back from the file
        let saved = try XCTUnwrap(RemoteResourcesFile.load(w.resources.file))
        XCTAssertEqual(saved.first?.localPath, sorted)
        // its type is now KML (ImportRemoteFileTask), so 5.5 downloads it
        // again as a network link: imported where it lands in tmp/
        XCTAssertTrue(r.isKML)
        w.resources.download(r, showNotifications: false)
        let folder = dir.appendingPathComponent("tmp/" + FileNames.nameUUID(Data(("quakes" + server.url("/quakes")).utf8)))
        try await until { w.engine.imported.contains { $0.path == folder.appendingPathComponent("quakes.kml").path } }
        XCTAssertEqual(server.count("/quakes"), 2)
    }

    func testAFailedDownloadIsNoticed() async throws {
        let w = try await world()
        let r = RemoteResource(name: "gone", type: "OTHER", url: "http://127.0.0.1:1/gone")
        w.resources.download(r, showNotifications: false)
        try await until { w.notices.titles.contains("Remote File Download Failed") }
        XCTAssertEqual(w.notices.messages.last, "Check your URL: unable to download network source")
    }

    // MARK: - KML Link

    func testALinkAndTheLinkInItAreImportedThenRefreshed() async throws {
        let child = server.url("/child.kml")
        server.route("/top.kml", .init(contentType: "application/vnd.google-earth.kml+xml", body: Data("""
            <kml><Document><NetworkLink><name>Child</name><Link><href>\(child)</href>
            <refreshMode>onInterval</refreshMode><refreshInterval>10</refreshInterval></Link></NetworkLink>
            </Document></kml>
            """.utf8)))
        server.route("/child.kml", .init(contentType: "text/xml", body: Data("<kml><Placemark/></kml>".utf8)))
        // 10 s of refresh pass in 0.3 s
        let w = try await world(timeUnit: 0.03)
        let r = RemoteResource(name: "Top", type: "KML", url: server.url("/top.kml"))
        r.refreshSeconds = 10
        XCTAssertTrue(w.resources.addResource(r))
        w.resources.download(r, showNotifications: true)

        let folder = dir.appendingPathComponent("tmp/" + FileNames.nameUUID(Data(("Top" + server.url("/top.kml")).utf8)))
        let topFile = folder.appendingPathComponent("top.kml").path
        let childFile = folder.appendingPathComponent("top.kml-http--127.0.0.1\(server.port)-child.kml").path
        try await until { Set(w.engine.imported.map(\.path)).isSuperset(of: [topFile, childFile]) }
        XCTAssertEqual(r.localPath, topFile, "renamed lower-case with .kml")
        XCTAssertEqual(r.children.count, 1)
        XCTAssertEqual(r.children.first?.name, "Child")
        XCTAssertEqual(r.children.first?.localPath, childFile)
        XCTAssertEqual(r.children.first?.type, "KML")
        XCTAssertTrue(w.notices.titles.starts(with: ["Remote KML Download Started…", "Remote KML Download Started…"]))
        try await until { w.notices.titles.contains("Remote KML Download Complete") }

        // one refresh of the link, without notices
        let shown = w.notices.titles.count
        try await until { server.count("/top.kml") >= 2 }
        // the inner onInterval link refreshes as its own resource, and is
        // saved as one (UPDATE_RESOURCE)
        XCTAssertTrue(w.resources.kmlDownloader.refresher.scheduled.contains { $0.name == "top-Child" && $0.running })
        try await until { w.resources.resource(named: "top-Child") != nil }
        XCTAssertEqual(Array(w.notices.titles.dropFirst(shown)).filter { !$0.hasPrefix("Error") }, [])
        w.resources.onShutDown()
    }

    func testAKmzLinkIsSortedAsKmzAndImported() async throws {
        // G4.2a: ImportNetworkLinksTask's KMZ sorter (not strict) takes it
        // before the KML one, and names the resource's type after it
        var kmz = ZipWriter()
        kmz.add("doc.kml", "<kml><Document><Placemark><Point><coordinates>1,2</coordinates></Point>"
            + "</Placemark></Document></kml>")
        let child = server.url("/child.kmz")
        server.route("/top.kml", .init(contentType: "application/vnd.google-earth.kml+xml", body: Data("""
            <kml><Document><NetworkLink><name>Child</name><Link><href>\(child)</href></Link></NetworkLink>
            </Document></kml>
            """.utf8)))
        server.route("/child.kmz", .init(contentType: "application/vnd.google-earth.kmz", body: kmz.archive()))
        let w = try await world()
        let opened = OpenedPaths()
        w.resolvers.ogrDriverName = { opened.add($0); return "LIBKML" }
        let r = RemoteResource(name: "Top", type: "KML", url: server.url("/top.kml"))
        XCTAssertTrue(w.resources.addResource(r))
        w.resources.download(r, showNotifications: false)

        let folder = dir.appendingPathComponent("tmp/" + FileNames.nameUUID(Data(("Top" + server.url("/top.kml")).utf8)))
        let childFile = folder.appendingPathComponent("top.kml-http--127.0.0.1\(server.port)-child.kmz").path
        try await until { w.engine.imported.contains { $0.path == childFile } }
        XCTAssertEqual(w.engine.imported.first { $0.path == childFile }?.hint, "ogr")
        XCTAssertEqual(r.type, "KML", "the top file is a KML")
        XCTAssertEqual(r.children.first?.type, "KMZ")
        XCTAssertEqual(r.children.first?.localPath, childFile)
        XCTAssertEqual(opened.paths, [childFile], "OGR checked the KMZ, and only it")
        w.resources.onShutDown()
    }

    func testADownloadGoesToATemporaryFileAndAFailureLeavesNone() async throws {
        let big = Data((0..<(3 << 20)).map { UInt8($0 & 0xff) })
        server.route("/big", .init(contentType: "application/octet-stream", body: big))
        server.route("/gone", .init(status: 404))
        let http = RemoteHTTP(credentials: MemoryLogins())
        let reply = try await http.get(server.url("/big"), anyRedirect: false)
        XCTAssertEqual(try Data(contentsOf: reply.file), big)
        try FileManager.default.removeItem(at: reply.file)

        let tmp = FileManager.default.temporaryDirectory
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: tmp.path))
        do {
            _ = try await http.get(server.url("/gone"), anyRedirect: false)
            XCTFail("a 404 is a failure")
        } catch {}
        let after = Set(try FileManager.default.contentsOfDirectory(atPath: tmp.path))
        XCTAssertTrue(after.subtracting(before).filter { $0.hasPrefix("CFNetworkDownload") }.isEmpty,
                      "the failed reply's file is deleted")
    }

    // MARK: - basic auth

    func testALoginIsAskedOnceThenSaved() async throws {
        let good = RemoteHTTP.encode("u", "p")
        server.route("/secret", .init(contentType: "text/plain", body: Data("ok".utf8), authorization: good))
        let logins = MemoryLogins()
        let asked = Asked()
        let http = RemoteHTTP(credentials: logins)
        http.prompt = { _, status in await asked.add(status); return ("u", "p") }
        let reply = try await http.get(server.url("/secret"), anyRedirect: false)
        XCTAssertEqual(try String(contentsOf: reply.file, encoding: .utf8), "ok")
        let statuses = await asked.statuses
        XCTAssertEqual(statuses, [401])
        XCTAssertEqual(logins.credentials(host: "127.0.0.1")?.user, "u")
        XCTAssertEqual(server.authorizations, [nil, good])

        // a new session: tried bare, then with the saved login, unasked
        let again = RemoteHTTP(credentials: logins)
        let asked2 = Asked()
        again.prompt = { _, status in await asked2.add(status); return nil }
        _ = try await again.get(server.url("/secret"), anyRedirect: false)
        let none = await asked2.statuses
        XCTAssertEqual(none, [])
    }

    /// #362: concurrent downloads from one host share its Domain, and all
    /// succeed. Run with --sanitize=thread, it showed the flags' race.
    func testConcurrentDownloadsFromOneHostAllSucceed() async throws {
        let good = RemoteHTTP.encode("u", "p")
        server.route("/open", .init(contentType: "text/plain", body: Data("open".utf8)))
        server.route("/secret", .init(contentType: "text/plain", body: Data("ok".utf8), authorization: good))
        let logins = MemoryLogins()
        logins.save(host: "127.0.0.1", user: "u", password: "p")
        let http = RemoteHTTP(credentials: logins)
        http.prompt = { _, _ in nil }
        let bodies = try await withThrowingTaskGroup(of: String.self) { group in
            for i in 0..<16 {
                let path = i.isMultiple(of: 2) ? "/open" : "/secret"
                group.addTask {
                    let reply = try await http.get(self.server.url(path), anyRedirect: false)
                    defer { try? FileManager.default.removeItem(at: reply.file) }
                    return try String(contentsOf: reply.file, encoding: .utf8)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(bodies.sorted(), Array(repeating: "ok", count: 8) + Array(repeating: "open", count: 8))
    }

    func testThreeWrongLoginsFail() async throws {
        server.route("/secret", .init(body: Data("ok".utf8), authorization: RemoteHTTP.encode("u", "p")))
        let http = RemoteHTTP(credentials: MemoryLogins())
        let asked = Asked()
        http.prompt = { _, status in await asked.add(status); return ("u", "wrong") }
        do {
            _ = try await http.get(server.url("/secret"), anyRedirect: false)
            XCTFail("a wrong login got in")
        } catch {}
        let statuses = await asked.statuses
        XCTAssertEqual(statuses, [401, 401, 401])
    }

    /// #366: a redirect to another host that asks for a login. As 5.5, the
    /// prompt names the redirect's target and the login goes straight to
    /// it, saved under the original host.
    func testALoginAfterARedirectGoesToItsTarget() async throws {
        let other = try TestHTTPServer()
        let good = RemoteHTTP.encode("u", "p")
        let target = "http://localhost:\(other.port)/secret"
        other.route("/secret", .init(contentType: "text/plain", body: Data("ok".utf8), authorization: good))
        server.route("/moved", .init(status: 302, location: target))
        let logins = MemoryLogins()
        let asked = Asked()
        let http = RemoteHTTP(credentials: logins)
        http.prompt = { url, status in await asked.add(status, url); return ("u", "p") }
        let reply = try await http.get(server.url("/moved"), anyRedirect: false)
        XCTAssertEqual(try String(contentsOf: reply.file, encoding: .utf8), "ok")
        let urls = await asked.urls
        XCTAssertEqual(urls.map(\.absoluteString), [target])
        XCTAssertEqual(other.authorizations, [nil, good])
        XCTAssertEqual(server.count("/moved"), 1)
        XCTAssertEqual(logins.credentials(host: "127.0.0.1")?.user, "u")
        XCTAssertNil(logins.credentials(host: "localhost"))
    }

    /// Not as 5.5 (the owner's decision): a certificate the Mac doesn't
    /// trust fails the download, where 5.5 accepts any.
    func testAnUntrustedCertificateFails() async throws {
        let pki = try TestPKI.make(clients: [])
        defer { pki.remove() }
        let port = Int.random(in: 42000...52000)
        let s = Process()
        s.executableURL = URL(fileURLWithPath: TestPKI.opensslPath)
        s.arguments = ["s_server", "-accept", "127.0.0.1:\(port)", "-cert", pki.namedServerCert,
                       "-key", pki.namedServerKey, "-www"]
        let out = Pipe()
        s.standardOutput = out
        s.standardError = FileHandle.nullDevice
        try s.run()
        defer { s.terminate() }
        // s_server says ACCEPT once it listens
        var said = ""
        while !said.contains("ACCEPT") {
            let chunk = out.fileHandleForReading.availableData
            guard !chunk.isEmpty else { break }
            said += String(decoding: chunk, as: UTF8.self)
        }
        XCTAssertTrue(said.contains("ACCEPT"), said)
        let http = RemoteHTTP(credentials: MemoryLogins())
        do {
            _ = try await http.get("https://127.0.0.1:\(port)/", anyRedirect: false)
            XCTFail("an untrusted certificate was accepted")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .serverCertificateUntrusted)
        }
    }

    // MARK: - the list

    func testAReceivedNameTakenByAnotherURLIsRenamed() async throws {
        let w = try await world()
        XCTAssertTrue(w.resources.addResource(RemoteResource(name: "feed", type: "KML", url: "http://a")))
        XCTAssertTrue(w.resources.addResource(RemoteResource(name: "feed", type: "KML", url: "http://b"), update: false))
        // getNonDuplicateName counts the first as 1: the next is ".2"
        XCTAssertEqual(w.resources.getResources().compactMap(\.name), ["feed", "feed.2"])
        // the same URL only updates refresh and delete-on-exit
        let soft = RemoteResource(name: "feed", type: "OTHER", url: "http://a")
        soft.refreshSeconds = 60
        soft.deleteOnExit = true
        XCTAssertTrue(w.resources.addResource(soft, update: false))
        let kept = try XCTUnwrap(w.resources.resource(named: "feed"))
        XCTAssertEqual(kept.type, "KML")
        XCTAssertEqual(kept.refreshSeconds, 60)
        XCTAssertTrue(kept.deleteOnExit)
        XCTAssertFalse(w.resources.addResource(RemoteResource(name: "", type: "KML", url: "http://c")), "invalid")
    }

    func testDeleteAndQuitTakeTheContent() async throws {
        let w = try await world()
        let file = dir.appendingPathComponent("overlays/x.kml")
        try Data("<kml/>".utf8).write(to: file)
        w.engine.roots = FakeOverlayEngine.row(file.path, "kml", "x")
        let r = RemoteResource(name: "x", type: "KML", url: "http://x")
        r.localPath = file.path
        w.resources.addResource(r)
        // its eye: its overlay's, and it reaches the store
        XCTAssertEqual(w.resources.rows().first?.visible, true)
        w.resources.setVisible(try XCTUnwrap(w.resources.rows().first), false)
        XCTAssertEqual(w.engine.visibility.last?.path, file.path)
        XCTAssertEqual(w.engine.visibility.last?.visible, false)
        w.resources.delete(r, contentOnly: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(w.engine.removed, [file.path], "its overlay leaves the store")
        XCTAssertNotNil(w.resources.resource(named: "x"), "content only keeps it")
        w.resources.delete(r, contentOnly: false)
        XCTAssertNil(w.resources.resource(named: "x"))

        let temp = dir.appendingPathComponent("overlays/t.kml")
        try Data("<kml/>".utf8).write(to: temp)
        let t = RemoteResource(name: "t", type: "KML", url: "http://t")
        t.localPath = temp.path
        t.deleteOnExit = true
        w.resources.addResource(t)
        w.resources.onShutDown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
    }

    func testAnUnchangedDuplicateTakesTheNewPath() async throws {
        let w = try await world()
        let old = dir.appendingPathComponent("overlays/old.kml")
        try Data("<kml/>".utf8).write(to: old)
        let a = RemoteResource(name: "a", type: "KML", url: "http://a")
        a.localPath = old.path
        a.md5 = "same"
        w.resources.addResource(a)
        let b = RemoteResource(name: "b", type: "KML", url: "http://b")
        b.localPath = "/new/place.kml"
        b.md5 = "same"
        w.resources.addResource(b)
        XCTAssertEqual(a.localPath, "/new/place.kml")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testRefreshKeepsACancelledTaskFirst() async throws {
        let w = try await world()
        let refresher = w.resources.kmlDownloader.refresher!
        let r = RemoteResource(name: "n", type: "KML", url: "http://n")
        r.refreshSeconds = 30
        refresher.add(r)
        let faster = RemoteResource(name: "n", type: "KML", url: "http://n")
        faster.refreshSeconds = 20
        refresher.add(faster)
        refresher.remove(faster)
        XCTAssertEqual(refresher.scheduled.map(\.running), [false, true], "5.5 stops the old task again")
        refresher.shutdown()
    }

    // MARK: - CoT

    func testAResourceTravelsAsCot() async throws {
        let w = try await world()
        let r = RemoteResource(name: "shared", type: "KML", url: "http://s/x.kml")
        r.refreshSeconds = 120
        let event = try XCTUnwrap(r.toCot(callsign: "ALPHA", point: CotPoint(lat: 1, lon: 2)))
        XCTAssertEqual(event.type, "b-i-r-r")
        XCTAssertEqual(event.how, "h-g")
        let parsed = try CotEvent.parse(event.xml())
        w.resources.receive(parsed)
        let got = try XCTUnwrap(w.resources.resource(named: "shared"))
        XCTAssertEqual(got.refreshSeconds, 120)
        XCTAssertEqual(w.notices.titles, ["Network Resource Configuration Received"])
        w.resources.receive(parsed, fromSelf: true)
        XCTAssertEqual(w.notices.titles.count, 1, "this device's own is ignored")
    }

    // MARK: - the dialog

    func testTheFormIsCheckedAs55ChecksIt() {
        var f = NetworkResources.Form()
        XCTAssertEqual(NetworkResources.validate(f), "Please specify a name for the Resource")
        f.name = "n"
        XCTAssertEqual(NetworkResources.validate(f), "Please specify a URL for the Resource")
        f.url = "not a url"
        XCTAssertEqual(NetworkResources.validate(f), "Please specify a valid URL for the Resource")
        f.url = "http://127.0.0.1:8080/x.kml"
        XCTAssertNil(NetworkResources.validate(f))
        f.autoRefresh = true
        f.interval = "5"
        XCTAssertEqual(NetworkResources.validate(f),
                       "Please specify a valid Refresh Rate (not less than 10 seconds) for the Resource")
        f.interval = "10"
        XCTAssertNil(NetworkResources.validate(f))
        XCTAssertTrue(WebURL.matches("example.com"))
        XCTAssertFalse(WebURL.matches("http://localhost/x"), "a host needs a dot or an address")
    }

    func testAddingAndEditingSayWhat55Says() async throws {
        let w = try await world()
        var f = NetworkResources.Form()
        f.name = "feed"
        f.url = "http://a.example/f.kml"
        let added = w.resources.commit(w.resources.edited(f, kind: .kml, initial: nil), initial: nil, isUpdate: false)
        guard case .added(let message) = added else { return XCTFail("\(added)") }
        XCTAssertTrue(message.hasSuffix("download content to local device."))
        XCTAssertEqual(w.resources.urlHistory, ["http://a.example/f.kml"])

        let initial = try XCTUnwrap(w.resources.resource(named: "feed"))
        guard case .unchanged = w.resources.commit(w.resources.edited(f, kind: .kml, initial: initial),
                                                   initial: initial, isUpdate: true) else { return XCTFail() }
        f.autoRefresh = true
        f.interval = "60"
        guard case .editNotice(let set) = w.resources.commit(w.resources.edited(f, kind: .kml, initial: initial),
                                                            initial: initial, isUpdate: true) else { return XCTFail() }
        XCTAssertTrue(set.hasPrefix("Auto refresh has been set for 'feed'."))
        let refreshing = try XCTUnwrap(w.resources.resource(named: "feed"))
        f.autoRefresh = false
        guard case .confirmDisable(_, let onOK) = w.resources.commit(
            w.resources.edited(f, kind: .kml, initial: refreshing), initial: refreshing, isUpdate: true)
        else { return XCTFail() }
        XCTAssertEqual(w.resources.resource(named: "feed")?.refreshSeconds, 60, "replaced only on OK")
        onOK()
        XCTAssertEqual(w.resources.resource(named: "feed")?.refreshSeconds, 0)
    }

    // MARK: - the Overlay Manager

    func testTheListSitsBeforeFileOverlaysAndFiltersAs55Does() {
        let child = NetworkResourceRow(name: "c", url: "http://c", type: "KML", valid: true, downloaded: true,
                                       paths: [], children: [])
        let rows = [
            NetworkResourceRow(name: "Bravo", url: "http://b", type: "KML", valid: true, downloaded: false, paths: [],
                               children: [child]),
            NetworkResourceRow(name: "alpha", url: "http://a/feed", type: nil, valid: true, downloaded: true,
                               paths: [], children: []),
        ]
        let top = OverlayTree.build([], resources: rows)
        let list = try? XCTUnwrap(top.first { $0.uid == OverlayTree.networkResourcesID })
        XCTAssertEqual(list?.title, "Network Resources")
        XCTAssertEqual(list?.children?.map(\.title), ["alpha", "Bravo"])
        XCTAssertEqual(list?.countText, "2 Items", "never including sub-items")
        XCTAssertEqual(list?.children?[1].countText, "1 Item")
        XCTAssertEqual(rows[0].description, "KML (1 sub-links)")
        XCTAssertEqual(rows[1].description, "OTHER")
        // Self-Authored keeps a row only with sub-links, and of those none here
        let mine = OverlayTree.build([], resources: rows, filters: OverlayTree.Filters(author: "me"))
        XCTAssertEqual(mine.first { $0.uid == OverlayTree.networkResourcesID }?.children?.map(\.title), ["Bravo"])
        XCTAssertEqual(mine.first { $0.uid == OverlayTree.networkResourcesID }?.children?.first?.children ?? [], [])
        // a search finds a top row by its URL
        XCTAssertEqual(OverlayTree.search("feed", in: top).map(\.title), ["alpha"])
        XCTAssertNil(OverlayTree.build([], resources: []).first { $0.uid == OverlayTree.networkResourcesID },
                     "hidden when empty")
    }
}

@MainActor
private final class Notices: ImportNotifier {
    var titles: [String] = []
    var messages: [String?] = []

    func post(id: String, title: String, message: String?, tone: NoticeTone, zoomTo: String?) {
        titles.append(title)
        messages.append(message)
    }
}

@MainActor
private final class UI: NetworkResourcesUI {
    var edits: [(name: String?, forceUpdate: Bool)] = []
    var toasts: [String] = []
    var opened = 0

    func editResource(_ resource: RemoteResource?, kind: RemoteResource.Kind, forceUpdate: Bool) {
        edits.append((resource?.name, forceUpdate))
    }
    func toast(_ text: String) { toasts.append(text) }
    func openNetworkResources() { opened += 1 }
}

private final class MemoryLogins: HTTPCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: [String: (String, String)] = [:]

    func credentials(host: String) -> (user: String, password: String)? {
        lock.lock()
        defer { lock.unlock() }
        return saved[host].map { ($0.0, $0.1) }
    }

    func save(host: String, user: String, password: String) {
        lock.lock()
        saved[host] = (user, password)
        lock.unlock()
    }
}

private actor Asked {
    var statuses: [Int] = []
    var urls: [URL] = []
    func add(_ s: Int) { statuses.append(s) }
    func add(_ s: Int, _ url: URL) { statuses.append(s); urls.append(url) }
}

private final class OpenedPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    var paths: [String] { lock.withLock { list } }
    func add(_ p: String) { lock.withLock { list.append(p) } }
}
