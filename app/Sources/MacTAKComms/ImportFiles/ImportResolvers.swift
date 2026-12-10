// ImportResolvers.swift — the resolver side of ATAK 5.5's
// ImportExportMapComponent (G4.1b):
//
// - `kernelSorters` is ImportFilesTask.GetKernelSorters: a fresh list of
//   resolvers in 5.5's order, each set up by initImportResolver;
// - initImportResolver gives each resolver ImportReceiver (a sorted file
//   goes to the importer for its content and MIME type) and the callback
//   registry's callbacks; cleanupResolvers takes them off.
//
// 5.5's other two listeners there come with the Import Manager (G4.1c):
// ImportFileSortedListener (go to the file's content handler, before the
// receiver; FileOverlays.sortedListener) and NotifyingImportListener
// ("Finished Import: <name>" with SHOW_NOTIFICATIONS, its tap zooming to
// the file). The app sets both before it imports anything. The Overlay
// Manager refreshes when the engine has parsed (FileOverlays.poll).

import Foundation

public final class ImportResolvers: @unchecked Sendable {
    /// 5.5's GetKernelSorters order, by class: each later G4 PR ports its
    /// resolvers into their place here. ImportMissionV1PackageResolver is
    /// twice: strict after the user icon sets, then non-strict last.
    public static let kernelOrder = [
        "ImportKMLResolver", "ImportAlternateContactResolver", "ImportCotResolver", "ImportDRWResolver",
        "ImportDTEDResolver", "ImportDTEDZv1Resolver", "ImportDTEDZv2Resolver", "ImportGeoJsonResolver",
        "ImportGeoJsonZResolver", "ImportGMLResolver", "ImportGMLZResolver", "ImportGPXResolver",
        "ImportGPXRouteResolver", "ImportLPTResolver", "ImportMVTResolver", "ImportMVTResolver(.mbtiles)",
        "ImportPrefResolver", "ImportSHPResolver", "ImportSHPZResolver", "ImportMissionV1PackageResolver",
        "ImportMissionV2PackageResolver", "ImportUserIconSetResolver", "ImportTXTResolver(.txt)",
        "ImportTXTResolver(.xml)",
        // then the dynamically registered resolvers (GeoPackageImportResolver), then:
        "ImportLayersResolver", "ImportSupportInfoResolver", "ImportVideoResolver", "ImportAPKResolver",
        "ImportTilesetResolver", "ImportKMZPackageResolver", "ImportGRGResolver", "ImportKMZResolver",
        "ImportSQLiteResolver", "ImportJSONPrefResolver", "ImportCertResolver", "ImportJPEGResolver(.jpg)",
        "ImportJPEGResolver(.jpeg)", "ImportINFZResolver", "ImportMissionV1PackageResolver(non-strict)",
    ]

    /// 5.5's atak/ directory.
    public let atakDir: URL
    public let registry: ImportResolverCallbackRegistry
    private let receiver: ImportReceiver
    private let lock = NSLock()
    /// ImportExportMapComponent's kernel importer resolvers, added at run
    /// time (GeoPackageImportResolver, G4.2b); GetKernelSorters puts them
    /// after the TXT resolvers.
    private var dynamic: [ImportResolver] = []
    /// ImportFilesTask's extensions: its static list, less the video and
    /// imagery suffixes 5.5 adds from its video and imagery types (G4.7),
    /// and those addImporterClass registers ("gpkg", G4.2b).
    private var extensions: Set<String> = [
        "dpk", "zip", "kml", "kmz", "lpt", "drw", "xml", "txt", "pref", "cot", "sqlite", "shp", "gml", "gpx",
        "geojson", "mvt", "jpg", "jpeg", "png", "csv", "inf", "infz", "apk",
    ]
    /// ImportFileSortedListener: told of a sorted file first.
    public var fileSortedListener: (any FileSortedListener)?
    /// NotifyingImportListener.
    public var importListener: (any ImportListener)?
    /// The engine's ogr.Open, for the KMZ resolver's last check (G4.2a);
    /// with none, no KMZ matches.
    public var ogrDriverName: ImportKMZResolver.OGRDriverName?
    /// The engine's Access query, for the DRW and LPT resolvers (G4.3);
    /// with none, neither matches.
    public var msAccessHasRows: MsAccessHasRows?
    /// The engine's feature-content parse, for the MVT resolvers (G4.4b);
    /// with none, neither matches (nor does either in 5.5, which registers
    /// no "MVT" provider).
    public var featureContentParses: FeatureContentParses?
    /// Toast.LENGTH_LONG, for the callbacks' toasts (GPXRouteCallback);
    /// called on the sorting thread.
    public var toast: (@Sendable (String) -> Void)?
    /// NotificationUtil's post, for DTEDZCallback's notices (G4.4a);
    /// called on the sorting thread.
    public var notice: DTEDZCallback.Notice?
    /// IMPORT_COT, for CotCallback (G4.5a): an imported event's text, as
    /// if received; with none, the event goes nowhere.
    public var importCot: CotCallback.ImportCot?
    /// The app's atakdata directory, whose .cot files CotCallback deletes
    /// once imported.
    public var atakdata: URL?
    /// PreferenceControl, for ImportPrefResolver (G5, #310); with none, no
    /// .pref file sorts.
    public var preferenceControl: PreferenceControl?
    /// pref_import_pref_action's value, for ImportPrefResolver.
    public var preferenceImportAction: (@Sendable () -> String?)?
    /// ImportPrefResolver's question before it applies a file's other
    /// preferences.
    public var preferencePrompt: ImportPrefResolver.Prompt?
    /// The data package watcher's file store (G4.5b), from which
    /// MissionPackageCallback drops a package it overwrites.
    public var missionPackageFiles: FileInfoStore?

