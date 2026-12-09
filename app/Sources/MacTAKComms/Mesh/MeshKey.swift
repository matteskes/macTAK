// MeshKey.swift — ATAK 5.5's mesh encryption key (G5, #310): one
// 64-character string, `networkMeshKey`, that becomes commo's two 32-byte
// mesh keys. As 5.5 has it (CommsMapComponent, read at the pin with
// git -C src show 9f6893d:<path>):
//
// - onSharedPreferenceChanged("networkMeshKey"): a value of any length but
//   64 is saved as "", which turns encryption off;
// - rekey(): a saved key of length 64 splits into its first 32 and last 32
//   characters, each as UTF-8 bytes, the auth key and the crypto key; any
//   other saved value means no key.
//
// Length is Java's String.length(), in UTF-16 code units, and the bytes are
// Java's getBytes(UTF-8), which writes a lone surrogate (a half split off
// at character 32) as "?". A key with a non-ASCII character comes out longer
// than 32 bytes, which commo's Java binding refuses, so it sets no key:
// CommoClient.setCryptoKeys does the same. The keys 5.5 generates are
// URL-safe Base64, all ASCII.

import Foundation

public enum MeshKey {
    /// commo's two keys, as rekey() makes them.
    public struct Keys: Equatable, Sendable {
        public let auth: Data
        public let crypto: Data
    }

    /// The length of a key 5.5 takes, in UTF-16 code units.
    public static let length = 64

    /// What 5.5 saves when `networkMeshKey` is set to `value`: the value
    /// when it is 64 long, otherwise "".
    public static func saved(_ value: String) -> String {
        value.utf16.count == length ? value : ""
    }

    /// rekey()'s split of a saved key; nil when there is no key.
    public static func keys(from saved: String?) -> Keys? {
        guard let saved, !saved.isEmpty else { return nil }
        let units = Array(saved.utf16)
        guard units.count == length else { return nil }
        let half = length / 2
        return Keys(auth: javaUTF8(units[..<half]), crypto: javaUTF8(units[half...]))
    }

    /// Java's String.getBytes(UTF-8) of these UTF-16 code units: a lone
    /// surrogate becomes "?".
    static func javaUTF8(_ units: ArraySlice<UInt16>) -> Data {
        var bytes = Data()
        var i = units.startIndex
        while i < units.endIndex {
            let unit = units[i]
            let scalar: Unicode.Scalar?
            if UTF16.isLeadSurrogate(unit), i + 1 < units.endIndex, UTF16.isTrailSurrogate(units[i + 1]) {
                let high = UInt32(unit - 0xD800), low = UInt32(units[i + 1] - 0xDC00)
                scalar = Unicode.Scalar(0x10000 + (high << 10) + low)
                i += 2
            } else {
                scalar = Unicode.Scalar(unit)   // nil for a lone surrogate
                i += 1
            }
            bytes.append(contentsOf: String(Character(scalar ?? "?")).utf8)
        }
        return bytes
    }
}
