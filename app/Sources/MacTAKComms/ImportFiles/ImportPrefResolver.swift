// ImportPrefResolver.swift — ATAK 5.5's com.atakmap.android.importfiles.
// sort.ImportPrefResolver (G5, #310): a .pref file, content type "ATAK
// Preferences", MIME application/xml, copied into atak/config/prefs and
// loaded by PreferenceControl.
//
// As 5.5:
// - it matches a ".pref" whose first 8192 characters hold "<preferences"
//   and either "<preference key" or "<entry key"; the same read notes
//   whether the file names a password, a certificate location or the mesh
//   key (anywhere in the text);
// - it always copies (IMPORT_COPY);
// - once sorted, pref_import_pref_action (ALLOW by default) says what
//   happens: ALLOW loads the copy; PROMPT, or a copy named enterprise.pref
//   when the action isn't ALLOW, loads its connections at once and asks
//   "Would you like to apply the configuration from <name>?" before loading
//   the rest; DENY logs and loads nothing;
// - finalizeImport then scrubs each copy that named one of those: in its
//   com.atakmap.app_preferences and cot_streams blocks, every entry whose
//   key contains clientPassword, caPassword, certificateLocation,
//   caLocation or networkMeshKey is removed and the file rewritten. The copy
//   stays; it no longer carries the secrets.
//
// The prompt is the app's (`prompt`): it gets the file's name and answers
// later; with none set, a prompted file's other preferences are not
// loaded. The copy the prompt loads from is a private temporary file, as
// 5.5 copies to its cache directory, deleted after either answer.

import Foundation

public final class ImportPrefResolver: ImportResolver, @unchecked Sendable {
    /// What pref_import_pref_action can be.
    public enum Action: String, CaseIterable, Sendable {
        case allow = "ALLOW", prompt = "PROMPT", deny = "DENY"
    }

    /// Asks whether to apply the named file's configuration; calls back
    /// with the answer, on any thread.
    public typealias Prompt = @Sendable (_ name: String, _ answer: @escaping @Sendable (Bool) -> Void) -> Void

    public static let contentTypePref = "ATAK Preferences"
    public static let mimeTypePref = "application/xml"
    /// The preference key of the import action, and its default.
    public static let actionKey = "pref_import_pref_action"
    public static let defaultAction = Action.allow
    static let enterprisePref = "enterprise.pref"

    private static let matchXML = "<preferences"
    private static let matchXML1 = "<preference key"
    private static let matchXML2 = "<entry key"
    /// isPreference reads one buffer of this many characters.
    static let probeCharacters = 8192
    /// entriesToDelete.
    static let entriesToDelete = ["clientPassword", "caPassword", "certificateLocation", "caLocation",
                                  "networkMeshKey"]
    /// The blocks the scrub looks in.
    private static let scrubbedBlocks: Set = ["com.atakmap.app_preferences", "cot_streams"]

    override public var contentType: String { Self.contentTypePref }
    override public var mimeType: String { Self.mimeTypePref }

    private let control: PreferenceControl
    private let action: @Sendable () -> String?
    private let prompt: Prompt?
    private var containsEntryToDelete = false
    private var prefFilesToCleanup: [URL] = []

    /// `action` reads pref_import_pref_action.
    public init(displayName: String, control: PreferenceControl, action: @escaping @Sendable () -> String?,
                prompt: Prompt?) {
        self.control = control
        self.action = action
        self.prompt = prompt
        super.init(ext: ".pref", destinationDir: control.directory, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        guard let content = Self.leadingText(of: file, characters: Self.probeCharacters) else {
            NSLog("ImportPrefSort: Failed to read .pref stream")
            return false
        }
        let match = content.contains(Self.matchXML)
            && (content.contains(Self.matchXML1) || content.contains(Self.matchXML2))
        if !match { NSLog("ImportPrefSort: Failed to match content from .pref: ") }
        containsEntryToDelete = Self.entriesToDelete.contains { content.contains($0) }
        return match
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        super.beginImport(file, flags: flags.union([.importCopy]))
    }

    override public func onFileSorted(src: URL, dst: URL, flags: Set<SortFlag>) {
        super.onFileSorted(src: src, dst: dst, flags: flags)
        if containsEntryToDelete { prefFilesToCleanup.append(dst.standardizedFileURL) }
        let state = action() ?? Self.defaultAction.rawValue
        if state == Action.allow.rawValue {
            control.loadSettings(named: dst.lastPathComponent)
        } else if state == Action.prompt.rawValue || dst.lastPathComponent == Self.enterprisePref {
            // an enterprise.pref is still offered when importing is turned off
            promptBeforeLoad(dst)
        } else if state == Action.deny.rawValue {
            NSLog("ImportPrefSort: preference importing currently set to deny")
        }
    }

    override public func finalizeImport() {
        super.finalizeImport()
        guard fileSorted else { return }
        for file in prefFilesToCleanup {
            do {
                try Self.scrub(file)
            } catch {
                NSLog("ImportPrefSort: Exception in finalizeImport! \(error)")
            }
        }
    }

    /// promptBeforeLoad: the connections now, the rest if the answer is yes.
    private func promptBeforeLoad(_ dst: URL) {
        let name = dst.lastPathComponent
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("mactak-pref-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Self.copy(dst, to: copy)
        } catch {
            NSLog("ImportPrefSort: error importing the preference file \(name)")
            return
        }
        let control = control
        do {
            try control.loadSettings(Data(contentsOf: copy), name: name, type: .connections)
        } catch {
            NSLog("ImportPrefSort: error importing the preference file \(name)")
        }
        @Sendable func cleanUp() { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        guard let prompt else {
            cleanUp()
            return
        }
        prompt(name) { yes in
            defer { cleanUp() }
            guard yes else {
                NSLog("ImportPrefSort: user rejected importing the preference file \(name)")
                return
            }
            do {
                try control.loadSettings(Data(contentsOf: copy), name: name, type: .other)
            } catch {
                NSLog("ImportPrefSort: error importing the preference file \(name)")
            }
        }
    }

    // MARK: - the scrub

    /// updatePreferenceDocument and writeDocumentToFile: the watched entries
    /// out of the file, the rest of it as it was.
    /// A DOCTYPE or entity declaration is refused, as PreferenceFile
    /// refuses it, and no external entity is ever loaded.
    static func scrub(_ file: URL) throws {
        let data = try Data(contentsOf: file)
        let upper = String(decoding: data, as: UTF8.self).uppercased()
        guard !upper.contains("<!DOCTYPE"), !upper.contains("<!ENTITY") else {
            throw ImportError("\(file.lastPathComponent): a DOCTYPE or entity declaration is not allowed")
        }
        let document = try XMLDocument(data: data, options: [.nodePreserveAll, .nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement() else { return }
        for preference in root.elements(forName: "preference") {
            guard let name = preference.attribute(forName: "name")?.stringValue,
                  scrubbedBlocks.contains(name) else { continue }
            for entry in preference.elements(forName: "entry").reversed() {
                guard let key = entry.attribute(forName: "key")?.stringValue else { continue }
                // contains: cot_streams' keys end in their stream's index
                if entriesToDelete.contains(where: key.contains) { entry.detach() }
            }
        }
        try document.xmlData(options: [.nodePreserveAll]).write(to: file, options: .atomic)
    }
}