    /// 5.5's FileSystemUtils.TOOL_DATA_DIRECTORY + "/" +
    /// R.string.mission_package_folder.
    public static let missionPackageDirectory = "tools/datapackage"

    /// 5.5's FileSystemUtils.DTED_DIRECTORY.
    public static let dtedDirectory = "DTED"

    public init(atakDir: URL, importers: ImporterManager,
                registry: ImportResolverCallbackRegistry = ImportResolverCallbackRegistry()) {
        self.atakDir = atakDir
        self.registry = registry
        receiver = ImportReceiver(importers: importers)
        // registerCallbacks' entries, as each one's resolver is ported
        registry.register(ImportGPXResolver.self, .init(fileSorted: [GPXRouteCallback { [weak self] text in
            self?.toast?(text)
        }]))
        let dtedz = DTEDZCallback(dtedDir: atakDir.appendingPathComponent(Self.dtedDirectory, isDirectory: true)) {
            [weak self] id, title, message, tone in self?.notice?(id, title, message, tone)
        }
        registry.register(ImportDTEDZResolver.self, .init(beginImport: [dtedz], fileSorted: [dtedz]))
        let cot = CotCallback(atakdata: { [weak self] in self?.atakdata }) { [weak self] xml in self?.importCot?(xml) }
        registry.register(ImportCotResolver.self, .init(beginImport: [cot]))
        let missionPackage = MissionPackageCallback(kernelSorters: { [weak self] in self?.kernelSorters() ?? [] },
                                                    cleanup: { [weak self] in self?.cleanup($0) },
                                                    files: { [weak self] in self?.missionPackageFiles })
        registry.register(ImportMissionPackageResolver.self, .init(match: [missionPackage], beginImport: [missionPackage]))
    }

    /// GetKernelSorters: the ported resolvers in 5.5's order, initialised.
    /// `kmzStrict` is the KMZ resolver's strict mode (the import task's
    /// FlagKMZStrictMode). Clean them up (`cleanup`) when done.
    public func kernelSorters(kmzStrict: Bool = false) -> [ImportResolver] {
        let overlays = atakDir.appendingPathComponent(SpatialDbContentSource.overlaysDirectory, isDirectory: true)
        let dted = atakDir.appendingPathComponent(Self.dtedDirectory, isDirectory: true)
        let missionPackages = atakDir.appendingPathComponent(Self.missionPackageDirectory, isDirectory: true)
        var sorters: [ImportResolver] = [
            ImportKMLResolver(displayName: "KML File", destinationDir: overlays),
            // 5.5's destination is FileSystemUtils.getRoot(); its file stays where it is
            ImportCotResolver(displayName: "CoT Event", destinationDir: atakDir),
            ImportDRWResolver(displayName: "DRW File", destinationDir: overlays, msAccessHasRows: msAccessHasRows),
            ImportDTEDResolver(displayName: "DTED Cell", destinationDir: dted),
            ImportDTEDZv1Resolver(displayName: "Zipped DTED directories", destinationDir: dted),
            ImportDTEDZv2Resolver(displayName: "Zipped DTED directories", destinationDir: dted),
            ImportGeoJsonResolver(displayName: "GeoJSON", destinationDir: overlays),
            ImportGeoJsonZResolver(displayName: "Zipped GeoJSON", destinationDir: overlays),
            ImportGMLResolver(displayName: "GML", destinationDir: overlays),
            ImportGMLZResolver(displayName: "Zipped GML", destinationDir: overlays),
            ImportGPXResolver(displayName: "GPX File", destinationDir: overlays),
            ImportGPXRouteResolver(displayName: "GPX File", destinationDir: overlays),
            // 5.5 names it with R.string.gpx_file
            ImportLPTResolver(displayName: "GPX File", destinationDir: overlays, msAccessHasRows: msAccessHasRows),
            ImportMVTResolver(displayName: "Mapbox Vector Tiles", destinationDir: overlays,
                              featureContentParses: featureContentParses),
            ImportMVTResolver(ext: ".mbtiles", displayName: "Mapbox Vector Tiles", destinationDir: overlays,
                              featureContentParses: featureContentParses),
        ]
        if let preferenceControl {
            sorters.append(ImportPrefResolver(displayName: "Preference File", control: preferenceControl,
                                              action: preferenceImportAction ?? { nil },
                                              prompt: preferencePrompt))
        }
        sorters += [
            ImportSHPResolver(displayName: "Shapefile", destinationDir: overlays),
            ImportSHPZResolver(displayName: "Zipped Shapefile", destinationDir: overlays),
            ImportMissionV1PackageResolver(destinationDir: missionPackages, displayName: "Data Package", strict: true),
            ImportMissionV2PackageResolver(destinationDir: missionPackages, displayName: "Data Package", strict: true),
        ]
        lock.lock()
        sorters += dynamic
        lock.unlock()
        sorters += [
            ImportKMZResolver(displayName: "KMZ File", destinationDir: overlays, strict: kmzStrict,
                              ogrDriverName: ogrDriverName),
            // finally if its a zip (but has no manifest) lets create a Mission Package out of it
            ImportMissionV1PackageResolver(destinationDir: missionPackages, displayName: "Data Package", strict: false),
        ]
        sorters.forEach(initImportResolver)
        return sorters
    }

