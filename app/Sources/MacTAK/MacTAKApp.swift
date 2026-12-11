// MacTAKApp.swift — the macTAK app (G3): a SwiftUI window around the
// engine's map, beside a sidebar the milestones fill: the TAK servers
// (G3.2d), the mesh (G3.3b), contacts (G3.4), chat (G3.5), coordinates
// (G3.6: the Units settings and the self readout over the map), markers
// (G3.7), range and bearing (G3.8), points (G3.9: dropped, then edited
// from a right-click menu and an inspector beside the map) and routes
// (G3.10: drawn with the route tool, edited from their menus and the
// inspector) and the Overlay Manager (G3.11: the map's items by kind, shown
// or hidden; the range and bearing lines are listed there). File › Import…
// is 5.5's Import Manager (G4.1c): imported files go into the file
// overlays, which the Overlay Manager lists under File Overlays. A tak://
// link opened with the app (a TAK Portal's enroll or preference link) is
// asked about over the map (G3.2f, TakLinks).
//
// `--settings-suite NAME` keeps this copy's settings (self details,
// servers, mesh) in the defaults suite NAME instead of the app's own, its
// chat history in chat-NAME.sqlite, and suffixes its device uid with
// "-NAME", so a second copy on one Mac is a second client.
//
// `--exit-script FILE` is for the G3 exit run only (dev/g3/NOTES.md §The G3
// exit): the copy turns its mesh off, so it can hear the other copy only
// through the server, and carries out the script (ExitRun). When the run
// passes it fits the map to the two points. A cleanup-only script runs
// without starting commo, and quits when done.

import AppKit
import Combine
import MacTAKComms
import MacTAKCore
import SwiftUI

