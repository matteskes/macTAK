// DataPackagesUI.swift — the Data Packages list's dialogs (G4.5c2), as ATAK
// 5.5 shows them; what each does is DataPackages' (MacTAKComms):
//
// - "Select Items" (promptAddItems): tiles Map Select, File Select
//   and Overlays, with "Include attachments in the data package";
// - File Select: "Select Files to Import", files only; none chosen toasts
//   "No Files Were Selected to Import!";
// - "Choose New or Existing Data Package" (MissionPackageExportMarshal):
//   tiles New and Existing, with the attachments box; New asks "New Data
//   Package Name" (Build, Cancel), Existing "Choose Data Package";
// - the edit dialog (MissionPackageEditDialog): Name, Remarks ("Enter
//   description and #hashtags here"), "(N Map Items, M Files)", Done and
//   Cancel;
// - "Delete Data Package?" (promptDeletePackage): Leave Contents or Remove
//   Contents, the latter confirmed ("Confirm Delete");
// - "Delete Contents" (promptDeleteContents): Multi-Select, or Lasso (G5);
// - "Extract File" / "Extract Item", Yes or No; "Confirm Discard" with
//   "Remove from map" and "Remove from package"; "Data Package File", a
//   file's details with Compute MD5;
// - "Select Desired Import Method for <name>": the resolvers to choose from;
// - "Failed to process Data Package": a task's failure;
// - "Discard all unsaved changes?" when the app quits with packages
//   modified (5.5 asks as the Overlay Manager closes; here it stays open
//   until quit): Yes discards, No saves them all.

import AppKit
import CryptoKit
import MacTAKComms
import MacTAKCot
import SwiftUI

@MainActor
final class DataPackagesUI: ObservableObject {
    struct SelectItems: Identifiable {
        let id = UUID()
        /// The package to add to; nil for a new or existing one.
        let packageUID: String?
    }

    struct Export: Identifiable {
        let id = UUID()
        let export: DataPackageExport
        var includeAttachments: Bool
    }

    struct Naming: Identifiable {
        let id = UUID()
        let export: DataPackageExport
        let includeAttachments: Bool
        var name: String
    }

    struct Editing: Identifiable {
        let id = UUID()
        let packageUID: String
        var name: String
        var remarks: String
        let contentText: String?
    }

    struct Prompt: Identifiable {
        let id = UUID()
        let packageUID: String
        let manifestUid: String
        let title: String
        let message: String
    }

    struct FileDetails: Identifiable {
        let id = UUID()
        let name: String
        let directory: String
        let type: String
        let size: String
        let date: String
        let path: String
    }

    struct ImportChoice: Identifiable {
        let id = UUID()
        let title: String
        let resolvers: [ImportResolver]
        let chosen: (ImportResolver?) -> Void
    }

    @Published var selectItems: SelectItems?
    @Published var choosingNewOrExisting: Export?
    @Published var naming: Naming?
    @Published var choosingExisting: Export?
    @Published var existing: [ExistingDataPackage] = []
    @Published var editing: Editing?
    @Published var deletingPackage: String?
    @Published var confirmingRemoveContents: String?
    @Published var deletingContents: String?
    @Published var extracting: Prompt?
    @Published var removing: Prompt?
    @Published var fileDetails: FileDetails?
    @Published var importChoice: ImportChoice?
    @Published var failure: String?
    /// The Multi-Select delete's "Delete Contents" (TransactionRequest),
    /// with the rows waiting on it.
    @Published var deletingCheckedPackages: [OverlayTree.Node]?

    let packages: DataPackages
    private let units: UnitPreferences
    /// Toast.makeText.
    var toast: ((String) -> Void)?
    /// The Overlay Manager's select for a package (HierarchyListUserMissionPackage).
    var selectFromOverlays: ((String?) -> Void)?
    /// Map Select (MissionPackageMapOverlay.startMapSelectTool).
    var selectFromMap: ((String?) -> Void)?
    /// The Overlay Manager's Multi-Select delete (HierarchyListUserDelete).
    var multiSelectDelete: (() -> Void)?
    /// The Overlay Manager's delete of checked rows, contents or not.
    var deleteChecked: (([OverlayTree.Node], Bool) -> Void)?

