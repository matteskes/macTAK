// NetworkResources.swift — ATAK 5.5's Network Resources (G4.1d): the
// ImportManagerMapOverlay (the resources, import_links.xml, delete on
// exit), ImportExportMapComponent's download and refreshNetworkLink, and
// ImportManagerDropdown's ADD_RESOURCE/UPDATE_RESOURCE and CoT b-i-r-r.
//
// As 5.5:
// - the resources are read once, when first asked for (here once the
//   overlay store is open): each refreshing every 10 s or more starts
//   downloading, without notices, and refreshing;
// - resources are kept by name. Adding one whose MD5 and another's match
//   at a different path deletes the other's content and points it here;
//   adding without update (a received resource) renames one whose name is
//   taken by another URL ("name.1", …), and only updates the refresh and
//   delete-on-exit of one with the same URL. Every add and delete saves
//   the file;
// - a delete removes the resource's file, its children's, and their
//   overlays, and stops its refresh; "content only" keeps the resource;
// - at quit, the resources that remove their content on exit do, and the
//   file is saved if it exists;
// - download: a KML resource through the network-link downloader, others
//   through the file downloader; a refreshing one also refreshes;
// - a b-i-r-r event not from this device is added (without update) and
//   noticed: "Network Resource Configuration Received".
// The add/edit dialog's checks and outcomes (AddEditResource) are here
// too, for the app's dialog: `validate`, `edited`, `commit`.

import Combine
import Foundation
import MacTAKCot

/// The app's side of 5.5's dialogs and toasts.
@MainActor
public protocol NetworkResourcesUI: AnyObject {
    /// AddEditResource: add a resource of `kind`, or edit `resource`
    /// (forceUpdate: an imported link, shown as new).
    func editResource(_ resource: RemoteResource?, kind: RemoteResource.Kind, forceUpdate: Bool)
    /// Toast.LENGTH_LONG.
    func toast(_ text: String)
    /// MANAGE_HIERARCHY: open the Overlay Manager at Network Resources.
    func openNetworkResources()
}

@MainActor
public final class NetworkResources: ObservableObject {
    /// ImportManagerMapOverlay's identifier and name.
    public static let overlayID = "com.atakmap.android.importfiles.ui.ImportManagerMapOverlay"
    public static let title = "Network Resources"
    /// ImportManagerDropdown's notice id for a received resource.
    static let receivedNotice = "remote-24126"

    public let atakDir: URL
    let resolvers: ImportResolvers?
    private let importers: ImporterManager?
    /// The file overlays, for an in-place import's content and visibility.
    public weak var files: FileOverlays?
    public weak var notifier: ImportNotifier?
    public weak var ui: NetworkResourcesUI?
    /// The URL history (MRUStringCache's "importfile.urlhistory").
    private let settings: UserDefaults
    static let historyKey = "importfile.urlhistory"
    static let maxHistory = 10

    private var resources: [RemoteResource] = []
    private var firstLoad = true
    private(set) var fileDownloader: ImportFileDownloader!
    private(set) var kmlDownloader: KMLNetworkLinkDownloader!
    /// RemoteResourceResolver, added to the kernel resolvers.
    public private(set) var resolver: RemoteResourceResolver!
    /// Bumped when a resource changes: the Overlay Manager rebuilds.
    @Published public private(set) var revision = 0

    /// `timeUnit` scales the refresh intervals (1; tests shorten it).
    public init(atakDir: URL, fetcher: RemoteFetcher, resolvers: ImportResolvers?, importers: ImporterManager?,
                settings: UserDefaults, timeUnit: TimeInterval = 1) {
        self.atakDir = atakDir
        self.resolvers = resolvers
        self.importers = importers
        self.settings = settings
        fileDownloader = ImportFileDownloader(resources: self, fetcher: fetcher, timeUnit: timeUnit)
        kmlDownloader = KMLNetworkLinkDownloader(resources: self, fetcher: fetcher, timeUnit: timeUnit)
        resolver = RemoteResourceResolver(resources: self)
        // LayersMapComponent: ImportExportMapComponent.addImporterClass
        resolvers?.addImporterClass(resolver)
    }

