// PreferenceControl.swift — ATAK 5.5's com.atakmap.app.preferences.
// PreferenceControl, its loading half (G5, #310), read at the pin
// (git -C src show 9f6893d:atak/ATAK/app/src/main/java/com/atakmap/app/
// preferences/PreferenceControl.java).
//
// loadSettings(InputStream, type), as 5.5:
// - the cot_inputs, cot_outputs and cot_streams blocks are connections
//   (LOAD_CONNECTION_PREFERENCES), every other block is preferences
//   (LOAD_OTHER_PREFERENCES); LOAD_ALL_PREFERENCES takes both;
// - a preference block named com.atakmap.app_preferences, civ_ or fvey_ is
//   the default preferences; any other name is a preference group of its
//   own;
// - each <entry>'s key is decoded (" ' < > &), and
//   its value is stored by its class: String (decoded), Boolean, Integer,
//   Float, Long, or a Set class's <element> children (decoded); another
//   class is skipped; the keys stored are returned;
// - a WriteOncePreferences key (exclusiveConnection) already set is kept;
// - each entry is written as it is read: a value that doesn't parse throws
//   with the entries before it already stored, and nothing after it, the
//   connections included, is loaded;
// - each connection, by count and index, becomes one addInput, addOutput
//   or addStream with 5.5's bundle; then PREFERENCES_LOADED is posted.
//
// Not as 5.5:
// - macTAK keeps every ATAK preference as a string in its settings store
//   (TakLink.Value.text): a Boolean as "true"/"false", a number as its
//   digits, a set as an array of strings. The default preferences take the
//   key itself; another group's keys are kept as "<group>/<key>".
// - networkMeshKey goes to the Keychain (part a, #357), not the settings:
//   `keyHandlers` takes a key's string instead of the store. The passwords
//   (clientPassword, caPassword) are not stored at all: macTAK keeps no
//   password in UserDefaults. Both are still returned as loaded.
// - a connection that names no certificate of its own gets the file's
//   default ones (Connection.withCertificates), as DataPackage reads them.
// - addStream is the app's (ServerConnections.addStream). macTAK has no
//   CoT inputs or outputs besides its mesh (MeshConfig), so a cot_inputs or
//   cot_outputs connection is logged and dropped; 5.5's saveInputOutput
//   (for before CotMapComponent loads) has no use either, as the app sets
//   addConnection before anything is imported.

import Foundation

public final class PreferenceControl: @unchecked Sendable {
    /// LOAD_ALL_PREFERENCES, LOAD_CONNECTION_PREFERENCES,
    /// LOAD_OTHER_PREFERENCES.
    public enum LoadType: Sendable {
        case all, connections, other

        var connections: Bool { self != .other }
        var others: Bool { self != .connections }
    }

    /// One connection, as loadSettings bundles it for addInput, addOutput
    /// or addStream.
    public struct Connection: Sendable, Equatable {
        /// cot_inputs, cot_outputs or cot_streams.
        public var group: String
        public var connectString: String?
        public var description: String?
        public var enabled: Bool
        public var useAuth: Bool
        public var compress: Bool
        public var cacheCreds: String?
        public var caPassword: String?
        public var clientPassword: String?
        public var caLocation: String?
        public var certificateLocation: String?
        public var enrollForCertificateWithTrust: Bool
        /// Only when the file has it.
        public var enrollUseTrust: Bool?
        /// -1 when the file has none.
        public var expiration: Int64

        /// The file's default certificates (its app_preferences' caLocation,
        /// caPassword, certificateLocation and clientPassword) for a
        /// connection that names none of its own, as ImportCertResolver
        /// gives them in 5.5 and DataPackage does in macTAK.
        func withCertificates(from defaults: [String: String]) -> Connection {
            var c = self
            if c.caLocation?.isEmpty ?? true, let location = defaults["caLocation"] {
                c.caLocation = location
                c.caPassword = c.caPassword ?? defaults["caPassword"]
            }
            if c.certificateLocation?.isEmpty ?? true, let location = defaults["certificateLocation"] {
                c.certificateLocation = location
                c.clientPassword = c.clientPassword ?? defaults["clientPassword"]
            }
            return c
        }
    }

    /// A value that doesn't parse as its class says (5.5's
    /// NumberFormatException), or a missing attribute (its
    /// NullPointerException).
    public struct LoadError: Error, CustomStringConvertible, Equatable {
        public let description: String
    }