    init(packages: DataPackages, units: UnitPreferences) {
        self.packages = packages
        self.units = units
        packages.chooseImporter = { [weak self] title, resolvers, chosen in
            self?.importChoice = ImportChoice(title: title, resolvers: resolvers, chosen: chosen)
        }
        packages.taskFailed = { [weak self] reason in self?.failure = reason }
    }

    // MARK: - adding

    /// promptAddItems.
    func addItems(to packageUID: String?) { selectItems = SelectItems(packageUID: packageUID) }

    /// A "Select Items" tile.
    func selectFiles(for packageUID: String?) {
        let panel = NSOpenPanel()
        panel.title = "Select Files to Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.map(\.path)
        guard !paths.isEmpty else {
            toast?("No Files Were Selected to Import!")
            return
        }
        if let packageUID {
            packages.addFiles(packageUID, autoImport: true, paths)
        } else {
            // a new or existing package; MissionPackageExportMarshal(context): the box unchecked
            export(DataPackageExport(paths: paths), includeAttachments: false)
        }
    }

    /// MISSIONPACKAGE_MAPSELECT: the items Done kept, or none when the tool
    /// closed. Empty toasts "No map item selected" and opens the list.
    func finishMapSelect(_ finish: MapSelectFinish) {
        let uids = finish.done ? finish.uids : []
        guard !uids.isEmpty else {
            toast?(MapItemSelectTool.noneSelectedText)
            packages.showList?(finish.packageUID.map { [$0] } ?? [])
            return
        }
        if let uid = finish.packageUID {
            packages.showList?([uid])
            packages.addMapItems(uid, includeAttachments: packages.includeAttachments, uids)
        } else {
            packages.showList?([])
            export(DataPackageExport(uids: uids), includeAttachments: packages.includeAttachments)
        }
    }

    /// MissionPackageExportMarshal.execute without a package: New or Existing.
    func export(_ export: DataPackageExport, includeAttachments: Bool) {
        guard !export.isEmpty else { return }
        choosingNewOrExisting = Export(export: export, includeAttachments: includeAttachments)
    }

    /// The New tile.
    func chooseNew(_ request: Export) {
        naming = Naming(export: request.export, includeAttachments: request.includeAttachments,
                        name: packages.newPackageName())
    }

    /// The Existing tile.
    func chooseExisting(_ request: Export) {
        existing = packages.existingPackages()
        guard !existing.isEmpty else {
            toast?("No Data Packages available")
            return
        }
        choosingExisting = request
    }

    /// Build: false keeps the dialog open.
    func build(_ request: Naming) -> Bool {
        if let error = packages.build(name: request.name, export: request.export,
                                      includeAttachments: request.includeAttachments) {
            toast?(error)
            return false
        }
        return true
    }

    func addToExisting(_ package: ExistingDataPackage, _ request: Export) {
        packages.update(package.uid, export: request.export, save: true, display: true)
    }

    // MARK: - a package

    func edit(_ packageUID: String) {
        guard let m = packages.group(packageUID)?.manifest else { return }
        let text = m.isEmpty ? nil : "(\(m.mapItems.count) Map Items, \(m.files.count) Files)"
        editing = Editing(packageUID: packageUID, name: m.name ?? "", remarks: m.remarks ?? "", contentText: text)
    }

    /// Done: false keeps the dialog open.
    func finishEditing(_ request: Editing) -> Bool {
        let result = packages.edit(request.packageUID, name: request.name, remarks: request.remarks)
        if let error = result.error {
            toast?(error)
            return false
        }
        return true
    }

    // MARK: - a content

    func promptExtract(_ node: OverlayTree.Node) {
        guard let entry = node.packageEntry, let uid = node.packageUID,
              let prompt = packages.extractPrompt(uid, manifestUid: entry.manifestUid, name: entry.title,
                                                  format: { [units] in units.position($0) }) else { return }
        extracting = Prompt(packageUID: uid, manifestUid: entry.manifestUid, title: prompt.title,
                            message: prompt.message)
    }