    var file: URL { atakDir.appendingPathComponent(RemoteResourcesFile.relativePath) }
    /// FileSystemUtils.TMP_DIRECTORY.
    var tmpDir: URL { atakDir.appendingPathComponent("tmp", isDirectory: true) }
    /// The context's cache directory, where a KMZ's KML is read.
    var cacheDir: URL { atakDir.appendingPathComponent("cache", isDirectory: true) }
    /// RemoteResourceResolver's KML_FOLDER.
    var linkCacheDir: URL { atakDir.appendingPathComponent("tools/import/cache", isDirectory: true) }

    // MARK: - the resources

    /// getResources: the resources, read from the file the first time.
    @discardableResult
    public func getResources() -> [RemoteResource] {
        if firstLoad {
            for r in findResources() { put(r) }
        }
        return resources
    }

    /// findResources: the file's resources, those refreshing every 10 s or
    /// more downloading (the first time).
    private func findResources() -> [RemoteResource] {
        defer { firstLoad = false }
        guard FileManager.default.fileExists(atPath: file.path) else {
            NSLog("ImportManagerMapOverlay: Did not find resource file: \(file.path)")
            return []
        }
        guard let loaded = RemoteResourcesFile.load(file) else {
            NSLog("ImportManagerMapOverlay: Failed to load resources: \(file.path)")
            return []
        }
        for r in loaded where firstLoad && r.refreshSeconds >= NetworkLinks.minimumIntervalSeconds {
            NSLog("ImportManagerMapOverlay: Beginning auto refresh: \(r.description)")
            download(r, showNotifications: false)
        }
        return loaded
    }

    public func resource(named name: String) -> RemoteResource? { resources.first { $0.name == name } }

    private func put(_ r: RemoteResource) {
        if let i = resources.firstIndex(where: { $0.name == r.name }) { resources[i] = r } else { resources.append(r) }
    }

    private func refresh() { revision += 1 }

    /// addResources: each added, then saved once; false if any wasn't.
    @discardableResult
    public func addResources(_ list: [RemoteResource], update: Bool) -> Bool {
        var ok = true
        for r in list { ok = addResourceNoRefresh(r, update: update) && ok }
        flush()
        refresh()
        return ok
    }

    /// addResource: added (or updated) and saved.
    @discardableResult
    public func addResource(_ r: RemoteResource, update: Bool = true) -> Bool {
        guard addResourceNoRefresh(r, update: update) else { return false }
        flush()
        refresh()
        return true
    }

    private func addResourceNoRefresh(_ resource: RemoteResource, update: Bool) -> Bool {
        guard resource.isValid else {
            NSLog("ImportManagerMapOverlay: Skipping invalid resource: \(resource.description)")
            return false
        }
        if let md5 = resource.md5, !md5.isEmpty, let path = resource.localPath, !path.isEmpty {
            // overwrite duplicate resources with the newest path
            for r in resources {
                guard let m = r.md5, !m.isEmpty, let p = r.localPath, !p.isEmpty, m == md5, p != path else { continue }
                deleteResourceContent(r)
                r.localPath = path
                NSLog("ImportManagerMapOverlay: Overwriting \(path) with \(path)")
            }
        }
        var overwrite = true
        if !update, let existing = self.resource(named: resource.name ?? ""), existing.isValid {
            if resource.url != existing.url {
                resource.name = FileNames.nonDuplicateName(resource.name ?? "", among: resources.compactMap(\.name),
                                                           format: ".#")
            } else {
                // only a soft update when the URLs match
                existing.refreshSeconds = resource.refreshSeconds
                existing.deleteOnExit = resource.deleteOnExit
                overwrite = false
            }
        }
        if overwrite { put(resource) }
        return true
    }