    /// DIRNAME: FileSystemUtils.CONFIG_DIRECTORY + "/prefs".
    public static let directoryName = "config/prefs"
    /// DEFAULT_PREFERENCES_NAME: the package name + "_preferences".
    public static let defaultPreferencesName = "com.atakmap.app_preferences"
    /// The block names 5.5 reads as the default preferences.
    static let defaultPreferenceNames: Set = [
        "com.atakmap.app_preferences", "com.atakmap.civ_preferences", "com.atakmap.fvey_preferences",
    ]
    /// WriteOncePreferences.
    public static let writeOncePreferences: Set = ["exclusiveConnection"]
    /// The keys macTAK stores nowhere (passwords).
    static let unstoredKeys: Set = ["clientPassword", "caPassword"]
    /// "com.atakmap.app.PREFERENCES_LOADED".
    public static let preferencesLoaded = Notification.Name("com.atakmap.app.PREFERENCES_LOADED")
    static let connectionGroups = ["cot_inputs", "cot_outputs", "cot_streams"]

    private let settings: SettingsStore
    /// DIRPATH: atak/config/prefs.
    public let directory: URL
    /// addInput, addOutput or addStream, by the connection's group.
    public var addConnection: (@Sendable (Connection) -> Void)?
    /// Default preferences kept somewhere other than the settings, by key.
    public var keyHandlers: [String: @Sendable (String) -> Void] = [:]
    /// Toast.LENGTH_SHORT.
    public var toast: (@Sendable (String) -> Void)?

    public init(settings: SettingsStore, atakDir: URL) {
        self.settings = settings
        directory = atakDir.appendingPathComponent(Self.directoryName, isDirectory: true)
    }

    // MARK: - loading

    /// loadSettings(path, bCheckConnection): a file in the prefs directory,
    /// by name; errors are logged. (5.5's connection check has nothing to
    /// wait for here: the app's CoT service is up before anything loads.)
    public func loadSettings(named name: String) {
        guard name != "<none>" else { return }
        let file = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else {
            NSLog("PreferenceControl: File not found: \(file.path)")
            toast?("File not found")
            return
        }
        _ = loadSettings(file: file)
    }

    /// loadSettings(File): every preference in `file`; the keys loaded, or
    /// none when it fails (logged).
    public func loadSettings(file: URL) -> [String] {
        NSLog("PreferenceControl: Loading settings: \(file.path)")
        do {
            return try loadSettings(Data(contentsOf: file), name: file.lastPathComponent)
        } catch {
            NSLog("PreferenceControl: Failed to parse: \(file.path): \(error)")
            return []
        }
    }

    /// loadSettings(InputStream, type): the keys loaded.
    @discardableResult
    public func loadSettings(_ data: Data, name: String, type: LoadType = .all) throws -> [String] {
        let file = try PreferenceFile(data: data, name: name)
        var loaded: [String] = []
        var connections: [String: [String: String]] = [:]
        for block in file.blocks {
            if Self.connectionGroups.contains(block.name) {
                guard type.connections else { continue }
                // loadConnectionHolder: a later block of the same group adds to it
                for item in block.items {
                    guard let key = item.key else { throw LoadError(description: "an entry with no key") }
                    connections[block.name, default: [:]][key] = item.value
                }
            } else if type.others {
                try load(block, into: &loaded)
            }
        }
        if type.connections {
            let defaults = Self.defaultPreferenceNames.lazy.compactMap(file.block(named:)).first?.entries ?? [:]
            for group in Self.connectionGroups {
                guard let mapping = connections[group] else { continue }
                try Self.connections(group, mapping) { add($0.withCertificates(from: defaults)) }
            }
        }
        NotificationCenter.default.post(name: Self.preferencesLoaded, object: self)
        return loaded
    }

    /// loadSettings(Node, name, retval): one preference block.
    private func load(_ block: PreferenceFile.Block, into loaded: inout [String]) throws {
        let isDefault = Self.defaultPreferenceNames.contains(block.name)
        for item in block.items {
            guard let rawKey = item.key, let className = item.className else {
                throw LoadError(description: "\(block.name): an entry with no key or class")
            }
            let key = Self.decode(rawKey)
            let storeKey = isDefault ? key : block.name + "/" + key
            if Self.writeOncePreferences.contains(key) && settings.string(forKey: storeKey) != nil {
                NSLog("PreferenceControl: Skipping WriteOncePreference \(key)")
                continue
            }
            guard let value = try Self.value(of: item, className: className) else { continue }
            loaded.append(key)
            if isDefault, let handler = keyHandlers[key] {
                handler(value.text)
            } else if !(isDefault && Self.unstoredKeys.contains(key)) {
                settings.set(value.stored, forKey: storeKey)
            }
        }
    }

    /// What an entry holds, by its class; nil for a class 5.5 skips.
    private enum Value {
        case text(String)
        case set([String])

        var text: String {
            switch self {
            case let .text(text): text
            case let .set(elements): elements.joined(separator: ",")
            }
        }