@main
struct MacTAKApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        if CommandLine.arguments.contains("--check-comms-runtime") { CommsRuntime.checkAndExit() }
        if CommandLine.arguments.contains("--check-symbols") { SymbolsRuntime.checkAndExit() }
    }

    var body: some Scene {
        Window("macTAK", id: "map") {
            ContentView()
                .environmentObject(delegate.host)
                .environmentObject(delegate.connections)
                .environmentObject(delegate.mesh)
                .environmentObject(delegate.me)
                .environmentObject(delegate.chatSelection)
                .environmentObject(delegate.units)
                .environmentObject(delegate.geocoders)
                .environmentObject(delegate.rangeBearing)
                .environmentObject(delegate.pointDropper)
                .environmentObject(delegate.pointEditor)
                .environmentObject(delegate.pointActions)
                .environmentObject(delegate.routeEditor)
                .environmentObject(delegate.routeActions)
                .environmentObject(delegate.overlayManager)
                .environmentObject(delegate.featureInspector)
                .environmentObject(delegate.featureEditor)
                .environmentObject(delegate.meshEncryption)
                .modifier(ImportCancelledAlert(manager: delegate.importManager))
                .modifier(NetworkResourcesUIModifier(presenter: delegate.networkUI))
                .modifier(OptionalDataPackagesDialogs(ui: delegate.dataPackagesUI))
                .modifier(TakLinkDialogs(links: delegate.links))
                .frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 1200, height: 800)
        .commands {
            // 5.5's Import tool (G4.1c)
            CommandGroup(after: .newItem) {
                Button("Import…") { delegate.importManager.showDialog() }
                // 5.5's Data Package tool (G4.5c2)
                Button("Data Package") { delegate.overlayManager.showDataPackages([]) }
                    .disabled(delegate.dataPackagesUI == nil)
            }
        }

        // GeoChat (G3.5c), apart from the map.
        Window("Chat", id: "chat") {
            ChatWindow()
                .environmentObject(delegate.connections)
                .environmentObject(delegate.chatSelection)
                .frame(minWidth: 560, minHeight: 360)
        }
        .defaultSize(width: 760, height: 520)

        // ⌘, (G3.6b)
        Settings {
            TabView {
                UnitsSettings()
                    .tabItem { Label("Units", systemImage: "ruler") }
                GeocoderSettings()
                    .tabItem { Label("Address Lookup", systemImage: "mappin.and.ellipse") }
                ChatSettings()
                    .tabItem { Label("Chat Preferences", systemImage: "bubble.left.and.bubble.right") }
                // 5.5's Preference Management (G5, #310)
                PreferenceManagementSettings()
                    .tabItem { Label("Preference Management", systemImage: "doc.badge.gearshape") }
            }
            .defaultAppStorage(delegate.settings)
            .environmentObject(delegate.units)
            .environmentObject(delegate.geocoders)
            .environmentObject(delegate.connections)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let host = EngineHost()
    /// Peers on the local network, on unless turned off (G3.3).
    let mesh: MeshNetwork
    /// Who this client says it is and where (G3.4b): the device uid, the
    /// self details, CoreLocation or a placed position.
    let me: SelfReporter
    /// The servers, their certificates in the login keychain (G3.2), and
    /// the commo client the mesh shares.
    let connections: ServerConnections
    /// The tak:// links opened with the app, asked about over the map (G3.2f).
    let links: TakLinks
    /// The room the Chat window shows.
    let chatSelection = ChatSelection()
    /// How positions and altitudes show (G3.6b), and the geoid for MSL.
    let units: UnitPreferences
    /// Address lookup for ADDR: Apple's, and imported Nominatim servers.
    let geocoders: GeocoderRegistry
    /// Range and bearing lines and their tool (G3.8c), shared over CoT (G3.8d).
    var rangeBearing: RangeBearingLines { connections.rangeBearing }
    /// The Point Dropper (G3.9b); one map tool runs at a time.
    var pointDropper: PointDropper { connections.pointDropper }
    /// Editing points (G3.9c), and what its menu asks the windows for.
    var pointEditor: PointEditor { connections.pointEditor }
    let pointActions: PointActions
    /// The route tool and route details (G3.10c).
    var routeEditor: RouteEditor { connections.routeEditor }
    let routeActions: RouteActions
    /// A feature's details and menu (G4.2c2).
    let featureInspector: FeatureInspector
    let featureActions: FeatureActions
    /// A feature's style editor (G4.2c3).
    let featureEditor: FeatureEditor
    /// The map tools, one running at a time; a click goes to the running one.
    private let tools: MapTools
    private var mapChanges: [AnyCancellable] = []
    private let watcher: InterfaceWatcher
    /// The map's markers: the contacts and the self position (G3.7b).
    private let markers: MapMarkerSync
    /// This copy's settings (the Overlay Manager keeps Show All there).
    let settings: UserDefaults
    /// The Overlay Manager's state (G3.11b).
    let overlayManager: OverlayModel
    /// The importers by content type (5.5's ImporterManager, G4.1b).
    let importers = ImporterManager()
    /// 5.5's import resolvers, under the ATAK directory (G4.1b); nil
    /// without one.
    private(set) var importResolvers: ImportResolvers?
    /// The data package watcher on tools/datapackage (G4.5b); nil without
    /// an ATAK directory or a file store.
    private(set) var missionPackages: MissionPackageFileIO?
    /// 5.5's PreferenceControl over atak/config/prefs (G5, #310); nil
    /// without an ATAK directory.
    private(set) var preferences: PreferenceControl?
    /// The mesh encryption key's dialogs (G5, #310).
    let meshEncryption = MeshEncryptionUI()
    /// The Data Packages list and its dialogs (G4.5c2); nil without the
    /// watcher.
    private(set) var dataPackages: DataPackages?
    private(set) var dataPackagesUI: DataPackagesUI?
    /// The import notices (G4.1c).
    let notices = ImportNotices()
    /// The Import Manager (G4.1c).
    let importManager: ImportManager
    /// The Network Resources (G4.1d), and their dialogs and toasts.
    private(set) var networkResources: NetworkResources?
    let networkUI = NetworkResourcesPresenter()
    /// Remote import's HTTP (G4.1d).
    private var remoteHTTP: RemoteHTTP?
    /// The exit run's script, when `--exit-script` names one.
    private let exitScript: ExitScript?

    override init() {
        let (settings, suite) = Self.settings()
        self.settings = settings
        exitScript = Self.exitScript()
        let mesh = MeshNetwork(settings: settings)
        if exitScript != nil { mesh.setEnabled(false) }
        self.mesh = mesh
        let details = SelfDetails(settings: settings, uid: DeviceUID.resolve(suite: suite))
        let me = SelfReporter(settings: settings, details: details, locator: LocationService())
        self.me = me
        units = UnitPreferences(settings: settings, geoid: UnitPreferences.bundledGeoid(),
                                magnetic: UnitPreferences.bundledMagneticModel())
        geocoders = GeocoderRegistry(settings: settings)
        // Chat history and user groups, one file per settings suite (G3.5b).
        let chatStore: ChatStore?
        do {
            chatStore = try ChatStore.appStore(suite: suite)
        } catch {
            NSLog("macTAK: no chat history: \(error)")
            chatStore = nil
        }
        // The file overlays' ATAK directory, one per suite too (G4.1a), and
        // the resolvers that sort imported files into it (G4.1b).
        do {
            let atakDir = try FileOverlays.appDirectory(suite: suite)
            let overlays = FileOverlays(atakDir: atakDir, importers: importers)
            let resolvers = ImportResolvers(atakDir: atakDir, importers: importers)
            // PreferenceControl and ImportPrefResolver (G5, #310)
            let preferences = PreferenceControl(settings: settings, atakDir: atakDir)
            self.preferences = preferences
            resolvers.preferenceControl = preferences
            nonisolated(unsafe) let actionSettings = settings
            resolvers.preferenceImportAction = { actionSettings.string(forKey: ImportPrefResolver.actionKey) }
            resolvers.preferencePrompt = { name, answer in
                Task { @MainActor in answer(Self.askToApplyConfiguration(name)) }
            }
            // GeopackageMapComponent (G4.2b): its importer, and its resolver
            // with the run-time ones
            let geoPackages = GeoPackageImporter(atakDir: atakDir, importers: importers)
            resolvers.addImporterClass(geoPackages.resolver)
            geoPackages.notifier = notices
            geoPackages.fit = { [host] points in host.goTo(points, altitude: nil, marker: false, point: false) }
            overlays.geoPackages = geoPackages
            host.geoPackages = geoPackages
            // 5.5's start-up ImportFilesTask over atakdata, once the store can take files
            let atakdata = try? ImportFilesTask.appDirectory(suite: suite)
            // CotCallback deletes the .cot files it imports from there (G4.5a)
            resolvers.atakdata = atakdata
            // MissionPackageFileIO's watcher on tools/datapackage (G4.5b)
            let packages = (try? FileInfoStore.appStore(suite: suite)).map { files in
                resolvers.missionPackageFiles = files
                return MissionPackageFileIO(env: MissionPackageEnvironment(atakRoot: atakDir, resolvers: resolvers,
                                                                           files: files),
                                            registry: resolvers.registry) { [me] in
                    Self.onMain { me.details.callsign }
                }
            }
            missionPackages = packages
            overlays.onScanned = {
                packages?.enableFileWatching()
                guard let atakdata else { return }
                Task.detached(priority: .utility) { _ = ImportFilesTask(resolvers: resolvers).run(atakdata) }
            }
            // 5.5's ImportFileSortedListener and NotifyingImportListener (G4.1c)
            resolvers.fileSortedListener = overlays.sortedListener
            resolvers.importListener = NotifyingImportListener(notifier: notices)
            // DTEDZCallback's notices (G4.4a)
            resolvers.notice = { [weak notices] id, title, message, tone in
                Task { @MainActor in notices?.post(id: id, title: title, message: message, tone: tone, zoomTo: nil) }
            }
            // the callbacks' toasts (G4.2a: GPXRouteCallback)
            resolvers.toast = { [networkUI] text in
                Task { @MainActor in networkUI.toast(text) }
            }
            // the KMZ resolver's ogr.Open (G4.2a): the engine is main-thread only
            resolvers.ogrDriverName = { [weak host] path in Self.onMain { host?.ogrDriverName(path) } }
            // the FalconView resolvers' Access query (G4.3), on the main thread too
            resolvers.msAccessHasRows = { [weak host] path, table in
                Self.onMain { host?.msAccessHasRows(path, table: table) ?? false }
            }
            // the MVT resolvers' parse (G4.4b), on the main thread too
            resolvers.featureContentParses = { [weak host] path, hint in
                Self.onMain { host?.featureContentParses(path, hint: hint) ?? false }
            }
            overlays.notifier = notices
            overlays.fit = { [host] points in host.goTo(points, altitude: nil, marker: false, point: false) }
            notices.zoomTo = { [weak overlays] path in overlays?.goTo(path: path) }
            host.fileOverlays = overlays
            importResolvers = resolvers
            // 5.5's KML Link and HTTP URL (G4.1d): a login per host in the
            // Keychain, one set per settings suite
            let logins = KeychainHTTPCredentials(label: "macTAK HTTP basic auth" + (suite.map { " (\($0))" } ?? ""))
            let http = RemoteHTTP(credentials: logins)
            let resources = NetworkResources(atakDir: atakDir, fetcher: http, resolvers: resolvers,
                                             importers: importers, settings: settings)
            resources.files = overlays
            resources.notifier = notices
            resources.ui = networkUI
            networkUI.resources = resources
            http.prompt = { [networkUI] url, status in
                await MainActor.run {
                    networkUI.login(url, previousStatus: status, saved: logins.credentials(host: url.host ?? ""))
                }
            }
            remoteHTTP = http
            networkResources = resources
            // the resources are read, and refreshing ones start, once the store can take files
            let scanned = overlays.onScanned
            overlays.onScanned = {
                scanned?()
                resources.getResources()
            }
        } catch {
            NSLog("macTAK: no file overlays: \(error)")
        }
        // The map items kept across launches, one file per suite too (G3.9a).
        let mapItemStore: MapItemStore?
        do {
            mapItemStore = try MapItemStore.appStore(suite: suite)
        } catch {
            NSLog("macTAK: map items won't be kept: \(error)")
            mapItemStore = nil
        }
        connections = ServerConnections(settings: settings, identities: .login, me: me, mesh: mesh,
                                        chatStore: chatStore, mapItemStore: mapItemStore)
        links = TakLinks(connections: connections, details: details)
        connections.overlays.files = host.fileOverlays
        connections.overlays.geoPackages = host.geoPackages
        connections.overlays.resources = networkResources
        importManager = ImportManager(resolvers: importResolvers, settings: settings)
        importManager.resourcesUI = networkUI
        let connections = connections
        remoteHTTP?.takServer = { host in await MainActor.run { connections.connectedServerTLS(host: host) } }
        connections.onRemoteResource = { [weak networkResources] event in networkResources?.receive(event) }
        // a data package's events and failures (G4.5b), on the main thread as
        // the map's importers run there
        if let packages = missionPackages {
            let items = connections.items
            packages.env.importCot = { xml in Self.onMain { items.importPackaged(xml) } }
            packages.env.hasMapItem = { uid in Self.onMain { items.hasItem(uid) } }
            // what a package built here writes and lists (G4.5c)
            let units = self.units, host = self.host
            packages.env.exportCot = { uid in Self.onMain { items.packageEvent(uid, style: units.rangeBearingStyle) } }
            packages.env.describeMapItem = { uid in Self.onMain { items.packageDescription(uid) } }
            packages.env.routePoints = { uid in Self.onMain { items.routePointCount(uid) } }
            packages.env.fileContent = { file in
                Self.onMain { host.fileOverlays?.contentInfo(path: file.standardizedFileURL.path) }
            }
            packages.env.routePointUIDs = { uid in Self.onMain { items.routePointUIDs(uid) } }
            packages.toast = { [networkUI] text in Task { @MainActor in networkUI.toast(text) } }
            packages.alert = { title, message in
                Task { @MainActor in
                    let alert = NSAlert()
                    alert.messageText = title
                    alert.informativeText = message
                    alert.runModal()
                }
            }
        }
        // what a loaded .pref does past the settings (G5, #310)
        if let preferences {
            preferencesLoaded = Self.wirePreferences(preferences, connections: connections, details: details,
                                                     networkUI: networkUI)
        }
        meshEncryption.connections = connections
        meshEncryption.preferences = preferences
        meshEncryption.toast = { [networkUI] text in networkUI.toast(text) }
        // IMPORT_COT (G4.5a): an imported .cot file's event, as if received
        importResolvers?.importCot = { [weak connections] xml in
            Task { @MainActor in connections?.importCot(xml) }
        }
        watcher = InterfaceWatcher { mesh.refresh() }
        markers = MapMarkerSync(host: host, items: connections.items, me: me,
                                routeEditor: connections.routeEditor, units: units)
        pointActions = PointActions(editor: connections.pointEditor, rangeBearing: connections.rangeBearing)
        routeActions = RouteActions(editor: connections.routeEditor, routes: connections.routes)
        featureInspector = FeatureInspector(overlays: host.fileOverlays, settings: settings)
        featureActions = FeatureActions(inspector: featureInspector, rangeBearing: connections.rangeBearing)
        featureEditor = FeatureEditor(overlays: host.fileOverlays, settings: settings)
        tools = MapTools(routeEditor: connections.routeEditor, pointDropper: connections.pointDropper,
                         rangeBearing: connections.rangeBearing, pointEditor: connections.pointEditor)
        // the Data Packages list (G4.5c2)
        if let packages = missionPackages {
            let list = DataPackages(io: packages)
            let overlays = connections.overlays, notices = notices, networkUI = networkUI
            // MissionPackageMapOverlay.toast: a notice titled "Data Package"
            list.postNotice = { id, text in
                notices.post(id: id, title: DataPackages.packageName, message: text, tone: .white, zoomTo: nil)
            }
            list.toast = { text in networkUI.toast(text) }
            list.removeMapItem = { uid in overlays.removeMapItem(uid) }
            list.files = host.fileOverlays
            packages.listed = { manifest, user in Task { @MainActor in list.add(manifest, userName: user) } }
            packages.removedPackage = { file in Task { @MainActor in list.removed(file) } }
            overlays.dataPackages = list
            dataPackages = list
            dataPackagesUI = DataPackagesUI(packages: list, units: units)
        }
        overlayManager = OverlayModel(connections: connections,
                                      host: OverlayManagerApp(engine: host, pointActions: pointActions,
                                                              routeActions: routeActions),
                                      units: units, settings: settings,
                                      featureInspector: featureInspector, featureEditor: featureEditor,
                                      icon: { [markers] uid in markers.icons[uid] })
        super.init()
        let overlayManager = overlayManager, importManager = importManager, networkUI = networkUI
        overlayManager.showImportManager = { importManager.showDialog() }
        if let ui = dataPackagesUI {
            overlayManager.host.dataPackagesUI = ui
            ui.toast = { [networkUI] text in networkUI.toast(text) }
            ui.selectFromOverlays = { tag in overlayManager.startSelect(.dataPackage(tag)) }
            ui.multiSelectDelete = { overlayManager.startSelect(.delete) }
            ui.deleteChecked = { nodes, contents in overlayManager.overlays.delete(nodes, packageContents: contents) }
            ui.packages.showList = { uids in overlayManager.showDataPackages(uids) }
            ui.packages.symbolIcon = { [markers] type in markers.symbolIcon(forType: type) }
        }
        overlayManager.editResource = { r in networkUI.editResource(r, kind: r.isKML ? .kml : .other, forceUpdate: false) }
        networkUI.openList = { overlayManager.openNetworkResources() }
        notices.openNetworkResources = { overlayManager.openNetworkResources() }
        let editor = pointEditor, markers = markers, tools = tools
        let pointActions = pointActions, routeEditor = routeEditor, routeActions = routeActions
        let featureInspector = featureInspector, featureActions = featureActions
        // a running tool takes the click; else a click on a marker or a route shows it, on the map closes it
        host.onMapClick = { pick in
            if tools.click(pick, checkpoint: NSEvent.modifierFlags.contains(.option)) { return }
            if case .item(let uid) = pick {
                if routeEditor.point(of: uid) != nil {
                    routeEditor.inspect(routeEditor.route(withPoint: uid)?.id)
                } else {
                    editor.inspect(uid)
                }
            } else {
                editor.inspect(nil)
                routeEditor.inspect(nil)
                featureInspector.inspect(nil)
            }
        }
        // a click on a route's line shows the route while no tool runs; the
        // route tool takes it as the ground, but its own line does nothing
        host.routeLineAt = { [markers] place, radius in RouteHit.nearest(markers.routeLines, to: place, within: radius) }
        host.onLineClick = { hit in
            if routeEditor.editing == hit.route { return true }
            guard tools.isIdle else { return false }
            routeEditor.inspect(hit.route)
            return true
        }
        host.lineMenu = { hit in routeActions.lineMenu(for: hit) }
        // a click on a feature shows its details while no tool runs; a tool takes it as the ground (G4.2c2)
        host.onFeatureClick = { details in
            guard tools.isIdle else { return false }
            featureInspector.inspect(details)
            return true
        }
        host.featureMenu = { details in featureActions.menu(for: details) }
        // a marker drags to move while no tool runs; the edited route's points while the route tool does
        host.canDrag = { uid in
            tools.active == .route ? routeEditor.canDrag(uid) : tools.isIdle && editor.canMove(uid)
        }
        host.onDragBegan = { uid in routeEditor.beginDrag(uid) }
        host.onDrag = { uid, point in
            if routeEditor.canDrag(uid) { routeEditor.drag(uid, to: .ground(point)) } else { editor.move(uid, to: .ground(point)) }
        }
        host.markerMenu = { uid in routeActions.pointMenu(for: uid) ?? pointActions.menu(for: uid) }
        // a placed or moved point says where its altitude came from
        connections.mapLocator.altitudeSource = { [host] p in host.altitudeSource(at: p) }
        // a click, a delete, a placed point or a tool starting shows at once, not at the next tick
        mapChanges = [
            connections.items.changed.sink { markers.refresh() },
            routeEditor.objectWillChange.sink { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { markers.refresh() } }
            },
            // the inspector shows a point or a route
            editor.$inspected.sink { if $0 != nil { routeEditor.inspect(nil); featureInspector.inspect(nil) } },
            routeEditor.$inspected.sink { if $0 != nil { editor.inspect(nil); featureInspector.inspect(nil) } },
            featureInspector.$inspected.sink { if $0 != nil { editor.inspect(nil); routeEditor.inspect(nil) } },
        ]
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CommsRuntime.configure()
        markers.start()
        // a cleanup only edits the server list and the Keychain: no commo, so
        // nothing connects the server it is about to remove
        if let exitScript, exitScript.cleanupOnly { return runExit(exitScript) }
        do {
            try connections.start()
            watcher.start()
        } catch {
            NSLog("macTAK: commo didn't start: \(error)")
        }
        if let exitScript { runExit(exitScript) }
    }

    /// The tak:// links macOS opens with the app (Info.plist's
    /// CFBundleURLTypes), a launch by one included.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { links.open(url) }
    }

    /// The exit run: the script, then the map fitted to the two points
    /// (once the map runs), or a quit after a cleanup.
    private func runExit(_ script: ExitScript) {
        let run = ExitRun(script: script, connections: connections, identities: .login)
        Task {
            let report = await run.run()
            if script.cleanupOnly {
                // from the run loop, not this Task: terminate's own Task needs
                // the main queue (SignalQuit, G3 trap 19's fix). A timer, as
                // a queued run-loop block waits for something to wake the loop.
                return NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
            }
            let points = [report.dropped, report.peerMarker].compactMap { $0 }
                .map { CotPoint(lat: $0.lat, lon: $0.lon) }
            guard report.passed, !points.isEmpty else { return }
            while host.state != .running { try? await Task.sleep(for: .milliseconds(200)) }
            host.goTo(points, altitude: nil, marker: false, point: false)
        }
    }

    /// `body` on the main actor, from any thread, waiting for its answer: a
    /// data package's tasks and the import resolvers run off it, and the
    /// map's items and the engine live there.
    nonisolated static func onMain<T>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
        return withoutActuallyEscaping(body) { body in
            DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
        }
    }

    /// The script `--exit-script FILE` names; the app quits if it can't be read.
    private static func exitScript() -> ExitScript? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--exit-script") else { return nil }
        guard flag + 1 < arguments.count else { refuse("--exit-script needs a file") }
        do {
            return try ExitScript.load(URL(fileURLWithPath: arguments[flag + 1]))
        } catch {
            refuse("--exit-script \(arguments[flag + 1]): \(error)")
        }
    }

    private static func refuse(_ why: String) -> Never {
        FileHandle.standardError.write(Data("macTAK: \(why)\n".utf8))
        exit(2)
    }

    /// The settings, and the suite's name when --settings-suite names one.
    /// PreferenceControl's hooks: the mesh key to the Keychain, a stream
    /// to the servers (certificates from atak/cert), its toasts, and
    /// PREFERENCES_LOADED re-reading the self details.
    private static func wirePreferences(_ preferences: PreferenceControl, connections: ServerConnections,
                                        details: SelfDetails, networkUI: NetworkResourcesPresenter) -> NSObjectProtocol {
        connections.preferences = preferences
        preferences.keyHandlers["networkMeshKey"] = { [weak connections] value in
            Self.onMain {
                do { try connections?.setMeshKey(value) } catch {
                    NSLog("macTAK: the mesh key wasn't saved: \(error)")
                }
            }
        }
        let certificates = preferences.directory.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("cert", isDirectory: true)
        preferences.addConnection = { [weak connections] connection in
            guard connection.group == "cot_streams" else {
                NSLog("macTAK: no CoT \(connection.group) besides the mesh; \(connection.connectString ?? "null") dropped")
                return
            }
            Self.onMain { connections?.addStream(connection, certificates: certificates) }
        }
        preferences.toast = { [networkUI] text in Task { @MainActor in networkUI.toast(text) } }
        return NotificationCenter.default.addObserver(
            forName: PreferenceControl.preferencesLoaded, object: preferences, queue: .main
        ) { [weak details] _ in
            MainActor.assumeIsolated { details?.reloadPreferences() }
        }
    }

    private var preferencesLoaded: NSObjectProtocol?

    /// ImportPrefResolver's promptBeforeLoad question: not cancelable.
    private static func askToApplyConfiguration(_ name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Preferences"
        alert.informativeText = "Would you like to apply the configuration from \(name)?"
        alert.addButton(withTitle: "Yes")
        alert.addButton(withTitle: "No")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func settings() -> (UserDefaults, String?) {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--settings-suite"), flag + 1 < arguments.count,
              let suite = UserDefaults(suiteName: arguments[flag + 1]) else { return (.standard, nil) }
        return (suite, arguments[flag + 1])
    }

    /// Whether quitting has asked about unsaved data packages.
    private var dataPackagesChecked = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// The engine tears down on its render thread before the process goes:
    /// the JVM is never destroyed (DestroyJavaVM blocks on engine threads).
    /// commo shuts down first, so the servers see the client leave.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // the Data Packages list's dispose: unsaved packages, discarded or saved
        if !dataPackagesChecked, let ui = dataPackagesUI {
            dataPackagesChecked = true
            let reply = ui.shouldQuit()
            if reply == .terminateLater { return .terminateLater }
        }
        Task {
            markers.stop()
            watcher.stop()
            await connections.stop()
            // ImportManagerMapOverlay.onShutDown: content removed on exit, while the store is open
            networkResources?.onShutDown()
            host.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct ContentView: View {
    @EnvironmentObject private var host: EngineHost
    @EnvironmentObject private var me: SelfReporter
    @EnvironmentObject private var units: UnitPreferences
    @EnvironmentObject private var rangeBearing: RangeBearingLines
    @EnvironmentObject private var pointDropper: PointDropper
    @EnvironmentObject private var pointEditor: PointEditor
    @EnvironmentObject private var pointActions: PointActions
    @EnvironmentObject private var routeEditor: RouteEditor
    @EnvironmentObject private var routeActions: RouteActions
    @EnvironmentObject private var connections: ServerConnections
    @EnvironmentObject private var overlayManager: OverlayModel
    @EnvironmentObject private var featureInspector: FeatureInspector
    @EnvironmentObject private var featureEditor: FeatureEditor

    var body: some View {
        NavigationSplitView {
            ScrollViewReader { scroller in
                List {
                    ServersSection()
                    MeshSection()
                    ContactsSection()
                    ChatSection()
                    OverlayManagerSection(model: overlayManager)
                }
                .onChange(of: overlayManager.scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation { scroller.scrollTo(target, anchor: .top) }
                    overlayManager.scrollTarget = nil
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            ZStack(alignment: .bottom) {
                MapView(host: host)
                VStack {
                    RangeBearingPrompt(lines: rangeBearing)
                    PointDropperPrompt(dropper: pointDropper)
                    PointMovePrompt(editor: pointEditor)
                    RoutePrompt(editor: routeEditor)
                }
                .frame(maxHeight: .infinity, alignment: .top)
                status
                FeatureEditToast(editor: featureEditor)
                if host.state == .running && units.selfCoordDisplay != .none {
                    SelfReadoutView(me: me, details: me.details, units: units, host: host)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .inspector(isPresented: Binding(get: { pointEditor.inspected != nil || routeEditor.inspected != nil
                                                       || featureInspector.inspected != nil
                                                       || featureEditor.editing != nil },
                                            set: { if !$0 {
                                                pointEditor.inspect(nil); routeEditor.inspect(nil)
                                                featureInspector.inspect(nil); featureEditor.close()
                                            } })) {
                Group {
                    // the style editor's drop-down over the details it may come from (G4.2c3)
                    if featureEditor.editing != nil {
                        FeatureEditorView(editor: featureEditor, host: host)
                    } else if featureInspector.inspected != nil {
                        FeatureInspectorView(inspector: featureInspector, host: host)
                    } else if routeEditor.inspected != nil {
                        RouteInspector(editor: routeEditor, routes: connections.routes, actions: routeActions)
                    } else {
                        PointInspector(editor: pointEditor, markers: connections.markers, actions: pointActions)
                    }
                }
                .inspectorColumnWidth(min: 240, ideal: 300, max: 380)
            }
            .toolbar {
                PointDropperToolButton(dropper: pointDropper, mapRunning: host.state == .running)
                RangeBearingToolButton(lines: rangeBearing, mapRunning: host.state == .running)
                RouteToolButton(editor: routeEditor, mapRunning: host.state == .running)
                DataPackageToolButton(model: overlayManager)
            }
            .modifier(PointActionPresenter(actions: pointActions, markers: connections.markers,
                                           connections: connections))
            .modifier(RouteActionPresenter(actions: routeActions, routes: connections.routes,
                                           connections: connections))
        }
    }

    @ViewBuilder private var status: some View {
        switch host.state {
        case .idle, .starting:
            Text("Starting the map…").padding(8).background(.regularMaterial, in: Capsule()).padding()
        case .failed(let why):
            Text(why).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding()
        case .running:
            EmptyView()
        }
    }
}

/// The engine's Metal view inside SwiftUI. The view is made once and kept:
/// the engine renders into its layer from its own thread.
struct MapView: NSViewRepresentable {
    let host: EngineHost

    func makeNSView(context: Context) -> MetalView {
        let view = MetalView(frame: .zero, log: { _ in })
        // Start one run-loop turn after the view is first sized: SwiftUI
        // resizes it again while it settles the window's layout, and the
        // engine's window surface must be created at the layer's final
        // drawable size (G3 trap 1).
        view.onReady = { v in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    host.attach(v)
                    v.window?.makeFirstResponder(v)
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: MetalView, context: Context) { }
}