    /// delete: its content, its refresh, and (unless contentOnly) itself.
    public func delete(_ resource: RemoteResource, contentOnly: Bool) {
        NSLog("ImportManagerMapOverlay: Deleting resource\(contentOnly ? ": " : " and configuration:")\(resource.description)")
        deleteResourceContent(resource)
        refreshNetworkLink(resource, stop: true)
        if !contentOnly {
            resource.parent?.removeChild(resource)
            resources.removeAll { $0.name == resource.name }
        }
        flush()
        refresh()
    }

    /// deleteResourceContent: the file, the children's, and the overlays.
    private func deleteResourceContent(_ resource: RemoteResource) {
        guard let path = resource.localPath, !path.isEmpty else { return }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue {
            // 5.5 hands a downloaded data package to MissionPackageFileIO
            // (G4.5b)
            try? fm.removeItem(atPath: path)
        } else {
            NSLog("ImportManagerMapOverlay: Skipping delete of missing file for resource: \(resource.description)")
        }
        for child in resource.children { deleteResourceContent(child) }
        resource.clearChildren()
        // URIContentHandler.deleteContent, else ImportReceiver.remove
        files?.removeContent(path: path)
    }

    /// replace: `old`'s place, by name, to `new` (not saved).
    public func replace(_ old: RemoteResource, with new: RemoteResource) {
        guard old.isValid, new.isValid else {
            NSLog("ImportManagerMapOverlay: Skipping replacing resource")
            return
        }
        guard resources.contains(where: { $0.name == old.name }) else {
            NSLog("ImportManagerMapOverlay: Failed to replace resource: \(old.description)")
            return
        }
        resources.removeAll { $0.name == old.name }
        put(new)
        refresh()
    }

    /// flush: the resources to the file.
    public func flush() {
        RemoteResourcesFile.save(getResources(), to: file)
    }

    /// onShutDown: content removed on exit, then saved if the file exists.
    public func onShutDown() {
        var changed = false
        for r in resources where r.deleteOnExit {
            deleteResourceContent(r)
            changed = true
        }
        if changed, FileManager.default.fileExists(atPath: file.path) { flush() }
        resources.removeAll()
        fileDownloader.shutdown()
        kmlDownloader.shutdown()
    }

    // MARK: - downloading

    /// ImportExportMapComponent.download.
    public func download(_ resource: RemoteResource, showNotifications: Bool = true) {
        guard resource.isValid else {
            NSLog("ImportExportMapComponent: Unable to download invalid resource: \(resource.description)")
            return
        }
        if resource.isKML {
            kmlDownloader.download(resource, showNotifications: showNotifications)
        } else {
            fileDownloader.download(resource, showNotifications: showNotifications)
        }
        // ping the refresher in case it hasn't started
        if resource.refreshSeconds > 0 { refreshNetworkLink(resource, stop: false) }
    }

    /// refreshNetworkLink: start or stop refreshing.
    public func refreshNetworkLink(_ res: RemoteResource, stop: Bool) {
        if stop {
            fileDownloader.removeRefreshLink(res)
            kmlDownloader.removeRefreshLink(res)
        } else {
            (res.isKML ? kmlDownloader as NetworkLinkDownloader : fileDownloader).addRefreshLink(res)
        }
    }

    /// refreshNetworkLink(url, name, interval, stop): a KML resource made
    /// for it.
    public func refreshNetworkLink(url: String, name: String, interval: Int64, stop: Bool) {
        let res = RemoteResource(name: name, url: url)
        res.setType(.kml)
        res.localPath = ""
        res.md5 = ""
        res.refreshSeconds = interval
        refreshNetworkLink(res, stop: stop)
    }

