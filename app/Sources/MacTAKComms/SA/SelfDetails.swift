// SelfDetails.swift — who this client says it is, and how often (G3.4b).
//
// The self details persist in the settings store under ATAK 5.5's own
// preference keys, so a data package's or device profile's
// locationCallsign, and later any other ATAK preference, lands where ATAK's
// would. Values are strings, as ATAK keeps them. Read at the pin:
//   locationCallsign, locationTeam (default Cyan, ensureValidGroup on load),
//   atakRoleType (Team Member), customRole, customRoleAbbreviation,
//   customRoleUseTypeIcon, locationUnitType (a-f-G-U-C), userRemarks,
//   locationReportingStrategy and the eight rate keys (ReportingRate).
// The uid is not here: it is the device's (DeviceUID), never a preference.
//
// A preference link (G3.2f, TakLink) sets these while the app runs: `take`
// stores its values and reloads every detail, so they go through the
// same rules as at launch.

import Combine
import Foundation

@MainActor
public final class SelfDetails: ObservableObject {
    public let uid: String

    // Each is empty only until `reload` reads it, in init.
    @Published public var callsign = "" { didSet { if callsign != oldValue { changed() } } }
    @Published public var team = "" { didSet { if team != oldValue { changed() } } }
    @Published public var role = "" { didSet { if role != oldValue { changed() } } }
    @Published public var customRole = "" { didSet { if customRole != oldValue { changed() } } }
    @Published public var customRoleAbbreviation = "" {
        didSet { if customRoleAbbreviation != oldValue { changed() } }
    }
    @Published public var useTypeIcon = false { didSet { if useTypeIcon != oldValue { changed() } } }
    @Published public var unitType = "" { didSet { if unitType != oldValue { changed() } } }
    @Published public var remarks = "" { didSet { if remarks != oldValue { changed() } } }
    @Published public var reporting = ReportingRate.Settings.atak {
        didSet { if reporting != oldValue { changed() } }
    }

    /// Called after every change, once it is saved.
    public var onChange: (@MainActor (SelfDetails) -> Void)?

    /// ATAK's roles (RoleSelector, roles/roles.sqlite's defaults).
    public static let roles = ["Team Member", "Team Lead", "HQ", "Sniper", "Medic", "Forward Observer", "RTO", "K9"]

    private let settings: SettingsStore
    /// While `reload` sets the details: nothing is saved or told until it is done.
    private var loading = false

    enum Key {
        static let callsign = "locationCallsign", team = "locationTeam", role = "atakRoleType"
        static let customRole = "customRole", customRoleAbbreviation = "customRoleAbbreviation"
        static let useTypeIcon = "customRoleUseTypeIcon", unitType = "locationUnitType", remarks = "userRemarks"
        static let strategy = "locationReportingStrategy"
        /// G3.2d's placeholder, read once if locationCallsign isn't set.
        static let legacyCallsign = "mactak.callsign"
    }

    public init(settings: SettingsStore, uid: String) {
        self.settings = settings
        self.uid = uid
        reload()
        save()
    }

    /// Reads every detail from the settings, through the rules a launch
    /// reads them by, without saving or telling on the way.
    private func reload() {
        loading = true
        defer { loading = false }
        load()
    }

