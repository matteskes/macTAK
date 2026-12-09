// G5, #310: 5.5's mesh encryption key. The rule is CommsMapComponent's at
// the pin (git -C src show 9f6893d:atak/ATAK/app/src/main/java/com/atakmap/
// comms/CommsMapComponent.java): a networkMeshKey of length 64 is saved and
// split 32 + 32 characters into UTF-8 bytes; any other length is saved as
// "", no key. The key lives in the Keychain (a throwaway one here), and a
// ServerConnections encrypts its mesh with it from the start, and again
// whenever it changes.

import Foundation
import XCTest
@testable import MacTAKComms

@MainActor
final class MeshKeyTests: XCTestCase {
    private var keychain: TemporaryKeychain?
    private var connections: ServerConnections?
    private var peer: TwoClients.Client?

    override func setUp() async throws {
        keychain = try TemporaryKeychain()
    }

    override func tearDown() async throws {
        await connections?.stop()
        await peer?.close()
        keychain?.delete()
    }

    /// NetworkConnectionPreferenceFragment.generateKey: 256 random bytes,
    /// Base64 URL_SAFE | NO_WRAP, characters [12, 76).
    nonisolated static func generated() -> String {
        var bytes = [UInt8](repeating: 0, count: 256)
        for i in bytes.indices { bytes[i] = .random(in: .min ... .max) }
        let base64 = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return String(Array(base64)[12..<76])
    }

    // MARK: - the rule

    func testA64CharacterKeySplitsIntoItsHalvesAsUTF8() throws {
        let key = String(repeating: "a", count: 32) + String(repeating: "b", count: 32)
        let keys = try XCTUnwrap(MeshKey.keys(from: key))
        XCTAssertEqual(keys.auth, Data(repeating: UInt8(ascii: "a"), count: 32))
        XCTAssertEqual(keys.crypto, Data(repeating: UInt8(ascii: "b"), count: 32))
        XCTAssertEqual(MeshKey.saved(key), key)
    }

    func testAnyOtherLengthIsNoKey() {
        for length in [0, 1, 32, 63, 65, 128] {
            let value = String(repeating: "k", count: length)
            XCTAssertNil(MeshKey.keys(from: value), "length \(length)")
            XCTAssertEqual(MeshKey.saved(value), "", "length \(length) is saved as \"\"")
        }
        XCTAssertNil(MeshKey.keys(from: nil))
    }

    func testAGeneratedKeyIsAll64ASCIICharacters() throws {
        let key = Self.generated()
        XCTAssertEqual(key.count, 64)
        let keys = try XCTUnwrap(MeshKey.keys(from: key))
        XCTAssertEqual(keys.auth.count, 32)
        XCTAssertEqual(keys.crypto.count, 32)
        XCTAssertEqual(keys.auth + keys.crypto, Data(key.utf8))
    }

    /// Java counts UTF-16 code units: "é" is one, "😀" two. A non-ASCII key
    /// splits into halves longer than 32 bytes, which commo then refuses.
    func testLengthAndBytesAreJavas() throws {
        let accented = String(repeating: "é", count: 64)
        let keys = try XCTUnwrap(MeshKey.keys(from: accented), "64 UTF-16 units is a key")
        XCTAssertEqual(keys.auth.count, 64, "each é is 2 UTF-8 bytes")

        XCTAssertNil(MeshKey.keys(from: String(repeating: "😀", count: 64)), "128 UTF-16 units")
        let split = String(repeating: "a", count: 31) + "😀" + String(repeating: "b", count: 31)
        let halves = try XCTUnwrap(MeshKey.keys(from: split), "an emoji across character 32")
        XCTAssertEqual(halves.auth, Data(String(repeating: "a", count: 31).utf8) + Data("?".utf8),
                       "Java writes a lone surrogate as ?")
        XCTAssertEqual(halves.crypto, Data("?".utf8) + Data(String(repeating: "b", count: 31).utf8))
    }

    // MARK: - the Keychain

    func testTheKeyIsKeptInTheKeychainAndReplaced() throws {
        let store = try XCTUnwrap(keychain).store
        XCTAssertNil(try store.meshKey())
        let key = Self.generated()
        try store.saveMeshKey(key)
        XCTAssertEqual(try store.meshKey(), key)
        try store.saveMeshKey("")
        XCTAssertNil(try store.meshKey(), "Forget Key (\"\") leaves no key, as in 5.5")
        try store.saveMeshKey("")
        XCTAssertNil(try store.meshKey(), "forgetting twice is harmless")
        XCTAssertNotEqual(try? IdentityStore.login.meshKey(), key, "nothing reaches the login keychain")
    }

    // MARK: - ServerConnections

    func testSettingAKeyOfAnotherLengthForgetsTheKey() throws {
        let connections = try makeConnections()
        try connections.setMeshKey(Self.generated())
        XCTAssertTrue(connections.hasMeshKey)
        try connections.setMeshKey(String(repeating: "k", count: 63))
        XCTAssertFalse(connections.hasMeshKey, "a bad key turns encryption off, as in 5.5")
        XCTAssertNil(try XCTUnwrap(keychain).store.meshKey())
    }

    /// The saved key encrypts the mesh from the start, and a new key on the
    /// running client takes over.
    func testTheMeshIsEncryptedFromTheStartAndRekeyed() async throws {
        let key = Self.generated(), next = Self.generated()
        try XCTUnwrap(keychain).store.saveMeshKey(key)
        let connections = try makeConnections()
        try connections.start()

        let peer = try TwoClients.Client(uid: "g5-meshkey-\(UUID().uuidString.prefix(8))",
                                         meshKeys: MeshKey.keys(from: key))
        self.peer = peer
        try await peer.commo.startMesh(MeshTests.config(slot: 2), interfaces: ["lo0"])
        let uid = connections.uid
        try await peer.seen.wait("the peer gets the app's SA under the saved key", timeout: 15) {
            TwoClients.isCot($0, uid: uid)
        }

        try connections.setMeshKey(next)
        let early = try share(on: connections)
        try await peer.seen.never("the peer, still on the old key, gets the app's marker", within: 3) {
            TwoClients.isCot($0, uid: early)
        }

        try await peer.commo.setCryptoKeys(MeshKey.keys(from: next))
        let marker = try share(on: connections)
        try await peer.seen.wait("the peer gets the app's marker under the new key", timeout: 15) {
            TwoClients.isCot($0, uid: marker)
        }
    }

    /// Shares a new marker from the app; its uid.
    private func share(on connections: ServerConnections) throws -> String {
        let uid = "g5-meshkey-\(UUID().uuidString.prefix(8))-marker"
        connections.importCot(TwoClients.marker(uid: uid))
        try connections.share(marker: uid)
        return uid
    }

    /// A ServerConnections over the throwaway keychain, its mesh on lo0 on
    /// MeshTests' ports.
    private func makeConnections() throws -> ServerConnections {
        let mesh = MeshNetwork(settings: MemorySettings(), available: { ["lo0"] })
        mesh.setConfig(MeshTests.config(slot: 4))
        let connections = ServerConnections(settings: MemorySettings(), identities: try XCTUnwrap(keychain).store,
                                            me: .testing(MemorySettings()), mesh: mesh)
        self.connections = connections
        return connections
    }
}
