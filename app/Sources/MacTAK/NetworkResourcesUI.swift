// NetworkResourcesUI.swift — the app side of ATAK 5.5's remote import
// (G4.1d):
//
// - AddEditResource, as a sheet over the map: "Add KML Network Link
//   Resource" or "Add Remote File Resource" from the Import Manager's KML
//   Link and HTTP URL, "Edit …" from a row's Edit, and an imported link's
//   dialog (shown as new, its name fixed). Its fields: the status (green
//   when the file is here), Import (a .kml or .xml of links, when adding),
//   Name (letters, digits, spaces, '_' and '.'), URL with its history,
//   Auto Refresh and its interval in seconds (300 when first ticked),
//   Remove Local Content Upon Shutdown, and when editing the type, MD5,
//   path and time (GMT). Cancel asks first unless nothing changed. Add or
//   Update checks the form (a toast says what's wrong), applies it
//   (NetworkResources.commit), says what 5.5 says, and opens Network
//   Resources;
// - the toasts (Toast.LENGTH_LONG, 3.5 s);
// - AtakAuthenticatedConnectionCallback's "Login to <host>" for a site's
//   basic auth: the reason for a 401 or 403, the saved user name, a
//   password with Show Password, Login or Cancel. A host the user cancels
//   isn't asked again this session.

import AppKit
import MacTAKComms
import MacTAKCot
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class NetworkResourcesPresenter: ObservableObject, NetworkResourcesUI {
    struct Request: Identifiable {
        let id = UUID()
        let resource: RemoteResource?
        let kind: RemoteResource.Kind
        let forceUpdate: Bool
    }

    @Published var editing: Request?
    @Published private(set) var toastText: String?
    private var toasts = 0
    /// Opens the Overlay Manager at Network Resources.
    var openList: (() -> Void)?
    weak var resources: NetworkResources?

    func editResource(_ resource: RemoteResource?, kind: RemoteResource.Kind, forceUpdate: Bool) {
        editing = Request(resource: resource, kind: kind, forceUpdate: forceUpdate)
    }

    func toast(_ text: String) {
        toasts += 1
        let mine = toasts
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            MainActor.assumeIsolated {
                if self?.toasts == mine { self?.toastText = nil }
            }
        }
    }

    func openNetworkResources() { openList?() }

    // MARK: - the dialog's outcome

    /// After Add or Update: 5.5's message, then the list.
    func finish(_ outcome: NetworkResources.Outcome) {
        switch outcome {
        case .unchanged, .saved, .failed:
            break
        case .added(let message):
            Self.inform("Adding Resource", message)
        case .editNotice(let message):
            Self.inform("Editing Resource", message)
        case .confirmDisable(let message, let onOK):
            let alert = NSAlert()
            alert.messageText = "Editing Resource"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { onOK() }
        }
        openNetworkResources()
    }

    private static func inform(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - basic auth

    /// Hosts the user declined this session.
    private var cancelledHosts = Set<String>()

    /// getBasicAuth: the user's login for `url`'s host, or nil.
    func login(_ url: URL, previousStatus: Int, saved: (user: String, password: String)?)
        -> (user: String, password: String)? {
        let site = url.host ?? ""
        guard !cancelledHosts.contains(site) else { return nil }
        let alert = NSAlert()
        alert.messageText = "Login to \(site)"
        switch previousStatus {
        case 401:
            alert.informativeText = "The server has refused the connection because the username or password is "
                + "not correct.\n\n" + Self.codeMessage(previousStatus)
        case 403:
            alert.informativeText = "The server has refused the connection because the user may not have the "
                + "appropriate permissions.\n\n" + Self.codeMessage(previousStatus)
        default:
            break
        }
        let user = NSTextField(string: saved?.user ?? "")
        user.placeholderString = "username"
        let secure = NSSecureTextField(string: saved?.password ?? "")
        secure.placeholderString = "password"
        let plain = NSTextField(string: saved?.password ?? "")
        plain.isHidden = true
        let show = NSButton(checkboxWithTitle: "Show Password", target: nil, action: nil)
        // a saved password can't be shown until it is cleared
        show.isEnabled = (saved?.password ?? "").isEmpty
        let toggle = ShowPassword(secure: secure, plain: plain)
        show.target = toggle
        show.action = #selector(ShowPassword.flip(_:))
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Username:"), user],
                                      [NSTextField(labelWithString: "Password:"), secure],
                                      [NSView(), plain], [NSView(), show]])
        grid.column(at: 1).width = 220
        grid.frame = NSRect(x: 0, y: 0, width: 320, height: 110)
        alert.accessoryView = grid
        alert.addButton(withTitle: "Login")
        alert.addButton(withTitle: "Cancel")
        let answer = withExtendedLifetime(toggle) { alert.runModal() }
        guard answer == .alertFirstButtonReturn else {
            cancelledHosts.insert(site)
            return nil
        }
        let password = plain.isHidden ? secure.stringValue : plain.stringValue
        return (user.stringValue.trimmingCharacters(in: .whitespaces), password.trimmingCharacters(in: .whitespaces))
    }

    private static func codeMessage(_ status: Int) -> String {
        "Error \(status) - If you believe this is an error and do not have login credentials, click 'Cancel'.   "
            + "Please notify the server administrator."
    }

    @MainActor private final class ShowPassword: NSObject {
        let secure: NSSecureTextField
        let plain: NSTextField
        init(secure: NSSecureTextField, plain: NSTextField) { self.secure = secure; self.plain = plain }

        @objc func flip(_ sender: NSButton) {
            if sender.state == .on {
                plain.stringValue = secure.stringValue
                plain.isHidden = false
                secure.isHidden = true
            } else {
                secure.stringValue = plain.stringValue
                secure.isHidden = false
                plain.isHidden = true
            }
        }
    }
}

