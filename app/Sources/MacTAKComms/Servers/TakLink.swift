// TakLink.swift — a tak:// link, as ATAK 5.5 reads one (G3.2f).
//
// ATAK takes every tak:// URI (AndroidManifest's VIEW filter) and
// broadcasts it as ONSTART_URI; each receiver matches on host + path. Read
// at the pin (git -C src show 9f6893d:<path>):
//
//   CotMapComponent     com.atakmap.app/enroll?host=&username=&token=
//                       asks, then CertificateEnrollmentClient
//                       .onEnrollmentOk(host, "", host, username, token):
//                       a quick connect with the token as the password
//   PreferenceControl   com.atakmap.app/preference?keyN=&typeN=&valueN=
//                       asks, then sets each preference by its type:
//                       string (also when no type is given), boolean,
//                       integer or long, in any case. Another type sets
//                       nothing. A value that doesn't parse is false or 0
//                       (Parsers).
//
// A query value reads as Android's Uri.getQueryParameter reads it: the
// first one under its name, percent-decoded, with "+" a space.
//
// Unlike 5.5:
// - A link that can't be used is an error with its reason. 5.5 drops an
//   enroll link that lacks a part without a word, and asks about a
//   preference link that sets nothing.
// - 5.5 logs the whole URI. Nothing here prints the token.
// - com.atakmap.app/import (ImportExportMapComponent) isn't read yet.

import Foundation

/// Why a tak:// link can't be used.
public struct TakLinkError: Error, CustomStringConvertible, Equatable {
    public let description: String
    init(_ description: String) { self.description = description }
}

public enum TakLink: Sendable, Equatable {
    case enroll(Enrollment)
    case preferences([Preference])

    public struct Enrollment: Sendable, Equatable, CustomStringConvertible {
        /// As a quick connect's address: a host, optionally with a port
        /// and a proto (ConnectString(quickConnect:)).
        public let host: String
        public let username: String
        public let token: String

        public var description: String { "enroll as \(username) with \(host) (token set)" }
    }

    public struct Preference: Sendable, Equatable {
        public let key: String
        public let value: Value

        public init(key: String, value: Value) {
            self.key = key
            self.value = value
        }
    }

    public enum Value: Sendable, Equatable {
        case string(String)
        case boolean(Bool)
        case integer(Int32)
        case long(Int64)

        /// The value as the settings keep every ATAK preference: a string.
        public var text: String {
            switch self {
            case let .string(text): text
            case let .boolean(flag): flag ? "true" : "false"
            case let .integer(number): String(number)
            case let .long(number): String(number)
            }
        }
    }

    private static let scheme = "tak"
    private static let enrollTarget = "com.atakmap.app/enroll"
    private static let preferenceTarget = "com.atakmap.app/preference"

    public init(_ url: URL) throws {
        guard url.scheme?.lowercased() == Self.scheme else {
            throw TakLinkError("not a tak:// link")
        }
        let target = (url.host ?? "") + url.path
        let query = Query(url)
        switch target {
        case Self.enrollTarget: self = .enroll(try Self.enrollment(query))
        case Self.preferenceTarget: self = .preferences(try Self.preferences(query))
        default: throw TakLinkError("macTAK doesn't open tak://\(target) links")
        }
    }

    private static func enrollment(_ query: Query) throws -> Enrollment {
        let host = query["host"] ?? "", username = query["username"] ?? "", token = query["token"] ?? ""
        let missing = [("host", host), ("username", username), ("token", token)].filter { $0.1.isEmpty }.map(\.0)
        guard missing.isEmpty else {
            throw TakLinkError("the enrollment link has no \(missing.joined(separator: ", "))")
        }
        return Enrollment(host: host, username: username, token: token)
    }

    /// PreferenceControl.generateUserRequest: every `key…` parameter, with
    /// the `type…` and `value…` that share its postfix. Like 5.5, an empty
    /// key is still a key: only a missing key or value is skipped.
    private static func preferences(_ query: Query) throws -> [Preference] {
        let preferences = query.names.filter { $0.hasPrefix("key") }.compactMap { name -> Preference? in
            let postfix = name.replacingOccurrences(of: "key", with: "")
            guard let key = query[name], let text = query["value" + postfix],
                  let value = Value(type: query["type" + postfix] ?? "string", text: text) else { return nil }
            return Preference(key: key, value: value)
        }
        guard !preferences.isEmpty else { throw TakLinkError("the preference link sets no preferences") }
        return preferences
    }
}

extension TakLink.Value {
    /// `text` as a preference of `type`; nil for a type 5.5 doesn't set.
    /// Numbers and booleans parse as Parsers does: trimmed, and false or 0
    /// when they aren't one.
    init?(type: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type.lowercased() {
        case "string": self = .string(text)
        case "boolean": self = .boolean(trimmed.lowercased() == "true")
        case "integer": self = .integer(Int32(trimmed) ?? 0)
        case "long": self = .long(Int64(trimmed) ?? 0)
        default: return nil
        }
    }
}

/// A URI's query as Android's Uri reads it.
private struct Query {
    private let parameters: [(name: String, value: String)]

    init(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems ?? []
        parameters = items.map { item in
            (name: Self.decoded(item.name),
             value: Self.decoded((item.value ?? "").replacingOccurrences(of: "+", with: " ")))
        }
    }

    /// The parameters' names in the query's order, each once.
    var names: [String] {
        var seen: Set<String> = []
        return parameters.map(\.name).filter { seen.insert($0).inserted }
    }

    subscript(name: String) -> String? { parameters.first { $0.name == name }?.value }

    private static func decoded(_ text: String) -> String { text.removingPercentEncoding ?? text }
}
