// EngineHost.swift — the app's one engine: boots the JVM, starts the map on
// the first MetalView that is ready (in a window, laid out), and winds the render thread down
// when the app quits. Main thread only (the JNIEnv is bound to it).

import AppKit
import MacTAKComms
import MacTAKCore
import MacTAKCot

@MainActor
final class EngineHost: ObservableObject {
    enum State: Equatable {
        case idle, starting, running
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private var engine: EngineBridge?
    private weak var view: MetalView?
    private var poll: Timer?
    /// A single click on the map, as the marker under it or the ground
    /// (G3.8b/c); markers in `unclickable` are looked through.
    var onMapClick: ((MapPick) -> Void)?
    var unclickable: Set<String> = []
    /// Whether a press on the marker `uid` drags it (G3.9c).
    var canDrag: ((String) -> Bool)?
    /// The dragged marker over the ground at a point.
    var onDrag: ((String, CotPoint) -> Void)?
    /// The menu for a right-click on the marker `uid`, or nil (G3.9c).
    var markerMenu: ((String) -> NSMenu?)?
    /// A press on the marker `uid` that drags it (G3.10c).
    var onDragBegan: ((String) -> Void)?
    /// The route line near a clicked place within a radius in metres, or
    /// nil (G3.10c).
    var routeLineAt: ((CotPoint, Double) -> RouteHit?)?
    /// A click on a route line; false lets it through to the ground.
    var onLineClick: ((RouteHit) -> Bool)?
    /// The menu for a right-click on a route line, or nil.
    var lineMenu: ((RouteHit) -> NSMenu?)?
    /// A click on a feature of the file overlays or a GeoPackage (G4.2c2);
    /// true when it was taken (false: the click goes on as the ground).
    var onFeatureClick: ((FeatureDetails) -> Bool)?
    /// A feature's right-click menu (5.5's feature radial).
    var featureMenu: ((FeatureDetails) -> NSMenu?)?
    private var dragged: String?
    /// The file overlays (G4.1a): their store opens under its ATAK
    /// directory, and its launch scan runs once the store is open.
    var fileOverlays: FileOverlays?
    /// The GeoPackage layers (G4.2b): they open with the map, beside the
    /// file overlays' store.
    var geoPackages: GeoPackageImporter?

    /// Start the engine on `view` (once per process: a process gets one JVM).
    func attach(_ view: MetalView) {
        guard state == .idle else { return }
        state = .starting
        do {
            let launch = try LaunchConfig.load()
            launch.applyEnvironment()
            let jvm = try JavaBoot.start(classpath: launch.resolvedClasspath, options: launch.resolvedJvmOptions)
            SignalQuit.install()        // after the JVM: its handlers would replace ours (#226)
            let engine = try EngineBridge(jni: jvm.jni)
            engine.onFailure = { msg in
                fputs("macTAK: engine bridge broke: \(msg)\n", stderr)
                exit(2)
            }
            let (w, h) = view.pixelSize
            try engine.start(layer: view.metalLayer, width: w, height: h, dpi: view.dpi,
                             config: launch.mapConfig(atakDir: fileOverlays?.atakDir.path))
            view.connect(to: engine)
            view.onClick = { [weak self, weak view] x, y in
                guard let self, let view else { return }
                MainActor.assumeIsolated { self.clicked(x: x, y: y, scale: Float(view.backingScale)) }
            }
            view.grabsItem = { [weak self, weak view] x, y in
                guard let self, let view else { return false }
                return MainActor.assumeIsolated { self.grab(x: x, y: y, scale: Float(view.backingScale)) }
            }
            view.onItemDrag = { [weak self] x, y in
                MainActor.assumeIsolated { self?.drag(x: x, y: y) }
            }
            view.contextMenu = { [weak self, weak view] x, y in
                guard let self, let view else { return nil }
                return self.menu(x: x, y: y, scale: Float(view.backingScale))
            }
            self.engine = engine
            self.view = view
            watchOcclusion(of: view.window)
            startPolling()
        } catch {
            fputs("macTAK: the map didn't start: \(error)\n", stderr)
            state = .failed("\(error)")
        }
    }

    /// Centre the map on (lat, lon); nothing until the map runs.
    func panTo(lat: Double, lon: Double) {
        guard state == .running else { return }
        engine?.panTo(lat: lat, lon: lon)
    }

