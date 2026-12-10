// MeshEncryptionView.swift — 5.5's "Configure AES-256 Mesh Encryption"
// (NetworkConnectionPreferenceFragment, G5 #310) in the mesh settings, and
// its Preference Management setting, "Import Preferences Action".
//
// The dialog is 5.5's: Generate Key, Load Key, Forget Key, with its strings
// (the title's "Encyryption" included). Generate asks for a file name for
// atak/config/prefs, writes the key file and offers to load it; Load picks a
// .pref and loads it with PreferenceControl; Forget sets the key to "".
// macOS adds a Cancel, as an alert needs a way out. The file work is
// MeshKeyFile's (MacTAKComms), which the tests drive.

import AppKit
import MacTAKComms
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MeshEncryptionUI: ObservableObject {
    /// The Mesh Encyryption dialog.
    @Published var asking = false
    /// The file name question, with the key file it will hold.
    @Published var naming = false
    @Published var fileName = ""
    private var document: String?
    /// The Load question, once the key file is saved.
    @Published var saved: URL?

    var connections: ServerConnections?
    var preferences: PreferenceControl?
    var toast: ((String) -> Void)?

    static let title = "Mesh Encyryption"
    static let message = "Enables mesh traffic to be encrypted between devices.   Once encryption mode is set up, "
        + "no plain text traffic will be processed on the mesh network"

    /// Generate Key.
    func generate() {
        do {
            document = MeshKeyFile.document(key: try MeshKeyFile.generateKey())
            fileName = ""
            naming = true
        } catch {
            toast?("error generating key")
        }
    }

    /// The file name's OK.
    func save() {
        guard let document, let preferences else { return }
        switch MeshKeyFile.save(document, name: fileName, in: preferences.directory) {
        case let .saved(file):
            toast?("created key file \(file.lastPathComponent)")
            saved = file
        case .badName:
            toast?("Failed to save, filename invalid")
        case let .failed(why):
            NSLog("macTAK: failed: \(why)")
            toast?("failed to save key")
        }
        self.document = nil
    }

    /// The Load question's message.
    func savedMessage(_ file: URL) -> String {
        "The key has been saved as \(PreferenceControl.directoryName)/\(file.lastPathComponent)"
            + " and can be shared with other TAK devices.   Would you like to load the key?"
    }

    /// Load Key: a .pref, picked.
    func load() {
        let panel = NSOpenPanel()
        panel.title = "Select Mesh Encryption Key to Import"
        panel.message = panel.title
        panel.allowedContentTypes = [UTType(filenameExtension: "pref") ?? .xml]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let preferences {
            // ATAKUtilities.getStartDirectory: the ATAK directory
            panel.directoryURL = preferences.directory.deletingLastPathComponent().deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        readKey(file)
    }

    /// readKey(file).
    func readKey(_ file: URL) {
        guard let preferences else { return }
        if MeshKeyFile.readKey(file, with: preferences) {
            toast?("Mesh Encryption Key Loaded")
        } else {
            toast?("Failed to load Mesh Encryption Key, file does not contain a key")
        }
    }

    /// Forget Key.
    func forget() {
        do { try connections?.setMeshKey("") } catch { NSLog("macTAK: the mesh key wasn't forgotten: \(error)") }
    }
}

/// The preference row and its dialogs.
struct MeshEncryptionRow: View {
    @EnvironmentObject private var ui: MeshEncryptionUI

    var body: some View {
        Button {
            ui.asking = true
        } label: {
            VStack(alignment: .leading) {
                Text("Configure AES-256 Mesh Encryption")
                Text("Allows for management AES-256 encryption of mesh network traffic.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .disabled(ui.preferences == nil)
        .alert(MeshEncryptionUI.title, isPresented: $ui.asking) {
            Button("Generate Key") { ui.generate() }
            Button("Load Key") { ui.load() }
            Button("Forget Key") { ui.forget() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(MeshEncryptionUI.message)
        }
        .alert("File name without extension (atak/config/prefs directory", isPresented: $ui.naming) {
            TextField("", text: $ui.fileName)
            Button("Cancel", role: .cancel) {}
            Button("OK") { ui.save() }
        }
        .alert("Load", isPresented: Binding(get: { ui.saved != nil }, set: { if !$0 { ui.saved = nil } }),
               presenting: ui.saved) { file in
            Button("OK") { ui.readKey(file) }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            Text(ui.savedMessage(file))
        }
    }
}

/// 5.5's preference_management.xml: what importing a .pref does.
struct PreferenceManagementSettings: View {
    @AppStorage(ImportPrefResolver.actionKey) private var action = ImportPrefResolver.defaultAction.rawValue

    var body: some View {
        Form {
            Section("Preference Management") {
                Picker(selection: $action) {
                    Text("Allow").tag(ImportPrefResolver.Action.allow.rawValue)
                    Text("Prompt").tag(ImportPrefResolver.Action.prompt.rawValue)
                    Text("Deny").tag(ImportPrefResolver.Action.deny.rawValue)
                } label: {
                    VStack(alignment: .leading) {
                        Text("Import Preferences Action")
                        Text("Select the action to take when importing a preference file.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding()
    }
}