/// The sheet and the toast, over the map.
struct NetworkResourcesUIModifier: ViewModifier {
    @ObservedObject var presenter: NetworkResourcesPresenter

    func body(content: Content) -> some View {
        content
            .sheet(item: $presenter.editing) { request in
                if let resources = presenter.resources {
                    AddEditResourceView(request: request, resources: resources, presenter: presenter)
                }
            }
            .overlay(alignment: .bottom) {
                if let text = presenter.toastText {
                    Text(text)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 40)
                        .transition(.opacity)
                }
            }
    }
}

/// AddEditResource.
struct AddEditResourceView: View {
    let request: NetworkResourcesPresenter.Request
    let resources: NetworkResources
    @ObservedObject var presenter: NetworkResourcesPresenter
    @Environment(\.dismiss) private var dismiss
    @State private var form = NetworkResources.Form()
    @State private var problem: String?
    @State private var confirmingCancel = false
    @State private var showingHistory = false

    /// _isUpdate: editing a resource, not adding (an import is an add).
    private var isUpdate: Bool { request.resource != nil && !request.forceUpdate }
    private var populated: Bool { request.resource != nil }
    private var isKML: Bool { RemoteResource.isKML(request.kind.rawValue) }

    private var title: String {
        switch (isUpdate || request.forceUpdate, isKML) {
        case (true, true): "Edit KML Network Link Resource"
        case (true, false): "Edit Remote File Resource"
        case (false, true): "Add KML Network Link Resource"
        case (false, false): "Add Remote File Resource"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if populated {
                    Image(systemName: "circle.fill").foregroundStyle(downloaded ? .green : .red)
                }
                Text(title).font(.headline)
                Spacer()
                if !isUpdate {
                    Button { importLinks() } label: { Image(systemName: "square.and.arrow.down") }
                        .help("Import KML Network Link")
                }
            }
            Form {
                TextField("Name", text: Binding(get: { form.name }, set: {
                    form.name = String($0.filter(NetworkResources.nameAccepts))
                }))
                .disabled(populated)
                HStack {
                    TextField("URL", text: $form.url)
                    if !populated {
                        Button { showingHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                            .help("URL History")
                            .popover(isPresented: $showingHistory) { history }
                    }
                }
                HStack {
                    Toggle("Auto Refresh", isOn: Binding(get: { form.autoRefresh }, set: { on in
                        form.autoRefresh = on
                        if on && form.interval.isEmpty { form.interval = String(NetworkLinks.defaultIntervalSeconds) }
                    }))
                    Text("Interval:").foregroundStyle(form.autoRefresh ? .primary : .secondary)
                    TextField("", text: $form.interval).frame(width: 70).disabled(!form.autoRefresh)
                    Text("seconds").foregroundStyle(form.autoRefresh ? .primary : .secondary)
                }
                Toggle("Remove Local Content Upon Shutdown", isOn: $form.deleteOnShutdown)
                if populated, let r = request.resource {
                    LabeledContent("Type", value: r.type ?? "")
                    LabeledContent("MD5", value: r.md5 ?? "")
                    LabeledContent("Path", value: r.localPath ?? "")
                    LabeledContent("Updated", value: updated(r))
                }
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { cancel() }
                Button(isUpdate ? "Update" : "Add") { commit() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 480)
        .onAppear(perform: fill)
        .alert("Confirm Cancel", isPresented: $confirmingCancel) {
            Button("Yes") { dismiss() }
            Button("No", role: .cancel) { }
        } message: {
            Text(isUpdate ? "Cancel updating the '\(form.name)' Resource?" : "Discard the new Resource?")
        }
    }

    private var history: some View {
        let urls = resources.urlHistory
        return VStack(alignment: .leading) {
            if urls.isEmpty {
                Text("No URL History available…").padding()
            } else {
                Text("URL History").font(.headline)
                ForEach(urls, id: \.self) { url in
                    Button(url) {
                        form.url = url
                        showingHistory = false
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding()
    }

    private var downloaded: Bool {
        guard let path = request.resource?.localPath, !path.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    /// getModifiedDate: "dd MMM yyyy HH:mm:ss", GMT.
    private func updated(_ r: RemoteResource) -> String {
        if r.lastRefreshed > 0 { return TimeFormats.full.string(from: Cot.date(millis: r.lastRefreshed)) }
        if let path = r.localPath, let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date {
            return TimeFormats.full.string(from: date)
        }
        return ""
    }

    private func fill() {
        guard let r = request.resource else {
            form.interval = String(NetworkLinks.defaultIntervalSeconds)
            return
        }
        form.name = r.name ?? ""
        form.url = r.url ?? ""
        form.autoRefresh = r.refreshSeconds > 0
        form.interval = r.refreshSeconds > 0 ? String(r.refreshSeconds) : ""
        form.deleteOnShutdown = r.deleteOnExit
    }

    private func cancel() {
        if isUpdate, let initial = request.resource,
           initial.sameAs(resources.edited(form, kind: request.kind, initial: initial)) {
            dismiss()
            return
        }
        confirmingCancel = true
    }

    private func commit() {
        if let message = NetworkResources.validate(form) {
            problem = message
            presenter.toast(message)
            return
        }
        let edited = resources.edited(form, kind: request.kind, initial: request.resource)
        let outcome = resources.commit(edited, initial: request.resource, isUpdate: isUpdate)
        dismiss()
        DispatchQueue.main.async { presenter.finish(outcome) }
    }

    /// promptImportLink: a .kml or .xml of links.
    private func importLinks() {
        let panel = NSOpenPanel()
        panel.title = "Import KML Network Link"
        panel.allowedContentTypes = ["kml", "xml"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        if resources.importLinks(from: file) {
            dismiss()
        } else {
            presenter.toast("Failed to add KML network links")
        }
    }
}
