// G3.2f: the tak:// links opened with the app. The gate: yes to an enroll
// link quick connects (G3.2e) against the fake enrollment server with the
// link's token as the password, and nothing happens before the answer. An
// enrollment that fails is shown and keeps no server. No to a link does
// nothing, and the link that came after it is asked about next; yes to a
// preference link changes the self details. A preference link with nothing
// macTAK keeps is refused, never asked about.

import Foundation
import XCTest
@testable import MacTAKComms

@MainActor
final class TakLinksTests: XCTestCase {
    private var pki: TestPKI?
    private var keychain: TemporaryKeychain?
    private static let token = "Zx81tokenTOKEN42"
    private static let enrollLink = "tak://com.atakmap.app/enroll?host=127.0.0.1&username=alice&token=\(token)"

    override func setUp() async throws {
        let pki = try TestPKI.make(clients: [])
        self.pki = pki
        let publicCA = try pki.caDER()
        keychain = try TemporaryKeychain(publicRoots: { [publicCA] })
    }

    override func tearDown() async throws {
        keychain?.delete()
        pki?.remove()
    }

    func testYesToAnEnrollLinkQuickConnectsWithItsToken() async throws {
        let pki = try XCTUnwrap(pki)
        let port = try freePort()
        let server = try FakeServer.enroll(port: port, pki: pki, user: "alice", password: Self.token, named: true)
        defer { server.stop() }
        let (links, connections, _) = try makeLinks(enrollmentPort: port)

        links.open(try Self.url(Self.enrollLink))

        XCTAssertEqual(links.step, .asking(.enroll(TakLink.Enrollment(host: "127.0.0.1", username: "alice",
                                                                      token: Self.token))))
        XCTAssertTrue(connections.servers.isEmpty, "nothing before the answer")
        XCTAssertFalse(server.log.contains(" -> "), "a request before the answer:\n\(server.log)")

        await links.accept()

        XCTAssertNil(links.step)
        let added = try XCTUnwrap(connections.servers.first)
        XCTAssertEqual(added.description, "127.0.0.1")
        XCTAssertEqual(added.address, ConnectString(host: "127.0.0.1", port: 8089, proto: .ssl))
        XCTAssertFalse(added.enrollUseTrust, "a quick connect")
        XCTAssertNotNil(added.identity)
        XCTAssertTrue(server.log.contains("signed subject=CN=alice"), server.log)
    }

    func testAFailedEnrollmentIsShownAndKeepsNoServer() async throws {
        let (links, connections, _) = try makeLinks(enrollmentPort: try freePort())
        links.open(try Self.url(Self.enrollLink))

        await links.accept()

        guard case let .failed(why) = links.step else { return XCTFail("no failure shown: \(String(describing: links.step))") }
        XCTAssertTrue(why.hasPrefix("Couldn't enroll with 127.0.0.1: "), why)
        XCTAssertFalse(why.contains(Self.token))
        XCTAssertTrue(connections.servers.isEmpty)
        links.dismiss()
        XCTAssertNil(links.step)
    }

    func testNoDoesNothingAndTheNextLinkIsAsked() async throws {
        let (links, connections, details) = try makeLinks(enrollmentPort: try freePort())
        let preferences = [TakLink.Preference(key: "locationCallsign", value: .string("VIPER-3")),
                           TakLink.Preference(key: "repoStartupSync", value: .boolean(true))]
        links.open(try Self.url(Self.enrollLink))
        links.open(try Self.url("tak://com.atakmap.app/preference?key1=locationCallsign&type1=string&value1=VIPER-3"
                                + "&key2=repoStartupSync&type2=boolean&value2=true"))

        links.dismiss()

        XCTAssertTrue(connections.servers.isEmpty, "no to the enroll link")
        XCTAssertEqual(links.step, .asking(.preferences(preferences)), "the link that waited")
        XCTAssertNotEqual(details.callsign, "VIPER-3", "nothing before the answer")

        await links.accept()

        XCTAssertEqual(details.callsign, "VIPER-3")
        XCTAssertNil(links.step)
    }

    func testAPreferenceLinkWithNothingMacTAKKeepsIsRefused() throws {
        let (links, _, _) = try makeLinks(enrollmentPort: try freePort())
        links.open(try Self.url("tak://com.atakmap.app/preference?key1=atakUpdateServerUrl&value1=x"
                                + "&key2=repoStartupSync&type2=boolean&value2=true"))
        XCTAssertEqual(links.step,
                       .failed("macTAK doesn't use the preferences this link sets: atakUpdateServerUrl, repoStartupSync"))
    }

    // MARK: -

    private func makeLinks(enrollmentPort: Int) throws -> (TakLinks, ServerConnections, SelfDetails) {
        let settings = MemorySettings()
        let me = SelfReporter.testing(settings)
        let connections = ServerConnections(settings: settings, identities: try XCTUnwrap(keychain).store, me: me)
        return (TakLinks(connections: connections, details: me.details, enrollmentPort: enrollmentPort),
                connections, me.details)
    }

    private static func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text), text) }
}