    /// The Overlay Manager's GoTo (G3.11b, EngineBridge.goTo); nothing
    /// until the map runs.
    func goTo(_ points: [CotPoint], altitude: Double?, marker: Bool, point: Bool) {
        guard state == .running, !points.isEmpty else { return }
        engine?.goTo(points.map { ($0.lat, $0.lon) }, altitude: altitude, marker: marker, point: point)
    }

    /// The view as 5.5's FOVFilter.MapState reads it (G3.11b); nil until
    /// the map has drawn.
    var viewState: EngineBridge.ViewState? {
        guard state == .running else { return nil }
        return engine?.viewState()
    }

    /// An asset's bytes (G3.11b: the Overlay Manager's icons); nil until
    /// the map runs.
    func asset(_ path: String) -> [UInt8]? {
        guard state == .running else { return nil }
        return engine?.asset(path)
    }

    /// One of 5.5's drawables as PNG bytes (G4.2c3, `EngineBridge.drawable`);
    /// nil for one macTAK doesn't ship as a bitmap, and until the map runs.
    func drawable(_ name: String) -> [UInt8]? {
        guard state == .running else { return nil }
        return engine?.drawable(name)
    }

    /// A KMZ's own icon, `zip://ARCHIVE!/ENTRY` (G4.2c1); nil until the
    /// map runs.
    func zipEntry(_ uri: String) -> [UInt8]? {
        guard state == .running else { return nil }
        return engine?.zipEntry(uri)
    }

    /// A Metadata tab request's entry in the feature's file (G4.2c2,
    /// `EngineBridge.metadataEntry`); nil until the map runs.
    func metadataEntry(file: String, url: String) -> [UInt8]? {
        guard state == .running else { return nil }
        return engine?.metadataEntry(file: file, url: url)
    }

    /// An http(s) icon (G4.2c1), as `EngineBridge.remoteIcon` gives it;
    /// nil until the map runs.
    func remoteIcon(_ uri: String) -> [UInt8]? {
        guard state == .running else { return nil }
        return engine?.remoteIcon(uri)
    }

    /// Where the altitude at a place comes from; nil until the map runs.
    func altitudeSource(at p: CotPoint) -> String? {
        guard state == .running else { return nil }
        return engine?.altitudeSource(lat: p.lat, lon: p.lon)
    }

    /// Half a 32-point marker icon: a click this near a marker's point picks it.
    static let markerHitPoints: Float = 16
    /// A click this near a route's line picks it.
    static let lineHitPoints: Float = 8

    private func clicked(x: Float, y: Float, scale: Float) {
        guard let onMapClick, let engine = markerEngine else { return }
        if let uid = marker(x: x, y: y, scale: scale) {
            onMapClick(.item(uid))
        } else if let uid = highlightItem(x: x, y: y, scale: scale) {
            // the outline sits on the item; a click on it is a click on the item
            onMapClick(.item(uid))
        } else if let g = ground(engine, x: x, y: y) {
            if let hit = line(engine, at: g, x: x, y: y, scale: scale), onLineClick?(hit) == true { return }
            if let f = feature(engine, at: g, x: x, y: y), onFeatureClick?(f) == true { return }
            onMapClick(.ground(g))
        }
    }

    /// The route line within `lineHitPoints` of a surface pixel whose
    /// ground is `g`: the radius is measured on the ground beside it.
    private func line(_ engine: EngineBridge, at g: CotPoint, x: Float, y: Float, scale: Float) -> RouteHit? {
        guard let routeLineAt, let side = ground(engine, x: x + Self.lineHitPoints * scale, y: y) else { return nil }
        let radius = Geodesy.distance(lat1: g.lat, lon1: g.lon, lat2: side.lat, lon2: side.lon)
        return routeLineAt(g, radius)
    }

    /// The feature under a surface pixel whose ground is `g` (the click
    /// point 5.5 keeps on its map item).
    private func feature(_ engine: EngineBridge, at g: CotPoint, x: Float, y: Float) -> FeatureDetails? {
        engine.featureAt(x: x, y: y).flatMap { FileOverlays.details($0, clickPoint: g) }
    }

    /// The clickable marker under a surface pixel.
    private func marker(x: Float, y: Float, scale: Float) -> String? {
        guard let uid = markerEngine?.markerAt(x: x, y: y, radius: Self.markerHitPoints * scale),
              !unclickable.contains(uid) else { return nil }
        return uid
    }