    /// ImportManagerDropdown's UPDATE_RESOURCE: with `updateLocalPath`,
    /// only the path, MD5, type and time go to the resource of that URL;
    /// then it is added (updated) and saved.
    func updateResource(_ resource: RemoteResource, updateLocalPath: Bool) {
        var r = resource
        if updateLocalPath, let stored = getResources().first(where: { $0.url == resource.url }) {
            stored.localPath = resource.localPath
            stored.md5 = resource.md5
            stored.setType(resource.type)
            stored.lastRefreshed = resource.lastRefreshed
            r = stored
        }
        addResource(r)
    }

    /// The legacy KML sorter's in-place import (ACTION_IMPORT_DATA, no flags).
    func importInPlace(_ file: URL, mime: String = ImportKMLResolver.mimeTypeKML) {
        guard let importer = importers?.findImporter(contentType: ImportKMLResolver.contentTypeKML, mime: mime) else {
            NSLog("ImportReceiver: failed to import \(file.path), no Importer found.")
            return
        }
        _ = importer.importData(file, mime: mime, options: ImportOptions())
    }

    /// RemoteResourceResolver's import of the rest of a link file: the KML
    /// importer (for KML or KMZ), in place, no flags.
    func importKML(_ file: URL) {
        guard let importer = importers?.findImporter(contentType: ImportKMLResolver.contentTypeKML,
                                                     mime: SpatialDbContentSource.kmzMimeType) else { return }
        _ = importer.importData(file, mime: ImportKMLResolver.mimeTypeKML, options: ImportOptions())
    }

    // MARK: - received resources

    /// ImportManagerDropdown.add(CotEvent): a b-i-r-r event from another
    /// device.
    public func receive(_ event: CotEvent, fromSelf: Bool = false) {
        guard event.type == RemoteResource.cotType, !fromSelf else { return }
        guard let resource = RemoteResource.fromCot(event), resource.isValid else {
            NSLog("ImportManagerDropdown: Failed to handle CoT RemoteResource: \(event.uid)")
            return
        }
        add(resource)
    }

    /// ImportManagerDropdown.add(RemoteResource).
    func add(_ resource: RemoteResource) {
        guard resource.isValid else { return }
        addResource(resource, update: false)
        notifier?.postOpeningNetworkResources(id: Self.receivedNotice, title: "Network Resource Configuration Received",
                                              message: "\(resource.name ?? "") download available via Overlays > "
                                                  + "Network Resources", tone: .white)
    }

    // MARK: - the Overlay Manager's rows

    /// The list's rows: the resources that aren't a child, with theirs.
    /// Empty until the resources are first read (once the store is open):
    /// the Overlay Manager doesn't read them early.
    public func rows() -> [NetworkResourceRow] {
        guard !firstLoad else { return [] }
        let shown = files?.visibilityByPath() ?? [:]
        return resources.filter { $0.parent == nil }.map { row($0, shown) }
    }

    private func row(_ r: RemoteResource, _ shown: [String: Bool]) -> NetworkResourceRow {
        let path = r.localPath ?? ""
        let present = !path.isEmpty && FileManager.default.fileExists(atPath: path)
        let paths = contentPaths(r)
        // RemoteResourceListItem's Visibility: shown when any of its
        // overlays is (5.5 treats it as on or off); none without overlays
        let states = paths.compactMap { shown[$0] }
        return NetworkResourceRow(name: r.name, url: r.url, type: r.type, valid: r.isValid, downloaded: present,
                                  paths: paths, visible: states.isEmpty ? nil : states.contains(true),
                                  children: r.children.map { row($0, shown) })
    }

    /// The overlays a row's eye covers: its file and its children's.
    private func contentPaths(_ r: RemoteResource) -> [String] {
        [r.localPath].compactMap { $0 }.filter { !$0.isEmpty } + r.children.flatMap(contentPaths)
    }

    /// The resource a row stands for: by URL from the top row down.
    public func resource(trail: [String]) -> RemoteResource? {
        var level = resources.filter { $0.parent == nil }
        var found: RemoteResource?
        for url in trail {
            guard let r = level.first(where: { ($0.url ?? "") == url }) else { return nil }
            found = r
            level = r.children
        }
        return found
    }

