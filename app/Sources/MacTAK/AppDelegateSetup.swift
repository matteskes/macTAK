// AppDelegateSetup.swift — the static factories `AppDelegate.init` calls:
// the stores (chat history, map items) and the file-import setup under the
// ATAK directory (G4.1–G4.5, G5 #310).

import AppKit
import Foundation
import MacTAKComms
import MacTAKCore

/// What `AppDelegate.init` builds under the ATAK directory (G4.1–G4.5, G5 #310).
struct FileImport {
    let preferences: PreferenceControl
    let resolvers: ImportResolvers
    let missionPackages: MissionPackageFileIO?
    let remoteHTTP: RemoteHTTP
    let networkResources: NetworkResources
}

extension AppDelegate {
    /// Chat history and user groups, one file per settings suite (G3.5b); nil, logged, if it can't open.
    static func openChatStore(suite: String?) -> ChatStore? {
        do {
            return try ChatStore.appStore(suite: suite)
        } catch {
            NSLog("macTAK: no chat history: \(error)")
            return nil
        }
    }

    /// The map items kept across launches, one file per suite too (G3.9a); nil, logged, if it can't open.
    static func openMapItemStore(suite: String?) -> MapItemStore? {
        do {
            return try MapItemStore.appStore(suite: suite)
        } catch {
            NSLog("macTAK: map items won't be kept: \(error)")
            return nil
        }
    }

    /// The file overlays' ATAK directory, one per suite too (G4.1a), the resolvers that sort imported
    /// files into it (G4.1b), and what hangs off them; nil, logged, without an ATAK directory.
    static func makeFileImport(suite: String?, settings: UserDefaults, host: EngineHost,
                               importers: ImporterManager, notices: ImportNotices,
                               networkUI: NetworkResourcesPresenter, me: SelfReporter) -> FileImport? {
        do {
            let atakDir = try FileOverlays.appDirectory(suite: suite)
            let overlays = FileOverlays(atakDir: atakDir, importers: importers)
            let resolvers = ImportResolvers(atakDir: atakDir, importers: importers)
            // PreferenceControl and ImportPrefResolver (G5, #310)
            let preferences = PreferenceControl(settings: settings, atakDir: atakDir)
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
            // the resources are read, and refreshing ones start, once the store can take files
            let scanned = overlays.onScanned
            overlays.onScanned = {
                scanned?()
                resources.getResources()
            }
            return FileImport(preferences: preferences, resolvers: resolvers, missionPackages: packages,
                              remoteHTTP: http, networkResources: resources)
        } catch {
            NSLog("macTAK: no file overlays: \(error)")
            return nil
        }
    }
}