        var stored: Any {
            switch self {
            case let .text(text): text
            case let .set(elements): elements
            }
        }
    }

    private static func value(of item: PreferenceFile.Item, className: String) throws -> Value? {
        let raw = item.value
        func bad() -> LoadError { LoadError(description: "For input string: \"\(raw)\" (\(className))") }
        switch className {
        case "class java.lang.String":
            return .text(decode(raw))
        case "class java.lang.Boolean":
            return .text(raw.lowercased() == "true" ? "true" : "false")
        case "class java.lang.Integer":
            guard let number = Int32(raw) else { throw bad() }
            return .text(String(number))
        case "class java.lang.Float":
            guard let number = javaFloat(raw) else { throw bad() }
            return .text(String(number))
        case "class java.lang.Long":
            guard let number = Int64(raw) else { throw bad() }
            return .text(String(number))
        default:
            guard isSetClass(className) else { return nil }
            // a HashSet: no order, so macTAK keeps it sorted, once each
            return .set(Array(Set(item.elements.map(decode))).sorted())
        }
    }

    /// Float.parseFloat: surrounding whitespace and an f or d suffix allowed.
    static func javaFloat(_ raw: String) -> Float? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = text.last, "fFdD".contains(last) { text.removeLast() }
        return Float(text)
    }

    /// isSetClass: the classes implementing java.util.Set an ATAK file can
    /// name (5.5 asks Class.forName).
    static func isSetClass(_ className: String) -> Bool {
        let name = className.hasPrefix("class ") ? String(className.dropFirst(6)) : className
        return setClasses.contains(name)
    }

    private static let setClasses: Set = [
        "java.util.Set", "java.util.HashSet", "java.util.LinkedHashSet", "java.util.TreeSet",
        "java.util.SortedSet", "java.util.NavigableSet", "java.util.AbstractSet",
        "java.util.concurrent.CopyOnWriteArraySet", "java.util.concurrent.ConcurrentSkipListSet",
    ]

    /// decode: the five escapes 5.5's encode writes, back to characters.
    static func decode(_ v: String) -> String {
        v.replacingOccurrences(of: "\\u0022", with: "\"")
            .replacingOccurrences(of: "\\u0027", with: "'")
            .replacingOccurrences(of: "\\u003c", with: "<")
            .replacingOccurrences(of: "\\u003e", with: ">")
            .replacingOccurrences(of: "\\u0026", with: "&")
    }

    // MARK: - connections

    /// One group's connections, by its count, each given to `each` as it is
    /// read (a bad one throws after those before it went); none when it has
    /// no count.
    static func connections(_ group: String, _ mapping: [String: String],
                            each: (Connection) -> Void) throws {
        guard let countString = mapping["count"], !countString.isEmpty else { return }
        guard let count = Int32(countString) else {
            throw LoadError(description: "For input string: \"\(countString)\" (\(group) count)")
        }
        NSLog("PreferenceControl: Loading \(count) connections")
        for j in 0..<max(0, Int(count)) {
            let expiration: Int64
            if let exp = mapping["expiration\(j)"] {
                guard let value = Int64(exp) else {
                    throw LoadError(description: "For input string: \"\(exp)\" (\(group) expiration\(j))")
                }
                expiration = value
            } else {
                expiration = -1
            }
            each(Connection(group: group, connectString: mapping["connectString\(j)"],
                              description: mapping["description\(j)"],
                              enabled: javaBoolean(mapping["enabled\(j)"]),
                              useAuth: javaBoolean(mapping["useAuth\(j)"]),
                              compress: javaBoolean(mapping["compress\(j)"]),
                              cacheCreds: mapping["cacheCreds\(j)"],
                              caPassword: mapping["caPassword\(j)"],
                              clientPassword: mapping["clientPassword\(j)"],
                              caLocation: mapping["caLocation\(j)"],
                              certificateLocation: mapping["certificateLocation\(j)"],
                              enrollForCertificateWithTrust: javaBoolean(mapping["enrollForCertificateWithTrust\(j)"]),
                              enrollUseTrust: mapping["enrollUseTrust\(j)"].map { javaBoolean($0) },
                              expiration: expiration))
        }
    }

    /// Boolean.parseBoolean: "true" in any case; anything else, or none, false.
    static func javaBoolean(_ text: String?) -> Bool { text?.lowercased() == "true" }

    private func add(_ connection: Connection) {
        NSLog("PreferenceControl: Loading \(connection.group) connection \(connection.connectString ?? "null")")
        addConnection?(connection)
    }

    // MARK: - the default preferences, read back

    /// A default preference as macTAK keeps it.
    public func string(forKey key: String) -> String? { settings.string(forKey: key) }
}