    /// The item under a map-select highlight, when that highlight is the
    /// marker the click hit. The highlight is unclickable, so `marker`
    /// looked through it.
    private func highlightItem(x: Float, y: Float, scale: Float) -> String? {
        guard let uid = markerEngine?.markerAt(x: x, y: y, radius: Self.markerHitPoints * scale) else { return nil }
        return MapItemSelectTool.itemUID(highlight: uid)
    }

    private func ground(_ engine: EngineBridge, x: Float, y: Float) -> CotPoint? {
        engine.groundAt(x: x, y: y).map { CotPoint(lat: $0.lat, lon: $0.lon, hae: $0.hae ?? CotPoint.unknown) }
    }

    /// A press: whether it is on a marker that drags.
    private func grab(x: Float, y: Float, scale: Float) -> Bool {
        dragged = marker(x: x, y: y, scale: scale).flatMap { canDrag?($0) == true ? $0 : nil }
        if let dragged { onDragBegan?(dragged) }
        return dragged != nil
    }

    private func drag(x: Float, y: Float) {
        guard let uid = dragged, let engine = markerEngine, let g = ground(engine, x: x, y: y) else { return }
        onDrag?(uid, g)
    }

    private func menu(x: Float, y: Float, scale: Float) -> NSMenu? {
        if let uid = marker(x: x, y: y, scale: scale) { return markerMenu?(uid) }
        guard let engine = markerEngine, let g = ground(engine, x: x, y: y) else { return nil }
        if let hit = line(engine, at: g, x: x, y: y, scale: scale) { return lineMenu?(hit) }
        return feature(engine, at: g, x: x, y: y).flatMap { featureMenu?($0) }
    }

    /// The engine, once the map runs and takes markers (G3.7b); nil before.
    /// ogr.Open(path)'s driver name, for the KMZ resolver (G4.2a); nil
    /// until the engine runs, as when OGR can't open the path.
    func ogrDriverName(_ path: String) -> String? {
        guard state == .running, let engine else { return nil }
        return engine.ogrDriverName(path: path)
    }

    /// Whether the Access database at `path` has a row in `table`, for the
    /// FalconView resolvers (G4.3); false until the engine runs.
    func msAccessHasRows(_ path: String, table: String) -> Bool {
        guard state == .running, let engine else { return false }
        return engine.msAccessHasRows(path: path, table: table)
    }

    /// Whether the engine parses `path` as feature content with `hint`, for
    /// the MVT resolvers (G4.4b); false until the engine runs.
    func featureContentParses(_ path: String, hint: String) -> Bool {
        guard state == .running, let engine else { return false }
        return engine.featureContentParses(path: path, hint: hint)
    }

    var markerEngine: EngineBridge? {
        guard state == .running, let engine, engine.markersReady else { return nil }
        return engine
    }

    private func startPolling() {
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }

    private func tick() {
        guard let engine else { return }
        switch engine.pollStatus() {
        case .rendering: break
        case .frameDone:
            if state != .running { state = .running }
            fileOverlays?.scanWhenReady(engine)
            fileOverlays?.poll()
            geoPackages?.attach(engine)
            geoPackages?.poll()
        case .exited:
            poll?.invalidate()
            if case .failed = state { return }
            state = .failed("the map stopped (code \(engine.exitCode())); see the console log")
        }
    }

    private func watchOcclusion(of window: NSWindow?) {
        guard let window else { return }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                               object: window, queue: .main) { [weak self] note in
            guard let w = note.object as? NSWindow else { return }
            let shown = w.occlusionState.contains(.visible)
            MainActor.assumeIsolated { self?.engine?.setVisible(shown) }
        }
    }

    /// Ask the render thread to tear down and wait (bounded) for it, pumping
    /// the run loop: AppKit's terminate path would wedge on .terminateLater
    /// (the G2 shell's applicationShouldTerminate records why).
    func shutdown() {
        guard let engine, engine.pollStatus() != .exited else { return }
        engine.stop()
        let deadline = Date().addingTimeInterval(10)
        while engine.pollStatus() != .exited && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }
}

/// The file overlays reach the engine's store through the bridge (G4.1a).
extension EngineBridge: OverlayEngine {}

/// The GeoPackage layers reach the engine through the bridge (G4.2b).
extension EngineBridge: GeoPackageEngine {}