    /// addImporterClass: a resolver for every later list, once, its
    /// extension registered (ImportFilesTask.registerExtension).
    public func addImporterClass(_ resolver: ImportResolver) {
        lock.lock()
        defer { lock.unlock() }
        guard !dynamic.contains(where: { $0 === resolver }) else { return }
        dynamic.append(resolver)
        if let ext = Self.bareExtension(resolver.ext) { extensions.insert(ext) }
    }

    /// removeImporterClass: its extension leaves the list too
    /// (unregisterExtension), even one the static list had, as in 5.5.
    public func removeImporterClass(_ resolver: ImportResolver) {
        lock.lock()
        defer { lock.unlock() }
        guard dynamic.contains(where: { $0 === resolver }) else { return }
        dynamic.removeAll { $0 === resolver }
        if let ext = Self.bareExtension(resolver.ext) { extensions.remove(ext) }
    }

    /// ImportFilesTask.getSupportedExtensions: what the Import Manager's
    /// file browser shows, without dots.
    public var supportedExtensions: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return extensions
    }

    /// registerExtension's form: a leading dot dropped; nil for none.
    private static func bareExtension(_ ext: String?) -> String? {
        guard var ext, !ext.isEmpty else { return nil }
        if ext.hasPrefix(".") { ext.removeFirst() }
        return ext
    }

    /// initImportResolver.
    public func initImportResolver(_ resolver: ImportResolver) {
        if let fileSortedListener { resolver.addFileSortedListener(fileSortedListener) }
        resolver.addFileSortedListener(receiver)
        if let importListener { resolver.addFileImportedListener(importListener) }
        registry.registerResolver(resolver)
    }

    /// cleanupResolvers.
    public func cleanup(_ resolvers: [ImportResolver]) {
        for r in resolvers {
            if let fileSortedListener { r.removeFileSortedListener(fileSortedListener) }
            r.removeFileSortedListener(receiver)
            if let importListener { r.removeFileImportedListener(importListener) }
            registry.unregisterResolver(r)
        }
    }
}

/// 5.5's ImportReceiver as a FileSortedListener: the sorted file goes to the
/// importer for its content and MIME type, off the sorting thread (5.5's
/// ImportParserThread pool; here the main actor, where importers run).
final class ImportReceiver: FileSortedListener, @unchecked Sendable {
    private let importers: ImporterManager

    init(importers: ImporterManager) {
        self.importers = importers
    }

    func onFileSorted(_ n: ImportResolver.FileSortedNotification) {
        guard !n.dstUri.isEmpty, let uri = URL(string: n.dstUri) else {
            NSLog("ImportReceiver: Import requires URI or URI list.")
            return
        }
        let options = ImportOptions(showNotifications: n.sortFlags.contains(.showNotifications),
                                    zoomToFile: n.sortFlags.contains(.zoomToFile),
                                    hideFile: n.sortFlags.contains(.hideFile))
        let importers = importers
        Task { @MainActor in
            // 5.5 asks the MarshalManager when the type is missing; every
            // ported resolver gives both
            guard let importer = importers.findImporter(contentType: n.contentType, mime: n.mimeType) else {
                NSLog("ImportReceiver: failed to import \(n.dstUri), no Importer found.")
                return
            }
            _ = importer.importData(uri, mime: n.mimeType, options: options)
        }
    }
}