    public func setVisible(_ row: NetworkResourceRow, _ visible: Bool) {
        for path in row.paths { files?.setVisible(path: path, visible) }
    }

    // MARK: - the add/edit dialog (AddEditResource)

    /// The URL history, most recent first.
    public var urlHistory: [String] {
        guard let json = settings.string(forKey: Self.historyKey), let data = json.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return list.compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    /// MRUStringCache.UpdateHistory.
    func remember(url: String) {
        var history = urlHistory
        history.removeAll { $0 == url }
        history.insert(url, at: 0)
        if history.count > Self.maxHistory { history.removeLast(history.count - Self.maxHistory) }
        let json = (try? JSONSerialization.data(withJSONObject: history)).map { String(decoding: $0, as: UTF8.self) }
        settings.set(json, forKey: Self.historyKey)
    }

    /// What the dialog's fields hold.
    public struct Form: Equatable, Sendable {
        public var name = ""
        public var url = ""
        public var autoRefresh = false
        public var interval = ""
        public var deleteOnShutdown = false
        public init() {}
    }

    /// validateInput: nil when the form is good, else the toast.
    public static func validate(_ form: Form) -> String? {
        if form.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Please specify a name for the Resource" }
        if form.url.isEmpty { return "Please specify a URL for the Resource" }
        let url = FileNames.sanitizeURL(form.url.trimmingCharacters(in: .whitespaces))
        if !WebURL.matches(url) { return "Please specify a valid URL for the Resource" }
        if form.autoRefresh {
            guard let v = Int32(form.interval), Int64(v) >= NetworkLinks.minimumIntervalSeconds else {
                return "Please specify a valid Refresh Rate (not less than \(NetworkLinks.minimumIntervalSeconds) seconds) for the Resource"
            }
        }
        return nil
    }

    /// The name field's filter: letters, digits, spaces, '_' and '.'.
    public static func nameAccepts(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == " " || c == "_" || c == "." || c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .spaceSeparator }
    }

    /// getEdited: the form as a resource; an edit keeps the type, MD5,
    /// path, time and children of the one it edits.
    public func edited(_ form: Form, kind: RemoteResource.Kind, initial: RemoteResource?) -> RemoteResource {
        let r = RemoteResource(name: form.name.trimmingCharacters(in: .whitespaces),
                               url: FileNames.sanitizeURL(form.url.trimmingCharacters(in: .whitespaces)))
        r.refreshSeconds = form.autoRefresh ? (Int64(form.interval) ?? 0) : 0
        r.deleteOnExit = form.deleteOnShutdown
        r.setType(kind)
        if let initial {
            r.setType(initial.type)
            r.md5 = initial.md5
            r.localPath = initial.localPath
            r.lastRefreshed = initial.lastRefreshed
            for child in initial.children { r.addChild(child) }
        }
        return r
    }

    /// What the dialog shows after Add or Update.
    public enum Outcome {
        case unchanged
        /// Auto refresh turned off: OK stops the refresh and saves.
        case confirmDisable(message: String, onOK: () -> Void)
        /// A message after the change is saved ("Editing Resource").
        case editNotice(String)
        /// Saved with nothing to say.
        case saved
        /// "Adding Resource" and its message.
        case added(String)
        case failed
    }

