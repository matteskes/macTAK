# Roadmap: ATAK-CIV → Native macOS (Pathway C)

Gate-gated plan. Each gate has: **objective → exit criteria (demo artifact) → fallback if it fails**. A failing gate is a decision point, not a dead end; the two branch points (G1, G2) have pre-analyzed alternates. Estimates assume the team shape in `feasibility-report.md`.

## G0 — Engine builds on macOS arm64 (the 2-week spike)

> **Status: G0 CLOSED 2026-11-02** — ~460 TUs compile and link into `libtakengine.dylib` (9.6 MB, Mach-O arm64) via the spike wrapper + 3-file GDAL-drift patch set, **and** `publishToMavenLocal` lands all five kernel Java modules (annotation/port/shared/engine/all 0.59.1) in mavenLocal on Zulu 8 arm64 (public-artifact android-port transplant; `-PuseTakRepo` restores upstream). Headless `dlopen` smoke passes. See `../dev/spike/g0/NOTES.md`.

**Objective:** Compile `takkernel/engine` C++ on macOS 26/27 arm64 using the in-tree `elseif(APPLE)` branch.

1. Tooling: Xcode current; CMake ≥ 3.25; Conan 1.59 (as pinned) *or* map deps to Homebrew/vcpkg.
2. Deps: build or substitute the `MacOSSources.cmake` set — `spatialite, gdal(2.4.4-mod), geos, proj, las, charset, z`; decide GLES provider stub for now (link placeholder).
3. `cmake -B build -DCMAKE_OSX_ARCHITECTURES=arm64 -S takkernel/engine/src/main/cpp` with the macOS branch active; fix compile errors (expect: C++ standard drift from 2016-era code, missing `macos-64` distfiles like MrSID → stub or omit raster drivers).
4. takkernel Java: `gradlew publishToMavenLocal -PkernelBuildTarget=java` on a macOS JVM (Java 8 language level; newer JVM runtime acceptable).

**Exit:** `libtakengine` (.dylib/.jnilib) + takkernel JARs produced on arm64. **Fallback:** x86_64-under-Rosetta build as interim target (gate passes with a documented perf penalty); if neither compiles within 3 weeks of effort, Pathway C is re-scored High-Risk (this is the single largest unknown).

## G1 — Headless engine + CoT round-trip (2–3 mo)

> **Status: DONE (2026-11-04).** M1 (2026-11-02): engine loads in-process from a Zulu 8 JVM via the JNI glue. M2 (2026-11-03): `dev/g1/headless/atak-headless --connect HOST:PORT` runs the commoncommo stack headless; CoT round-trip verified against FreeTAKServer and OpenTAKServer (two clients, marker + presence relayed both ways). M3 (2026-11-03): `atak-headless --layer FILE` opens GeoJSON/GPKG/KML/SHP through the native OGR provider into `PersistentDataSourceFeatureDataStore2` and reads them back via `FeatureDataStore2` — the offline-layer criterion, headless; four-format canary in CI. M4 (2026-11-04): one JVM loads engine + comms together; received CoT is persisted through the engine's `DatabaseImpl` JNI into a sqlite tracks DB (`--db`) and the latest fix per uid is printed on exit — the exit demo below, witnessed on OpenTAKServer over TCP and SSL (`--cert/--ca` from an ATAK data package) and hermetically in CI. **G1.5 follow-ups (2026-11-05, #27–#32):** `atak-headless --datapackage FILE` resolves an ATAK data package — CoT host:port from `preference.pref`'s `cot_streams`, the callsign, and the PKCS#12 pair — behind a hardened pure-JDK importer (XXE/Zip-Slip/size caps, bracketed IPv6 literals, exact `ssl`/`tls`/`tcp` proto-token match, cert temp dir cleaned on every exit); CI's `jvm-tests` job now compile-gates the launcher. See `../dev/g1/NOTES.md` §G1.5.

**Objective:** JVM process on macOS: engine loads, offline map layer opens, CoT in/out via commoncommo.

- Host = JVM (takkernel `java` target; `engine/src/jre` pattern). Comms via commoncommo JNI (or its ObjC bindings from Swift — decide here; JNI keeps one process, ObjC suits a split-process design later). **Decided: JNI, one process** — G1 M2 built the commo JNI stack headless; M4 loads engine + comms in one JVM, which is what lets received CoT persist through the engine's `DatabaseImpl` JNI into the tracks DB.
- Test: connect to FreeTAKServer (or `takproto`-aware peer), send/recv CoT, persist to the engine's tracks DB; `flighttactics/TAKTracker` as MIT-licensed protocol cross-reference.

*Pre-validated 2026-11-02 (see `pathway-a.md` §FTS round-trip): the same FreeTAKServer container + Mac-side wiring this gate's nightly job will reuse already streams CoT both ways with the reference client as witness (WinTAK presence relayed to an independent listener; injected markers delivered back). Known traps for the integration job: the `vigsecdrone/freetakserver` image swaps port roles (8087 plaintext / 8089 SSL), FTS registers a client only after its first message (send a handshake), and zombie client sockets accumulate — restart the container between runs. The fallback branch also has a second proof beyond TAKTracker: a ~150-line stdlib Python CoT client (`../dev/reference/tools/`) performed the same witnessed round-trip.*

**Exit:** CLI demo: `./atak-headless --connect fts.example:8087` streams positions both ways and plots them in-memory. **Fallback (branch):** if commoncommo-on-macOS drags, implement CoT transport directly (Swift `Network.framework` + `takcot` XSD + `takproto` protobufs, TAKTracker as reference) and treat engine-comms as optional — costs engine features (cert store, contact management) but unblocks the critical path.

## G2 — Map renders in a native macOS window (2–3 mo) — *branch point*