    func promptRemove(_ node: OverlayTree.Node) {
        guard let entry = node.packageEntry, let uid = node.packageUID else { return }
        removing = Prompt(packageUID: uid, manifestUid: entry.manifestUid, title: "Confirm Discard",
                          message: packages.removeMessage(uid, title: entry.title))
    }

    /// The file row's long press: its details; a toast when the file isn't there.
    func showDetails(_ node: OverlayTree.Node) {
        guard let entry = node.packageEntry, case .file(let path, _) = entry.kind, !path.isEmpty else {
            packages.notify("Unable to access file path")
            return
        }
        let file = URL(fileURLWithPath: path)
        guard let size = entry.fileSize else {
            packages.notify("Unable to access file")
            return
        }
        let date = ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? Date()
        let type: String = {
            guard let uid = node.packageUID, let item = packages.item(uid, manifestUid: entry.manifestUid),
                  case .file(_, let ext, _) = item else { return file.pathExtension.uppercased() }
            return ext
        }()
        fileDetails = FileDetails(name: DataPackages.abbreviate(file.lastPathComponent, limit: 40),
                                  directory: file.deletingLastPathComponent().path, type: type,
                                  size: DataPackages.lengthString(size), date: TimeFormats.full.string(from: date),
                                  path: path)
    }

    /// A file row's go-to, the app's part.
    func goToFile(_ node: OverlayTree.Node) {
        guard let entry = node.packageEntry, let uid = node.packageUID else { return }
        switch packages.goToFile(uid, manifestUid: entry.manifestUid) {
        case .done:
            break
        case .showImage(let file), .open(let file):
            // macTAK has no image viewer of its own: the system's opens it
            NSWorkspace.shared.open(file)
        case .viewAttachments(let marker):
            // macTAK has no attachments gallery: the item's folder opens
            let folder = packages.env.atakRoot.appendingPathComponent("attachments", isDirectory: true)
                .appendingPathComponent(marker, isDirectory: true)
            NSWorkspace.shared.open(folder)
        }
    }