    /// createResource: the edit or the new resource applied, and the URL
    /// remembered when it is a web URL.
    public func commit(_ newrr: RemoteResource, initial: RemoteResource?, isUpdate: Bool) -> Outcome {
        defer {
            if let url = newrr.url, !url.isEmpty, WebURL.matches(url) { remember(url: url) }
        }
        guard isUpdate, let initial else {
            guard addResource(newrr) else {
                NSLog("AddEditResource: Failed to add resource: \(newrr.description)")
                return .failed
            }
            let then = newrr.refreshSeconds > 0 ? "begin streaming the data to the local device."
                : "download content to local device."
            return .added("Resource Configuration '\(newrr.name ?? "")' has been added. Press download button under "
                + "Overlays > Network Resources when ready to \(then)")
        }
        if initial.sameAs(newrr) { return .unchanged }
        if initial.refreshSeconds > 0 && newrr.refreshSeconds < 1 {
            return .confirmDisable(message: "Auto refresh has been disabled for '\(newrr.name ?? "")'. Data will no "
                                   + "longer be automatically streamed.") { [weak self] in
                guard let self else { return }
                self.refreshNetworkLink(newrr, stop: true)
                for child in newrr.children { self.refreshNetworkLink(child, stop: true) }
                self.replace(initial, with: newrr)
                self.flush()
            }
        }
        replace(initial, with: newrr)
        flush()
        if initial.refreshSeconds < 1 && newrr.refreshSeconds > 0 {
            return .editNotice("Auto refresh has been set for '\(newrr.name ?? "")'. Press download button under "
                + "Overlays > Network Resources when ready to begin streaming the data to the local device.")
        }
        if initial.refreshSeconds != newrr.refreshSeconds && newrr.refreshSeconds > 0 {
            return .editNotice("Auto refresh interval has been updated to \(newrr.refreshSeconds)' seconds. Press "
                + "download button under Overlays > Network Resources when ready to begin streaming the data to the "
                + "local device at the new interval.")
        }
        return .saved
    }

    /// The dialog's Import button: a .kml or .xml file through
    /// RemoteResourceResolver; false is "Failed to add KML network links".
    public func importLinks(from file: URL) -> Bool {
        guard resolver.match(file) else { return false }
        _ = resolver.beginImport(file, flags: [])
        return true
    }
}

/// Android's Patterns.WEB_URL, matched whole.
enum WebURL {
    private static let ucs = "\\u00A0-\\uD7FF\\uF900-\\uFDCF\\uFDF0-\\uFFEF"
    private static let labelChar = "a-zA-Z0-9" + ucs
    private static let tldChar = "a-zA-Z" + ucs
    private static let ipAddress = "((25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9])\\.(25[0-5]|2[0-4]"
        + "[0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9]|0)\\.(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9]|0)\\.(25[0-5]"
        + "|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[0-9]))"
    private static let iriLabel = "[" + labelChar + "](?:[" + labelChar + "_\\-]{0,61}[" + labelChar + "]){0,1}"
    private static let tld = "(xn\\-\\-[\\w\\-]{0,58}\\w|[" + tldChar + "]{2,63})"
    private static let hostName = "(" + iriLabel + "\\.)+" + tld
    private static let domain = "(" + hostName + "|" + ipAddress + ")"
    private static let userInfo = "(?:[a-zA-Z0-9\\$\\-\\_\\.\\+\\!\\*\\'\\(\\)\\,\\;\\?\\&\\=]|(?:\\%[a-fA-F0-9]{2})){1,64}"
        + "(?:\\:(?:[a-zA-Z0-9\\$\\-\\_\\.\\+\\!\\*\\'\\(\\)\\,\\;\\?\\&\\=]|(?:\\%[a-fA-F0-9]{2})){1,25})?\\@"
    private static let pathAndQuery = "[/\\?](?:(?:[" + labelChar + ";/\\?:@&=#~\\-\\.\\+!\\*'\\(\\),_\\$])"
        + "|(?:%[a-fA-F0-9]{2}))*"
    private static let pattern = "^(((?:(?i:http|https|rtsp|ftp)://(?:" + userInfo + ")?)?(?:" + domain
        + ")(?:\\:\\d{1,5})?)(" + pathAndQuery + ")?(?:\\b|$|^))$"
    private static let regex = try! NSRegularExpression(pattern: pattern)

    static func matches(_ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
}
