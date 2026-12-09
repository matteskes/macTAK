// IdentityStore+MeshKey.swift — the mesh encryption key (G5, #310) in the
// Keychain, where ATAK 5.5 keeps it in its auth database:
// AtakAuthenticationDatabase.saveCredentials(TYPE_APK_DOWNLOADER,
// "com.atakmap.app.meshkey", "atakuser", key). One generic-password item,
// service "com.atakmap.app.meshkey", account "atakuser". 5.5 saves "" for no
// key; here "" removes the item instead (a file keychain doesn't take empty
// data in an update), and no item reads as no key just as "" does.

import Foundation
import Security

extension IdentityStore {
    static let meshKeyService = "com.atakmap.app.meshkey"
    static let meshKeyAccount = "atakuser"

    /// The saved mesh key; nil when none was ever saved.
    public func meshKey() throws -> String? {
        var query = meshKeyQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw IdentityError("reading the mesh key", status)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Saves the mesh key in place of the one saved before; "" removes it.
    public func saveMeshKey(_ key: String) throws {
        guard !key.isEmpty else {
            let status = SecItemDelete(meshKeyQuery() as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw IdentityError("forgetting the mesh key", status)
            }
            return
        }
        let change = [kSecValueData as String: Data(key.utf8)] as CFDictionary
        var status = SecItemUpdate(meshKeyQuery() as CFDictionary, change)
        if status == errSecItemNotFound {
            var item = meshKeyQuery()
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrLabel as String] = "macTAK mesh encryption key"
            if let keychain { item[kSecUseKeychain as String] = keychain }
            item.removeValue(forKey: kSecMatchSearchList as String)
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw IdentityError("saving the mesh key", status) }
    }

    private func meshKeyQuery() -> [String: Any] {
        var query = searchQuery(kSecClassGenericPassword)
        query[kSecAttrService as String] = Self.meshKeyService
        query[kSecAttrAccount as String] = Self.meshKeyAccount
        return query
    }
}