    /// MIMETypeMapper.getOpenIntent: something opens it.
    static func canOpen(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
            && NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: path)) != nil
    }

    /// HashingUtils.md5sum of a file.
    nonisolated static func md5(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { md5.update(data: chunk) }
        return md5.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - quitting

    /// The list's dispose: "Discard all unsaved changes?"; Yes discards, No
    /// saves them all. Returns whether the app may quit now.
    func shouldQuit() -> NSApplication.TerminateReply {
        guard packages.hasOutstandingChanges else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Data Packages"
        alert.informativeText = "Discard all unsaved changes?"
        alert.addButton(withTitle: "Yes")
        alert.addButton(withTitle: "No")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateNow }
        packages.saveAll { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// The dialogs, when there is a list.
struct OptionalDataPackagesDialogs: ViewModifier {
    let ui: DataPackagesUI?

    func body(content: Content) -> some View {
        if let ui { content.modifier(DataPackagesDialogs(ui: ui)) } else { content }
    }
}

/// The dialogs, over the window.
struct DataPackagesDialogs: ViewModifier {
    @ObservedObject var ui: DataPackagesUI

    func body(content: Content) -> some View {
        content
            .sheet(item: $ui.selectItems) { request in
                SelectItemsSheet(ui: ui, request: request)
            }
            .sheet(item: $ui.choosingNewOrExisting) { request in
                NewOrExistingSheet(ui: ui, request: request)
            }
            .sheet(item: $ui.naming) { request in
                NamePackageSheet(ui: ui, request: request)
            }
            .sheet(item: $ui.choosingExisting) { request in
                ChoosePackageSheet(ui: ui, request: request)
            }
            .sheet(item: $ui.editing) { request in
                EditPackageSheet(ui: ui, request: request)
            }
            .sheet(item: $ui.removing) { request in
                RemoveContentSheet(ui: ui, request: request)
            }
            .sheet(item: $ui.fileDetails) { details in
                FileDetailsSheet(details: details) { ui.fileDetails = nil }
            }
            .alert("Delete Data Package?", isPresented: binding(\.deletingPackage)) {
                if let uid = ui.deletingPackage {
                    Button("Leave Contents") { ui.packages.deleteLeavingContents(uid) }
                    Button("Remove Contents", role: .destructive) { ui.confirmingRemoveContents = uid }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Delete package and remove package contents from device?")
            }
            .alert("Confirm Delete", isPresented: binding(\.confirmingRemoveContents)) {
                Button("Cancel", role: .cancel) { }
                if let uid = ui.confirmingRemoveContents {
                    Button("Remove Contents", role: .destructive) { ui.packages.deleteWithContents(uid) }
                }
            } message: {
                Text("Package contents will be removed from the device?")
            }
            .alert("Delete Contents", isPresented: binding(\.deletingContents)) {
                Button("Multi-Select") { ui.multiSelectDelete?() }
                Button("Lasso") { }
                    .disabled(true)
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Select deletion method:\n\n(Lasso comes with G5.)")
            }
            .alert("Delete Contents", isPresented: binding(\.deletingCheckedPackages)) {
                if let nodes = ui.deletingCheckedPackages {
                    Button("Yes") { ui.deleteChecked?(nodes, true) }
                    Button("No") { ui.deleteChecked?(nodes, false) }
                }
            } message: {
                Text("You have selected one or more datapackages and the datapackages have been removed.\n\n"
                     + "Would you also like to remove the contents of each datapackage?\n\n"
                     + "This response applies to all datapackages selected.")
            }
            .alert(ui.extracting?.title ?? "", isPresented: binding(\.extracting)) {
                if let p = ui.extracting {
                    Button("Yes") { ui.packages.extract(p.packageUID, manifestUid: p.manifestUid) }
                }
                Button("No", role: .cancel) { }
            } message: {
                Text(ui.extracting?.message ?? "")
            }
            .confirmationDialog(ui.importChoice?.title ?? "", isPresented: binding(\.importChoice),
                                titleVisibility: .visible) {
                if let choice = ui.importChoice {
                    ForEach(Array(choice.resolvers.enumerated()), id: \.offset) { _, resolver in
                        Button(resolver.displayableName) { choice.chosen(resolver) }
                    }
                    Button("Cancel", role: .cancel) { choice.chosen(nil) }
                }
            }
            .alert("Failed to process Data Package", isPresented: binding(\.failure)) {
                Button("OK") { }
            } message: {
                Text(ui.failure ?? "")
            }
    }

    private func binding<T>(_ path: ReferenceWritableKeyPath<DataPackagesUI, T?>) -> Binding<Bool> {
        Binding(get: { ui[keyPath: path] != nil }, set: { if !$0 { ui[keyPath: path] = nil } })
    }
}

/// TileButtonDialog's look: a column of wide buttons.
private struct Tile: View {
    let title: String
    let symbol: String
    var disabled = false
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
        .disabled(disabled)
        .help(help ?? title)
    }
}

private struct SelectItemsSheet: View {
    @ObservedObject var ui: DataPackagesUI
    let request: DataPackagesUI.SelectItems
    @State private var includeAttachments = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Select Items").font(.headline)
            Toggle("Include attachments in the data package", isOn: $includeAttachments)
            Tile(title: "Map Select", symbol: "hand.tap") {
                choose { ui.selectFromMap?(request.packageUID) }
            }
            Tile(title: "File Select", symbol: "doc.badge.plus") { choose { ui.selectFiles(for: request.packageUID) } }
            Tile(title: "Overlays", symbol: "square.3.layers.3d") {
                choose { ui.selectFromOverlays?(request.packageUID) }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
            }
        }
        .padding()
        .frame(width: 340)
        .onAppear { includeAttachments = ui.packages.includeAttachments }
    }

    private func choose(_ action: @escaping () -> Void) {
        ui.packages.includeAttachments = includeAttachments
        dismiss()
        DispatchQueue.main.async(execute: action)
    }
}