    private func load() {
        func string(_ key: String) -> String? { settings.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 } }
        callsign = string(Key.callsign) ?? string(Key.legacyCallsign) ?? "MACTAK-\(uid.suffix(4).uppercased())"
        team = GroupDetail.validTeam(string(Key.team) ?? GroupDetail.defaultTeam)
        role = string(Key.role) ?? GroupDetail.defaultRole
        customRole = string(Key.customRole) ?? ""
        customRoleAbbreviation = string(Key.customRoleAbbreviation) ?? ""
        useTypeIcon = string(Key.useTypeIcon) == "true"
        unitType = string(Key.unitType) ?? SelfEvent.defaultType
        remarks = string(Key.remarks) ?? ""
        reporting = Self.loadReporting(string)
    }

    /// Whether `key` is one of ATAK's preferences kept here.
    public static func keeps(_ key: String) -> Bool { preferenceKeys.contains(key) }

    /// A link's preferences split into those kept here and the others.
    public static func sort(_ preferences: [TakLink.Preference])
        -> (kept: [TakLink.Preference], unused: [TakLink.Preference]) {
        (preferences.filter { keeps($0.key) }, preferences.filter { !keeps($0.key) })
    }

    private static let preferenceKeys = Set([Key.callsign, Key.team, Key.role, Key.customRole,
                                             Key.customRoleAbbreviation, Key.useTypeIcon, Key.unitType,
                                             Key.remarks, Key.strategy] + rateKeys.map(\.0))

    /// Sets the preferences kept here, as a preference link sets them
    /// (TakLink), and leaves the others alone. The values are stored first
    /// and every detail is read again: a save between two of them would
    /// write the old second one back over the link's.
    public func take(_ preferences: [TakLink.Preference]) {
        let kept = Self.sort(preferences).kept
        guard !kept.isEmpty else { return }
        for preference in kept { settings.set(preference.value.text, forKey: preference.key) }
        reload()
        changed()
    }

    /// PREFERENCES_LOADED (G5, #310): a loaded .pref may have set any of
    /// them, so all are read again, then saved and told as a change.
    public func reloadPreferences() {
        reload()
        changed()
    }

    /// The self-SA's identity from these details.
    public func apply(to event: inout SelfEvent) {
        event.callsign = callsign
        event.type = unitType
        event.remarks = remarks.isEmpty ? nil : remarks
        event.group = GroupDetail(team: team, role: role,
                                  customRole: customRole.isEmpty ? nil : customRole,
                                  customRoleAbbreviation: customRoleAbbreviation.isEmpty ? nil : customRoleAbbreviation,
                                  displayAsSymbologyGraphic: useTypeIcon)
    }

    private func changed() {
        guard !loading else { return }
        save()
        onChange?(self)
    }

    private func save() {
        settings.set(callsign, forKey: Key.callsign)
        settings.set(team, forKey: Key.team)
        settings.set(role, forKey: Key.role)
        settings.set(customRole, forKey: Key.customRole)
        settings.set(customRoleAbbreviation, forKey: Key.customRoleAbbreviation)
        settings.set(useTypeIcon ? "true" : "false", forKey: Key.useTypeIcon)
        settings.set(unitType, forKey: Key.unitType)
        settings.set(remarks, forKey: Key.remarks)
        settings.set(reporting.strategy.rawValue, forKey: Key.strategy)
        for (key, path) in Self.rateKeys { settings.set(String(reporting[keyPath: path]), forKey: key) }
    }

    static let rateKeys: [(String, WritableKeyPath<ReportingRate.Settings, Int>)] = [
        ("constantReportingRateUnreliable", \.constantUnreliable),
        ("constantReportingRateReliable", \.constantReliable),
        ("dynamicReportingRateStationaryUnreliable", \.dynamicStationaryUnreliable),
        ("dynamicReportingRateMinUnreliable", \.dynamicMinUnreliable),
        ("dynamicReportingRateMaxUnreliable", \.dynamicMaxUnreliable),
        ("dynamicReportingRateStationaryReliable", \.dynamicStationaryReliable),
        ("dynamicReportingRateMinReliable", \.dynamicMinReliable),
        ("dynamicReportingRateMaxReliable", \.dynamicMaxReliable),
    ]

    /// ATAK falls back to the default for a rate that isn't a number or is
    /// negative; so does this.
    private static func loadReporting(_ string: (String) -> String?) -> ReportingRate.Settings {
        var r = ReportingRate.Settings.atak
        r.strategy = string(Key.strategy).flatMap(ReportingRate.Strategy.init(rawValue:)) ?? .dynamic
        for (key, path) in rateKeys {
            if let value = string(key).flatMap(Int.init), value >= 0 { r[keyPath: path] = value }
        }
        return r
    }
}