> **Status: G2 CLOSED 2026-11-19.** The exit run passes its gate: 21 of 21 runs with no on-screen miss at the display's native resolution, every one of 13,920 frames shown 16.67 ms after the last. Trap #77's dropped frame never reached the screen. A Metal System Trace showed every drawable shown one refresh after the last through the render thread's 25.8 ms present gap, so the gate now times the screen: each drawable's `presentedTime`, through a patch to ANGLE, now built from source at a pinned commit (`make angle-from-source`, #139). Present-to-present gaps are reported as late presents (`../dev/g2/NOTES.md` §The 60 fps gate, trap #77; issue #125). The history follows.
>
> **Status: M1 DONE (2026-11-04) — branch decided: H2.** ANGLE (EGL 1.5 + GL ES 3.0, Metal backend) fills the engine's GLES-stub link slot (`MACTAK_GLES=angle bash dev/g1/build-native.sh`); all 80 GL symbols the engine imports resolve against it (R2 retired). `GLMapView.render()` driven from a Zulu 8 JVM through a new `EglRenderContext` draws into an EGL pbuffer with zero GL errors at ~3–5 ms/frame (512², no layers) — `make test-render`. Three contract defects were ours, now patched: the G0 stub silently no-op'd libxml2; `renderer/GL.h` emitted desktop `#version 330` on macOS; `GLTerrainTile` enabled attribute `-1` on shader variants lacking it. **M2 (2026-11-04): first map content** — a GeoJSON `FeatureLayer3` (polygons, anti-aliased lines, labelled points) renders through the engine's Java-side renderers on ANGLE via a generated `android.opengl.GLES20/30` → ANGLE JNI shim and Java2D-backed `android.graphics`; `make test-render` writes the frame as PNG and CI uploads it. **M2.3 (2026-11-05): offline raster basemap** — a synthetic MBTiles graticule (generated offline by the gdal CLI, zoom 10–14) renders under the vector layer through `PersistentRasterDataStore` → `MobileImageryRasterLayer2` → `GLQuadTileNode4` on ANGLE; the coordinate labels line up with the GeoJSON geometry. Next (M3): window surface — `CAMetalLayer` in an `NSView` → `eglCreateWindowSurface`; host **decided 2026-11-05**: the Swift/AppKit shell launching the JVM in-process via `libjli` (`JNI_CreateJavaVM`) — chosen over the JVM-first window-in-glue variant on the total-effort ledger through G3 (`../dev/g2/NOTES.md`; both variants share the same thread topology, so the R4 experiment is identical); R4 (AppKit vs JVM threading) is decided there. **M3.0 (2026-11-06, #36): window surface proven** — `eglCreateWindowSurface` accepts a live `CAMetalLayer` on the staged Electron ANGLE pair: `make smoke-window` draws, reads back (zero GL errors, gated PPM artifact) and presents a 1024×768 window surface for 3 s (~30 fps), failing on 0 presented frames per the recorded #40 decision — F1's trigger never fired. M3.1–M3.4 (window natives → shell → loop/resize → gestures) remain; R4's verdict lands at M3.4. **G2.4 (real imagery)** follows, pulling two documented engine patches (`GLQuadTileNode4.resolveTexture` compositing with `uColor` on whatever program is current, integer vertex attributes fed through `glVertexAttribPointer`; the third, `GLMegaTexture::shareTile`'s comma-operator bug, is patched — it has no callers at the pin, so it never gated G2.4) and re-opening the `org.gdal` JNI for `GdalTileReader`. See `../dev/g2/NOTES.md`.
**M3.1 (2026-11-06, #49): window natives + dynamic-size context, exercised through a real window surface** — `RenderSmoke --window` renders into a bare off-screen `CAMetalLayer` host (no AppKit) and `--resize` drives a mid-run `drawableSize` change: ANGLE-Metal sizes a window surface once at creation and refuses a second surface on a live layer (`EGL_BAD_ALLOC`), so `adoptSurfaceSize` destroy-then-recreates; the harness shape is itself evidence for the shell model — AppKit needs the main thread and the `java` launcher's main is a spawned `pthread`, which a bare layer dodges, so CI runs the exercise as a gate (`make test-render-window`, presents counted, 0 failed). M3.2–M3.4 (shell → loop/resize → gestures) remain; R4's verdict lands at M3.4. **G2.4 (real imagery)** follows, pulling two documented engine patches (`GLQuadTileNode4.resolveTexture` compositing with `uColor` on whatever program is current — **patched 2026-11-07 (G2.4a)**, shipped as an engine shadow derived from the patch and drift-gated in CI; integer vertex attributes fed through `glVertexAttribPointer`; the third, `GLMegaTexture::shareTile`'s comma-operator bug, is patched — it has no callers at the pin, so it never gated G2.4) and re-opening the `org.gdal` JNI for `GdalTileReader`. See `../dev/g2/NOTES.md`.

**M3.2 (2026-11-07, #61): the shell — the JVM boots in-process, AppKit hosts the window** — `dev/g2/shell` (`jni_boot.c` dlopens `libjli` → `JNI_CreateJavaVM`; `main.swift` opens the `NSWindow` over its own `CAMetalLayer` and upcalls `WindowApp.start`, signatures cross-checked with `javap -s`) renders the M2/M3.1 stack into the shell's layer from the JVM's render thread, publishes frame-done, parks for the shell's `--linger`, tears down on its own thread at `stop()`, and the shell exits with `WindowApp`'s exit code — the shell never calls `DestroyJavaVM`, which would block on non-daemon threads and invert control. Two findings recorded in NOTES §M3.2: AWT must not initialize in a process that owns an `NSApplication` (`writePng` is a hand-rolled AWT-free PNG encoder now), and `.terminateLater` wedges the quit handshake — AppKit runs `-terminate:` in a private nested run-loop mode where the reply timer never fires, so the shell winds the render thread down first (bounded pump), then `.terminateNow`. Gate: `make test-shell` on the dev Mac (window opens, 5 frames, 0 failed presents, readback PNG, linger → stop → EXITED → exit 0); CI compiles the shell (`shell-compile`, macos-26 + Zulu 8 headers) — the run stays a dev-Mac gate, same split as M3.0. M3.3–M3.4 (loop/resize → gestures) remain; R4's verdict lands at M3.4. **G2.4 (real imagery)** follows — **b.0 done (2026-11-08):** the `org.gdal` SWIG bindings the engine's raster path needs (trap 17) now build against Homebrew's libgdal (`make gdal-java`, CI-gated), and the smoke found the GDAL 3 axis-order defect in `GdalLibrary`'s `EPSG_4326` before any render depended on it (trap #48); b.2 done (2026-11-09): the fix is an engine patch + shadows (`GdalLibrary.traditionalGisOrder`), proven on the engine's own `GdalLibrary.init` → `GdalDatasetProjection2` path (`make test-gdal-projection`, CI-gated); b.1 GeoTIFF through `GdalTileReader` remains — its blocker cleared b.1a (2026-11-09): `vsi_jfile.cpp` ported to GDAL 3's VSI interface, `GdalLibrary.init()` returns true and `/vsitakio/` reads a GeoTIFF (trap #50 closed). See `../dev/g2/NOTES.md`.

**Objective:** The engine's map view composites into a native macOS window.

- **Preferred (H2, native):** Swift/AppKit host, engine driven via JNI in-process or C++ API wrapped via Swift/C interop; render surface = **ANGLE on Metal** (ES 3 + EGL 1.5) occupying the engine's existing `GLES-stub` slot (`TE_GLES_VERSION=3` already set in `MacOSSources.cmake`). Evidence (2026-11-02): the shipped WinTAK itself renders through ANGLE/EGL — Pathway A gotcha #1: forcing ANGLE's D3D12 backend kills it while D3D11 works — so ANGLE-on-Metal mirrors the reference client's own desktop architecture, and the engine+ANGLE pairing (R2) is production-proven.
- **Fallback (H1, JVM):** Swing + JOGL host modeled on `engine/src/jre` (`JOGLRenderSurface`) — the TAKX approach on macOS; JOGL on macOS exposes legacy GL 4.1, sufficient for the engine's ES 2/3 feature set via its existing desktop path. Faster to first pixels, but ships a JVM in the product and weakens "native" fidelity.

**G2 exit run (2026-11-12): the full stack runs at 60 fps; G2 stays open.** `make exit-run` puts real NAIP 2024 imagery, the landmarks and real USGS 3DEP terrain in the shell's window under a 10 s gesture tour: 60.1 fps, p95 17.3 ms, GPU time per frame p95 1.15 ms, render CPU p95 1.8 ms, no GL error, longest GC pause 0.009 ms, cold start 2.5 s to imagery and terrain, peak memory 2.0 GB. Three problems were found and fixed: 3DEP's GeoTIFF declares no vertical datum (heights read 32 m high); an engine bug unmapped deleted buffers, hidden because the engine clears GL errors (engine patch 42); and desktop builds picked terrain on the GPU for every gesture's ray cast, a GPU sync per event that Android avoids (now CPU, as on Android). The gate is zero dropped frames, and about one run in 10–20 still drops one: a Metal System Trace places it in the window server, which misses a refresh while starting a composite of its own, with our work in that frame about 1 ms. The owner chose to merge the work with G2 open on that gate (`../dev/g2/NOTES.md` §The exit run, trap #77). **Released as 0.3.2 (2026-11-13)** with G3.0, a patch release because the gate is open; closing it makes 0.4.0.

**G2.6 (2026-11-12): elevation, drawn as terrain.** A GeoTIFF DEM and a DTED cell attach to the engine's elevation manager; the heights read back right (DTED from sea level with the geoid) and the terrain renderer draws them on ANGLE with no GL error. The gate (`render/test/elevation.sh`, CI) uses a tilted-plane fixture of known heights: heights at known points within 0.5 m, ray casts from a tilted camera hitting the terrain mesh at the data's height, and off-frame and misregistered elevation failing. G2 now owes only the exit run.

**G2.4 b.1 (2026-11-12): GeoTIFF imagery draws through GDAL.** A GeoTIFF renders through the engine's GDAL path (`GdalLayerInfo` → `GdalTileReader` → `DatasetRasterLayer2`) in the render smoke and the live window (60.4 fps, 0 dropped frames). It took four fixes, each a silent break: the basemap layer dropped non-tileset types; the engine cannot read the `file://` URIs it writes for GDAL datasets without ATAK's app-layer `GLGdalMapLayer2` (our host now registers the reader); `GdalTileReader` called TAK-GDAL-fork-only APIs that the stock bindings lack (new engine patch, 41 in the series); and the render build's staleness check missed deleted patches. The new gate (`render/test/geotiff.sh`, CI) requires the right colour over known ground points and fails off-frame and misregistered imagery. G2 now owes G2.6 (elevation) and the exit run.

**M3.4 (2026-11-12): gestures drive the map; R4 retired.** Apple Maps–style input (drag and trackpad scroll pan; wheel, pinch and double-click zoom about the pointer; rotate gesture and ⌥-drag turn; ⌥-drag up tilts) goes from the shell's AppKit handlers across JNI to `InputBridge` on the render thread, onto the engine's `CameraController`. CI checks where every gesture lands on screen (`render/test/input-bridge.sh`); `make test-shell` posts real input events through AppKit and checks each moved the camera by the exact amount, at 60.2 fps. The R4 verdict: AppKit and the JVM share the process without conflict, so the split-process fallback stays shelved. G2 now owes G2.4 b.1 (imagery), G2.6 (elevation) and the exit run.

**M3.3 (2026-11-12): the window is live.** After the first frame the render thread keeps presenting: the window resizes (the shell sets the layer's drawableSize, the render thread recreates the surface), renders at the display's backing scale and pauses while occluded; the JVM runs generational ZGC. `make test-shell`'s new live leg pans the camera for 6 s with a resize halfway and gates on every present, no GL error, the resize reaching the surface and the content at the new size. Dev Mac: 60.2 fps, 0 dropped frames, render CPU p95 2.5 ms. Found on the way: the shell's PNGs never decoded since M3.2 (fixed, now checked), and present intervals are quantized to the display, so the exit gate is restated as zero dropped frames (`../dev/g2/NOTES.md` §M3.3, trap #61). M3.4 (gestures, the R4 verdict) is next.

**The rest of G2 — decided 2026-11-12:** M3.3 (loop, resize, Retina) → M3.4 (Apple Maps–style gestures through `InputBridge`; the R4 verdict) → G2.4 b.1 (GeoTIFF imagery) → G2.6 (elevation: a GeoTIFF DEM and DTED; elevation stays in G2) → the exit run. CI gates use synthetic gdal-generated fixtures; the exit run adds a hash-pinned clip of public-domain USGS data. "60 fps" means zero dropped frames (a present interval over 25 ms, 1.5 × the 60 Hz refresh) and no failed presents over a scripted 10 s pan/zoom/rotate on the dev Mac, full stack; p95 is reported, not gated (restated 2026-11-12: presents are quantized to the display, so a perfect run reads p95 ≈ 17–17.8 ms). The same run reports the longest GC pause, peak memory and cold-start time; M3.3 moves the JVM to generational ZGC. Gestures are tested in CI (`InputBridge` on the pbuffer path) and on the dev Mac (in-process `NSEvent` injection). See `../dev/g2/NOTES.md` "The rest of G2 — decided 2026-11-12".

**Exit:** Layered map (imagery + vector + elevation) pans/zooms at 60 fps in a window. Decision recorded: H1 vs H2 (or hybrid: native shell + headless engine process with shared-memory texture transport — evaluate if in-process JNI/ANGLE fights AppKit threading).

## G3 — Core client skeleton (2–3 mo)

> **Status: G3 CLOSED 2026-11-26.** The exit run passes: Two copies of the app on one Mac each enroll with OpenTAKServer for a client certificate in the login Keychain, connect over TLS with the mesh off, and see each other's contact, point on screen and chats, with both chat receipts (`make g3-exit`). The owner watched it pass. FreeTAKServer was dropped from the exit because it has no certificate enrollment; OpenTAKServer, the stricter of the two, runs in VMPal's container engine (`../dev/g3/NOTES.md` §The G3 exit).

Tracks/contacts list, map overlays (CoT markers, routes), chat (GeoChat), layer manager, coordinate tools; certificate/trust store UI (port `AtakCertificateDatabase` concept to Keychain). **Exit:** two Mac clients on one FTS server see each other's markers and chat live.

**Plan revision (2026-11-13): checked against ATAK 5.5.** A read of the 5.5 app at the pin found eight things G3 left out. The owner adopted all eight, to be built in this order:

1. certificate enrollment, through commo's enrollment API and the server's device profile;
2. QUIC streaming;
3. mesh networking: multicast SA and chat, and direct TCP, with no server;
4. ATAK's SA reporting rates;
5. the self details: a persistent uid, extended roles, `precisionlocation`, the location source;
6. GeoChat's team, role and group rooms, with receipts;
7. coordinates: MGRS, DD, DM, DMS and UTM, with altitude in MSL;
8. markers drawn with the kernel's MIL-STD-2525 symbols.

The milestones are now:

- G3.2 servers and identity;
- G3.3 mesh;
- G3.4 SA and contacts;
- G3.5 GeoChat;
- G3.6 coordinates;
- G3.7 markers;
- G3.8 range and bearing;
- G3.9 points (dropped, edited, shared, and kept across launches);
- G3.10 routes (made, edited, shared, and kept across launches);
- G3.11 the Overlay Manager (a sidebar tree of the map's items by kind: shown or hidden, gone to, sent, deleted and searched);
- the exit run (`make g3-exit`), against OpenTAKServer.

The rendering approach already matches 5.5: map items as engine features, on by default upstream. 5.5 moved some app code into takkernel's `shared` module (CoT detail handlers, import resolvers, symbology, widgets, contacts). **Decided 2026-11-13: it is ported to Swift**, and the kernel's CoT serializer becomes a test oracle: golden tests diff the Swift port's XML against it. Most detail handlers never moved out of the app anyway, and the app doesn't ship `shared`. The kernel's 2525 symbology doesn't build from public sources, so G3.7's renderer comes from a spike (#171); the spike found 5.5's own renderers public on Maven Central, and the app runs them. Widgets are replaced by SwiftUI. Details: `../dev/g3/NOTES.md` §Plan revision.

**G3.0 (2026-11-13): the app skeleton.** The plan was approved on 2026-11-13: seven milestones (G3.0–G3.6) and an exit run against FreeTAKServer and OpenTAKServer, over TLS with client certificates from the Keychain (`../dev/g3/NOTES.md`). G3.0 is done: `app/` is a Swift package whose SwiftUI app opens the engine's live map beside a sidebar (`make app`); the G2 harness is a product of the same package, and Swift reaches the engine only through `mactak.engine.EngineBridge`. **G3.1 (2026-11-13): commo from Swift.** `CommoClient`, a Swift actor, drives commo's C++ API through `CCommoShim` (commo's listeners forwarded to C callbacks behind a plain C API, so no Swift C++ interop), and two clients through the fake server see each other's contact, marker and presence (`make test-app-comms`, CI). **G3.2 (from 2026-11-16): servers and identity**, in four PRs: commo in every build with mutual-TLS and QUIC legs (G3.2a, #184), identities in the Keychain and ATAK data-package import (G3.2b, #186), certificate enrollment with the device profile (G3.2c, #187), and the app's servers pane (G3.2d): done 2026-11-17. Decided with it: one TLS stack, OpenSSL 3; nothing that talks to a TAK server uses Apple's TLS (`../dev/g3/NOTES.md` §G3.2). **G3.3 (2026-11-17): mesh networking**, in two PRs: the mesh transport, with two clients on one Mac seeing each other with no server (G3.3a, #191), and the app's Mesh section (G3.3b, #192): done 2026-11-17. Mesh is on by default, as in ATAK. **G3.4 (2026-11-17): SA**, in three PRs: the CoT model ported to Swift, with the kernel's serializer as its golden-test oracle in CI (G3.4a, #196); the self-SA sent at ATAK's `ReportingRate` pace, reliable to servers and unreliable to the mesh, with 5.5's self details and custom roles, a device uid from the Mac's hardware UUID, and a position from CoreLocation or placed by hand (G3.4b, #197); and the app's contacts list and My Details sheet (G3.4c, #198): done 2026-11-17. **G3.5 (2026-11-17): GeoChat**, in three PRs: the chat and receipt events in Swift, joined to the kernel golden test (G3.5a, #200); rooms from the contacts (All Chat Rooms, teams, roles, user groups, one-to-one), receipts as in 5.5, and the history in SQLite, with a chat leg per room kind in CI (G3.5b, #201); and the Chat window (G3.5c, #202): done 2026-11-17. **G3.6 (2026-11-17): coordinates**, in two PRs: MGRS, UTM, DD, DM and DMS and MSL/HAE altitude in Swift, golden-tested against 5.5's own formatter and the engine's geoid code (G3.6a, #206); and the app's Units settings, positions in the chosen format, typed entry in any format, and the self readout over the map (G3.6b, #207): done 2026-11-17. **G3.7 (2026-11-18): markers with 2525 symbols**, in three PRs: 5.5's own MIL-STD-2525 renderers in the app's JVM, with the CoT type → 2525C mapping in Swift golden-tested against the kernel (G3.7a, #209); the map's marker layer, with contacts and the self marker drawn as 5.5 draws them and a CI pixel gate (G3.7b, #210); and received CoT markers with 5.5's icon rules, stale timing and delete tasks (G3.7c, #214): done 2026-11-18. **G3.8 (2026-11-20): range and bearing**, added to the plan on 2026-11-20 ahead of routes and points (now G3.9), in four PRs: the numbers, magnetic north on 5.5's own WMMHR-2025 model, the text and the Units preferences, golden-tested against the kernel, and range and bearing in a contact's details (G3.8a, #233); lines on the map and clicks as places or markers, with a CI pixel gate (G3.8b, #234); 5.5's R&B tool, checked by hand (G3.8c, #235); and lines shared as 5.5's `u-rb-a` CoT, with a two-client leg in CI (G3.8d, #236): done 2026-11-20. **G3.9 (2026-11-23): points**, in four PRs: map items kept across launches as 5.5's StateSaver keeps them, R&B lines included (G3.9a, #242); the Point Dropper, with 2525C's four affiliations and Spot Map's colours named as 5.5 names them, checked by hand (G3.9b, #246); editing points, with a right-click menu for 5.5's radial, an inspector for its details, and drag to move, checked by hand (G3.9c, #247); and points sent as 5.5's marker CoT field by field, with their address, golden-tested against the kernel, and others' points updated as `MarkerImporter` updates them, with a two-client leg in CI (G3.9d, #248): done 2026-11-23. **G3.10 (2026-11-25): routes**, in three PRs: routes as 5.5's `b-m-r` CoT field by field, read as `RouteImporter` reads them and named as 5.5 names them, golden-tested against the kernel, kept across launches, with a two-client leg in CI (G3.10a, #257); routes drawn as 5.5 draws them, in its four basic line styles with waypoints in the route's colour, with a CI pixel gate (G3.10b, #258); and the route tool, right-click menus for waypoints, control points and the line, drag to move with undo, and an inspector for 5.5's route details with each leg's distance, checked by hand (G3.10c, #259): done 2026-11-25. **G3.11 (2026-11-26): the Overlay Manager**, in two PRs: 5.5's overlay tree as a model, from `overlays_hier.xml`'s own rules with Range & Bearing and Routes, with search, its two sorts and its filters, held to 5.5's rules in tests (G3.11a, #262); and the sidebar section, with 5.5's three-state visibility, go to by its ported `scaleToFit`, right-click actions and multi-select Delete, hidden items off the map and kept hidden across launches, with a CI pixel gate (G3.11b, #264): done 2026-11-26. **The exit run (2026-11-26)**, planned in #267 and narrowed to OpenTAKServer, in three PRs: OpenTAKServer as a pinned compose project in VMPal's container engine with a preflight that enrolls and connects (#268); the app's test-only `--exit-script`, with a CI leg that runs two instances against the fake servers (#269); and `make g3-exit`, two copies from a clean start, their reports and the other's dot in each window checked, and the Keychain tidied (#271): passed, watched by the owner, and G3 closed. **Released as 0.4.0 (2026-11-26)** with G3.4–G3.11, the exit run and G2's closure. **Released as 0.3.3 (2026-11-17)** with G3.1–G3.3, a patch release because G2's gate and G3 are still open.

**Open before G3 (2026-11-11):** ~~which upstream version the app layer targets~~ settled: 5.5.1.10, the baseline since the re-pin below ([rebase-study-5.5.md](rebase-study-5.5.md)); ~~and whether ATAK's app code is reused on the JVM behind more Android stand-ins or rewritten in Swift~~ **decided 2026-11-12: rewritten in Swift**, package by package with the Java as the specification; the engine and commo stay as ported; Swift calls commo's C++ API directly, falling back to the existing JNI boundary if that proves challenging; Swift reaches the engine through a narrow JVM facade, with direct C++ calls only where C++ owns the data, and measured renderer ports to C++ where the exit run shows JVM overhead ([atak-feature-coverage.md](atak-feature-coverage.md) §The app-layer decision).

**2026-11-11 (#98): spike 1 of the rebase — the 5.5 engine builds.**
takkernel 8.30.5 with macTAK's patch series ported to 5.5 (34 patches at
`--fuzz=0`; three dropped as fixed upstream) compiles and links on
`macos-26` without 3D Tiles, 471 of 471 build steps
(`../dev/spike/g55/NOTES.md`). Remaining before the re-pin: JNI glue on
5.5, the render gates on 5.5, spike 2 (commo and its QUIC backend), then
the re-pin itself, roughly two to three weeks with 3D Tiles still out.

**2026-11-11: the re-pin — 5.5.1.10 is the baseline.** After the JNI,
render and commo steps (#106–#108) and the JDK 21 move (#109), every
`make` target and `ci.yml` check builds and tests
`TAK-Product-Center/atak-civ` @ `9f6893d` through `dev/g1` and `dev/g2`,
3D Tiles still out. The whole 5.5 stack runs in one `atak-headless` JVM
for the first time (offline layers, the CoT round-trip, TLS), commo's QUIC
is a required check (`make test-quic`), the kernel jars build from
source, macTAK's Java is off the APIs 5.5 deprecates, and JDK 8 is gone.
Remains: `:shared`'s unit tests (g55 trap 11), commo's QUIC failure cause
(trap 8), and 3D Tiles when it is needed.

## G4 — Data & import parity rung 1 (2–4 mo)

KML/KMZ, GPX, shapefile, GeoJSON import/export (GDAL-backed via the engine's `formats`/`db` layers); offline elevation (DTED/DEM via gdal/las stack); MRU/route tools. ATAK 5.5 also imports these, and parity means covering them:

- GML ([#168](https://github.com/matteskes/macTAK/issues/168));
- GeoPackage;
- MVT tiles;
- ATAK's DRW and LPT files;
- user icon sets;
- zipped DTED;
- mission packages;
- CoT files.

**How G4 fits macTAK (revised 2026-11-29).** The first G4 plan (#284, #285) assumed a new Swift↔C++ JNI bridge, a Swift copy of the engine's feature model, and SpatiaLite driven from Swift. None of that matches how macTAK is built, so G4 follows the G3 split instead ([atak-feature-coverage.md](atak-feature-coverage.md) §The app-layer decision):

- **Swift reaches the engine only through `mactak.engine.EngineBridge`**, the narrow JVM facade, over the JNI that G2 and G3 already use (`CJavaBoot`, `MacTAKCore/JNI.swift`). The engine's natives bring their own `JNI_OnLoad`. G4 adds calls to the facade; it adds no new bridge.
- **The engine parses and stores the files, as on Android.** OGR (`OgrFeatureDataSource`), FalconView (`FalconViewFeatureDataSource`, over mdbtools), MVT, DTED (`DtedElevationSource`) and MBTiles are takkernel's, already in macTAK's build. G4.2a brought the bundled GDAL's GML driver back and dropped FlatGeobuf. It has no MVT driver, and 5.5's set doesn't need one: 5.5 reads vector MBTiles as imagery through `GLVectorTiles` (G4.4b). Overlays are kept in the engine's `PersistentDataSourceFeatureDataStore3`, which G1's `LayerStore` and the map's startup `MapConfig.layers` path already use. Swift gets no copy of features, attributes or geometry.
- **The app layer is ported to Swift from 5.5's Java.** The import logic is 5.5's `gov.tak.api.importfiles.ImportResolver` family, which 5.5 moved into takkernel's `shared` module and which replaces the app's deprecated `importfiles/sort/Import*Sort` classes (removal at 5.8). A resolver matches a file, moves it into place and hands it to the right content handler. The app adds the Import Manager (`importfiles/ui`). Since 5.5 wins over any plan, the import pipeline is a port of those classes, not a new `MacTAKImporter` design.
- **CoT stays in Swift.** CoT files go through the Swift CoT model (`MacTAKCot`, G3.4a) and the marker and route importers (G3.9d, G3.10a). They are kept across launches by the StateSaver port (G3.9a). The kernel's `gov.tak.api.cot` remains a test oracle, not a runtime path.
- **Dropped from the first plan:** the Swift↔C++ bridge, the `ImportedContent` model, `SpatiaLiteDB` and a `PersistenceCoordinator` in Swift (the engine's store persists overlays, and StateSaver persists map items), and PKCS#12 data-package signing (5.5 doesn't sign data packages; the certificates a package carries are already imported by G3.2b).

**Milestones (G4.0–G4.8).** Each one ports the named 5.5 classes and is planned in `../dev/g4/NOTES.md` before its code lands, in lettered PRs as in G3:

- **G4.0 — the plan:** `../dev/g4/NOTES.md`, which covers 5.5's import flow read at the pin, the facade calls, the fixtures (one file per format plus a mission package, under `dev/g2/fixtures`), and the gates.
- **G4.1 — the import pipeline:**
  - Runtime import on the facade: `EngineBridge` adds and removes a file in the live map's feature store on the GL thread, persisted across launches. Today, files are only attached at startup through `MapConfig.layers`.
  - The Swift port of `ImportResolver`, `ImportResolverCallbackRegistry`, the resolver list in `ImportFilesTask.GetKernelSorters`' order, and 5.5's overlays directory layout.
  - The Import Manager with 5.5's four sources (Local SD, Gallery, KML Network Link, HTTP URL), its strategy prompt, and its progress and result notices. Gallery lands with G4.7's JPEG resolver.
  - Imported files under the Overlay Manager's File Overlays (G3.11).
  - Gates: a CI leg that imports a fixture into the running map, and `make test-gdal-network` over the import path.
- **G4.2 — OGR overlays:**
  - Ports of `ImportKMLResolver` (with KMZ), `ImportGPXResolver`/`ImportGPXRouteResolver`, `ImportSHPResolver`/`ImportSHPZResolver`, `ImportGeoJsonResolver`/`ImportGeoJsonZResolver` and `ImportGMLResolver`/`ImportGMLZResolver` (#168).
  - GeoPackage through `GeoPackageImportResolver` and 5.5's `GeoPackageImporter`, which keeps its own store.
  - 5.5's `*SpatialDb` content types for each format.
  - 5.5's feature details and editing for imported overlays.
  - Gate: a CI pixel gate per format family (`make test-render`).
- **G4.3 — FalconView DRW and LPT:** ports of `ImportDRWResolver` and `ImportLPTResolver`, with `FalconViewFeatureDataSource` registered behind the facade. Gate: a CI pixel gate.
- **G4.4 — elevation and tiles:**
  - DTED cells and zipped DTED through `ImportDTEDResolver` and `ImportDTEDZResolver` (v1 `.zip`, v2 `.dpk`), unpacked into 5.5's DTED directory and served by `DtedElevationSource`, as G2's `ElevationSources` serves DTED today.
  - `ImportMVTResolver` (`.mvt`, `.mbtiles`) as 5.5 has it. 5.5 registers no "MVT" feature provider, so neither resolver matches, and a vector `.mbtiles` goes to `ImportLayersResolver` (G4.7) instead (owner, 2026-12-05; `../dev/g4/NOTES.md` §G4.4b as built).
  - DTED streaming, as 5.5's `ElevationDownloader` does it (added 2026-12-07, G4.4c): on a map move, the DTED level 0 cells missing under the view (100 at most) that the bundled coverage file (`remote_elevation_cov`) lists are downloaded from `https://<server>/elevation/DTED/<cell>.zip` and unzipped into `DTED/`, where the file watcher picks them up. Also 5.5's two settings ("Stream Elevation Data", on by default; "Elevation Server", `tak.gov` by default) and its "Elevation Downloader" for whole hemispheres.
  - Tiled terrain, as 5.5's `TiledElevationSources` and `TiledElevationImporter` do it (added 2026-12-07, G4.4d): a streaming-tiles config (`application/vnd.tak-streaming-tiles+terrain`, JSON with `"content": "terrain"`) or a local terrain tile container, imported through the Import Manager, kept in 5.5's `Databases/streamingterrain.db` catalog and served as a `TileMatrixElevationSource`, streamed tiles cached under `terraincache/`. Also 5.5's Elevation Manager (Overlay Manager › Elevation Data): the sources listed with visibility, their order (which 5.5's `ElevationSourcesHandler` reads) and the download of an area for offline use.
  - DTED coverage outlines, as 5.5's `GLDt2OutlineOverlay` draws them in the Elevation Data overlay (added 2026-12-07, with G4.4d's Elevation Manager).
  - Elevation use (added 2026-12-07, G4.4e): 5.5's "Force DTED Elevation" (`force_dted_elevation_only`, off by default), which limits `ATAKUtilities.getElevation` to DTED; and its "Pull Elevation Mode" (`pull_elevation_mode`: `dted`, `best` by default, or `prompt` with the elevation chooser dialog), which needs 5.5's coordinate entry dialog, so that dialog is built first.
  - Elevation overlays (added 2026-12-07, G4.4f): 5.5's terrain slope overlay and elevation heat map over the engine's `TerrainSlopeLayer` and `ElevationHeatmapLayer`, with their legend and key, their Overlay Manager entries and settings; then the nadir toggle (`elevationRenderOnNadir`) in a Map Controls group; then viewshed (5.5's `GLViewShed2` and `ViewShedReceiver` in the engine host, and its three-tab tool, Heatmap, Viewshed and Contour Lines, as SwiftUI); then contour lines (5.5's `ContourLinesOverlay`, GDAL's contour generator). The tool's link from the route elevation profile comes with G4.4g.
  - Route elevation profile (added 2026-12-07, G4.4g): 5.5's `routes/elevation`, opened by "Elevation Profile" in Route Details: the route sampled every 30 ft (at most 1,000 points) with one bulk elevation query through a new bridge call, the chart (Swift Charts) with checkpoint marks, the seeker bar and its marker on the map, the totals (distance, max and min altitude, gain, loss, max slope), self on the route (2 s or 10 m), and the analysis panel's viewshed and line of sight over G4.4f's renderer.
  - Gates: an elevation-at-point check, the MVT resolvers' parse answering as in 5.5, a streamed cell's height at a point, and a tiled terrain source's height at a point, both served by a local test server; a forced-DTED point's height and source; pixel gates for each overlay, a viewshed's seen and unseen points behind a known ridge, and each overlay held to the 16.7 ms p95 frame gate; a route profile's sampled heights equal the elevation at each point and its totals match the same samples, the seeker marker lands on the matching route point, and a viewshed from the seeker matches one placed there directly.
- **G4.5 — CoT files and mission packages:**
  - `ImportCotResolver` into the Swift CoT model.
  - Mission packages through `ImportMissionPackageResolver` and 5.5's extractor and manifest, each entry sent through the resolvers. The prefs and certificates inside a package come with 5.5's pref and certificate resolvers in G4.7, where G3.2b's `DataPackage.swift` becomes their handler (owner, 2026-12-05).
  - Mission-package export, as 5.5's data-package tool builds it, with its Data Packages list.
  - Gate: a CI round-trip that exports a package, imports it, and checks the items match.
- **G4.6 — user icon sets:** `ImportUserIconSetResolver` and a Swift port of `UserIconDatabase`, with 5.5's five default sets bundled and offered in the Point Dropper (G3.9b). Gate: a CI pixel gate.
- **G4.7 — the rest of 5.5's resolvers:** imagery (layers, with vector MBTiles drawn by takkernel's `GLVectorTiles`, GRG, tilesets, KMZ packages), JPEG with the Gallery source, video files, TXT/XML, contact CSV, SQLite, prefs, certificates and support info. APK and INFZ files are matched and refused with a reason, since macOS can't install Android plugins (G6, item 6).
- **G4.8 — export:** 5.5's `ExporterManager` from the Overlay Manager's multi-select Export: KML, KMZ, SHP, GPX and mission packages. Gate: a CI round trip per format.
- **The exit run (`make g4-exit`):** scripted with the app's `--exit-script` as G3's was. The app imports the fixture set from a clean start, including one mission package with every format, and must show the same overlays, items and elevation that ATAK 5.5 shows for the same files. The reference comes from ATAK-CIV 5.5.1.10, built from the pin and run in an Android emulator under VMPal. The owner watches it pass.

G4 follows ATAK (owner, 2026-11-29): where 5.5 has a behaviour, G4 ports it rather than a subset, and departs only where macOS can't do what Android does.

## G5 — First deployable core client (2–4 mo)

Code-signing/notarization, Keychain-based cert provisioning (enrollment itself moved to G3.2 on 2026-11-13), auto-update, crash reporting (replace `libunwindstack-ndk`/`jnicrash` with macOS equivalent), GPL-3.0 source publication pipeline, 5.5's mesh encryption key (`networkMeshKey` → commo's `setCryptoKeys`; it has to be in place before the product ships, as the owner decided on 2026-12-03, #310). 5.5's data package transfers: a package's Send, the download from a server, the transfer log, and the lasso that picks or removes a package's items (owner, 2026-12-06). **Exit:** notarized .app given to 5 external testers; 2-week field trial against FTS + TAK Server.

**G0–G5 total: ~12–18 months.**

## G6 — Parity ladder (ongoing, 3–5 yr to full ATAK-CIV parity)

Rungs, each independently demoable (highest-value first):

1. Map + tracks + chat + file import (G3–G5 scope)
2. Video (UAS): Android's `media3`/EXOPlayer surface → AVFoundation + engine video layer
3. Callsign-aware tooling: range/bearing, measure, geofences
4. External GPS / Bluetooth (CoreBluetooth replacing Android BT stack)
5. TAK Server-specific features (missions, data packages, subscriptions)
6. Plugin story — **explicitly out of scope**: ATAK's Android plugin SDK (`pluginsdk.zip`) produces APK-bound artifacts that cannot run natively; provide a macOS-native extension API instead (documented divergence). Database encryption comes as such a plugin, as 5.5 loads its encryption system component (`com.atakmap.app.flavor.encryption.*`, which replaces the file IO provider): SQLCipher keys on 5.5's encrypted app databases (chat, saved map items, the contacts filter, breadcrumbs) and, with it, 5.5's stock `ATAKFileIOProvider` check that closes a corrupt one. macTAK has neither before then (owner, 2026-12-02)
7. Full tool-by-tool port of the long tail (`maps`, `widgets`, `importfiles/sort`, `routes`, `layers` packages — the 492K-LOC app tax)

Each rung re-estimates against upstream. The baseline is `TAK-Product-Center/atak-civ` 5.5.1.10 @ `9f6893d` since the 2026-11-11 re-pin (4.6.0.5 @ `889eee2` before it). Upstream has resumed: the public source now lives at `TAK-Product-Center/atak-civ` (5.5.1.10, December 2025), and store builds are 5.6 or later. **2026-11-11:** [rebase-study-5.5.md](rebase-study-5.5.md) measures the move to 5.5 and recommends rebasing in stages before G3.

Reference evidence exists (2026-11-02): a full-display capture of the WinTAK golden session plus a repeatable in-guest capture harness (`pathway-a.md` §FTS round-trip; harness in `../dev/reference/tools/`) — G6 parity checklists compare against it. Captures stay local per `ci-qa.md` §3: GOTS-derived artifacts never enter the public repo.

## Risk → gate mapping

| Risk | First stressed at | Mitigation if red |
|---|---|---|
| R1 engine won't compile arm64 | G0 | Rosetta x86_64 interim; re-score program |
| R2 ANGLE≠GLES-stub contract mismatch | G2 | **Retired 2026-11-04** (G2 M1): engine links + renders on ANGLE/Metal; the mismatches found were engine-side (GLSL version string, attribute `-1`) and are patched |
| R3 gdal-2.4.4-mod won't build arm64 | G0 | Modern GDAL via Homebrew behind engine's `db`/`raster` SPIs |
| R5 takRepo artifact credentials required | G0/G1 | Substitute from source builds (as CI does) |
| R4 AppKit/JVM threading conflicts | G2 | **Retired 2026-11-12** (G2 M3.4): the in-process host holds. AppKit's main thread owns the window and input and never waits on the render thread, which owns EGL; resize, occlusion, Retina and every gesture kind work at 60 fps through that split. The split-process design stays shelved (`../dev/g2/NOTES.md` §M3.4, R4 verdict) |
| R6 GPL obligations | G5 | Publish at first external release; legal review at G0 kickoff |
| R7 scripted UX-parity capture is fragile (WinTAK UI wedge; ~4 px text at guest scale 5120×2600→1280×650) | G6 | Protocol-level CoT witnesses + config-driven setup (`Config.xml`); capture from clones, restart between scripted passes (`pathway-a.md` gotchas #4–5) |
| R8 upstream moved on: public 5.5 source with new native dependencies (cesium-native, ngtcp2/quictls) | before G3 | **Retired 2026-11-11**: rebased in stages and re-pinned to 5.5.1.10 (engine, commo with QUIC on ngtcp2/`openssl@3`, JDK 21); cesium-native waits until 3D Tiles is needed ([rebase-study-5.5.md](rebase-study-5.5.md), `../dev/spike/g55/NOTES.md`) |

## Where the work lives now

The G0 recipe below is the historical record (see also `dev/spike/g0/NOTES.md`, which documents the wrapper it was consolidated into). G0–G2 work is driven by the Makefile against the dev harnesses:

```sh
git submodule update --init --recursive     # stl-soft + khronos registries (all public)
make hooks                                  # install the pre-commit gate chain
make build                                  # engine + JNI glue + commo, stub GLES (CI's mode)
make build-angle                            # stage ANGLE, rebuild with it in the GLES slot
make test                                   # load smoke: engine + JNI in one JVM
make test-roundtrip                         # CoT round-trip (FTS / OpenTAKServer / fake-cot-server)
make test-render                            # G2 render smoke: bare + GeoJSON layer + MBTiles basemap
make smoke-window                           # G2 M3.0 window-surface smoke (manual: opens a window ~3 s)
make test-render-window                     # G2 M3.1 window-surface exercise (off-screen; CI runs it too)
make test-shell                             # G2 M3.2 shell gate (manual: opens a window, ~5 s)
make exit-run                               # G2 exit run (manual: real data, ~1 min, opens windows)
```

G0 spike recipe (historical — the current build path is `make build`):

```sh
cd macTAK/src
git submodule update --init --recursive        # stl-soft + khronos registries (all public)
# deps via Homebrew for spike: proj geos gdal libspatialite laszip
export CMAKE_OSX_ARCHITECTURES=arm64
cmake -S takkernel/engine/src/main/cpp -B /tmp/takeng -DCMAKE_BUILD_TYPE=RelWithDebInfo
# expect: configures via MacOSSources.cmake; iterate on missing distfiles (MrSID etc.)
cd takkernel && ../../gradlew publishToMavenLocal -PkernelBuildTarget=java
```

CI & QA infrastructure (what runs, where, and why): see `ci-qa.md`. Tier 0/1 (`lint`, `native-engine`, `jvm-tests`) landed 2026-11-02 and gate every PR; `native-engine` is R1's scored signal. The 2026-11-05 ops traps (ANGLE release-CDN 504 retry, hosted-runner pool contention) are recorded in `dev/g2/NOTES.md`. Tier 2's `engine-integration` wiring is pre-validated on the dev Mac (FreeTAKServer container + CoT proxy bridge, `pathway-a.md` §FTS round-trip).