private struct NewOrExistingSheet: View {
    @ObservedObject var ui: DataPackagesUI
    let request: DataPackagesUI.Export
    @State private var includeAttachments = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose New or Existing Data Package").font(.headline)
            Toggle("Include attachments in the data package", isOn: $includeAttachments)
            Tile(title: "New", symbol: "shippingbox") { choose(new: true) }
            Tile(title: "Existing", symbol: "shippingbox.and.arrow.backward") { choose(new: false) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
            }
        }
        .padding()
        .frame(width: 340)
        .onAppear { includeAttachments = request.includeAttachments }
    }

    private func choose(new: Bool) {
        var r = request
        r.includeAttachments = includeAttachments
        dismiss()
        DispatchQueue.main.async { new ? ui.chooseNew(r) : ui.chooseExisting(r) }
    }
}

private struct NamePackageSheet: View {
    @ObservedObject var ui: DataPackagesUI
    let request: DataPackagesUI.Naming
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Data Package Name").font(.headline)
            TextField("", text: Binding(get: { name }, set: { name = DataPackages.filteredName($0) }))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Build") {
                    var r = request
                    r.name = name
                    if ui.build(r) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 340)
        .onAppear { name = request.name }
    }
}

private struct ChoosePackageSheet: View {
    @ObservedObject var ui: DataPackagesUI
    let request: DataPackagesUI.Export
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose Data Package").font(.headline)
            List(ui.existing) { package in
                Button {
                    dismiss()
                    ui.addToExisting(package, request)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(package.name)
                        HStack {
                            Text(package.size)
                            Spacer()
                            Text(package.items)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 160)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
            }
        }
        .padding()
        .frame(width: 360, height: 320)
    }
}

private struct EditPackageSheet: View {
    @ObservedObject var ui: DataPackagesUI
    let request: DataPackagesUI.Editing
    @State private var name = ""
    @State private var remarks = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Data Package", systemImage: "shippingbox").font(.headline)
            Text("Name")
            TextField("", text: Binding(get: { name }, set: { name = String($0.filter(FileNamesFilter.accepts)) }))
                .textFieldStyle(.roundedBorder)
            Text("Remarks")
            TextField("Enter description and #hashtags here", text: $remarks, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
            if let text = request.contentText { Text(text).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Done") {
                    var r = request
                    r.name = name
                    r.remarks = remarks
                    if ui.finishEditing(r) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 360)
        .onAppear {
            name = request.name
            remarks = request.remarks
        }
    }
}

/// NAME_FILTER alone (the edit dialog has no length filter).
enum FileNamesFilter {
    static func accepts(_ c: Character) -> Bool { DataPackages.filteredName(String(c)) == String(c) }
}

private struct RemoveContentSheet: View {
    @ObservedObject var ui: DataPackagesUI
    let request: DataPackagesUI.Prompt
    @State private var fromMap = false
    @State private var fromPackage = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(request.title).font(.headline)
            Text(request.message)
            Toggle("Remove from map", isOn: $fromMap)
            Toggle("Remove from package", isOn: $fromPackage)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Yes") {
                    ui.packages.remove(request.packageUID, manifestUid: request.manifestUid, fromPackage: fromPackage,
                                       fromMap: fromMap)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 360)
    }
}

private struct FileDetailsSheet: View {
    let details: DataPackagesUI.FileDetails
    let done: () -> Void
    @State private var md5: String?
    @State private var computing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Data Package File").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("Name").foregroundStyle(.secondary); Text(details.name) }
                GridRow { Text("Type").foregroundStyle(.secondary); Text(details.type) }
                GridRow { Text("Size").foregroundStyle(.secondary); Text(details.size) }
                GridRow { Text("Date").foregroundStyle(.secondary); Text(details.date) }
                if let md5 {
                    GridRow { Text("MD5").foregroundStyle(.secondary); Text(md5).textSelection(.enabled) }
                }
                GridRow { Text("Path").foregroundStyle(.secondary); Text(details.directory).textSelection(.enabled) }
            }
            if md5 == nil {
                Button("Compute MD5") {
                    computing = true
                    let path = details.path
                    Task.detached {
                        let sum = DataPackagesUI.md5(path) ?? ""
                        await MainActor.run { md5 = sum }
                    }
                }
                .disabled(computing)
            }
            HStack {
                Spacer()
                Button("OK", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 380)
    }
}
