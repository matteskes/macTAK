// MeshKeyFile.swift — ATAK 5.5's mesh key file, from
// NetworkConnectionPreferenceFragment (G5, #310): what Generate Key writes
// and Load Key reads.
//
// generateKey: 256 SecureRandom bytes, Base64 URL_SAFE|NO_WRAP, characters
// 12 to 76 of that as networkMeshKey in a .pref of one entry. The name the
// user gives is trimmed and must come through sanitizeFilename unchanged;
// the file is atak/config/prefs/<name>.pref, written over one already
// there. readKey: PreferenceControl.loadSettings(file) straight, not
// through ImportPrefResolver, so no copy and no scrub; it loaded a key when
// networkMeshKey is among the keys loaded.

import Foundation
import Security

public enum MeshKeyFile {
    /// What saving a generated key came to.
    public enum Saved: Equatable, Sendable {
        case saved(URL)
        /// The name changed when sanitized (5.5's failed_save_bad_filename).
        case badName
        case failed(String)
    }

    /// The generated key's 64 characters.
    public static func generateKey() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 256)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw IdentityError("no random bytes for a mesh key")
        }
        let urlSafe = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return String(Array(urlSafe)[12..<76])
    }

    /// The file generateKey writes for `key`.
    public static func document(key: String) -> String {
        "<?xml version='1.0' standalone='yes'?>\n" +
            "<preferences>\n" +
            "\t<preference version='1' name='com.atakmap.app_preferences'>\n" +
            "\t\t<entry key='networkMeshKey' class='class java.lang.String'>" +
            key + "</entry>\n" +
            "\t</preference>\n" +
            "</preferences>\n"
    }

    /// generateKey's OK: `document` saved as <name>.pref in `directory`.
    public static func save(_ document: String, name: String, in directory: URL) -> Saved {
        let inputText = name.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20)))
        let fname = FileNames.sanitizeFilename(inputText)
        guard inputText == fname else { return .badName }
        let file = directory.appendingPathComponent(fname + ".pref")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(document.utf8).write(to: file)
            return .saved(file)
        } catch {
            return .failed(String(describing: error))
        }
    }

    /// readKey: whether loading `file` loaded a mesh key.
    public static func readKey(_ file: URL, with control: PreferenceControl) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return false }
        return control.loadSettings(file: file).contains("networkMeshKey")
    }
}
