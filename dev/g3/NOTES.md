# G3 — the core client skeleton

G3 turns G2's map window into a TAK client: a contacts list, CoT markers
and routes on the map, GeoChat, server connections with certificates in
the macOS Keychain, a layer manager and coordinate tools. **Exit:** two
Mac clients on one TAK server see each other's markers and chat live
(`docs/roadmap.md` G3).

## State (G3 closed — 2026-11-26): servers, identity, mesh, SA, GeoChat, coordinates, markers, range and bearing, points, routes, the Overlay Manager, and the exit run

`app/` is a Swift package. Its SwiftUI app, `MacTAK`, opens the engine's
live map beside a sidebar (G3.0), and talks to TAK servers through
`CommoClient` over `CCommoShim` (G3.1). G3.2 made it a client of real
servers:

- over TCP, TLS with client certificates, or QUIC (G3.2a)
- with certificates kept in the Keychain and ATAK data packages imported
  (G3.2b)
- with client certificates enrolled for by username and password, and
  the device profile fetched (G3.2c)
- with a Servers section in the sidebar to add, import, enroll and
  connect, and its status shown per server (G3.2d)
- with a TAK Portal's `tak://` enroll and preference links opened, asked
  about as 5.5 asks (G3.2f).

Every TAK connection uses commo's OpenSSL 3, and the bundle carries
OpenSSL's legacy provider.

G3.3 made it a client with no server too. It joins the local network's
TAK mesh (SA, chat and direct TCP, on ATAK's ports) on every interface,
on by default as in ATAK (G3.3a, #191). The sidebar's Mesh section
switches it and shows its status (G3.3b, #192). Two copies of the app
on `en0` saw each other with no server.

G3.4 made it a TAK client that reports itself and lists its team:

- **The CoT model is Swift** (`MacTAKCot`). The kernel's own `CotEvent`
  is its test oracle: both are held to the same golden events
  (`make test-cot-golden` in CI's JVM job) (G3.4a, #196).
- **The self-SA goes out as ATAK 5.5 sends it.**
  - At `ReportingRate`'s pace: reliable to servers, unreliable to the
    mesh, and at once on a change.
  - With the self details under ATAK's preference keys, including 5.5's
    custom roles.
  - With a device uid made from the Mac's hardware UUID.
  - With a position from CoreLocation, from one placed by hand, or both
    (G3.4b, #197).
- **The sidebar's Contacts section** lists who is heard on a server or
  the mesh, greyed and removed on ATAK's timing. A My Details sheet edits
  this client's own details. Two copies on `en0` checked it all by hand
  (G3.4c, #198).

G3.5 made it a GeoChat client, as ATAK 5.5 chats:

- **The chat events are Swift** (`MacTAKCot`): messages and receipts
  are built and read as 5.5 does. Eleven ATAK-shaped chat events joined
  the kernel's golden test (G3.5a, #200).
- **The rooms come from the contacts:** All Chat Rooms, a room for each
  team and role, user-made groups, and one-to-one. Only your own team's
  and role's rooms take messages. Delivered and read receipts come back
  in a one-to-one only; pending is read, never sent. The history and
  user groups persist in SQLite. A chat leg for each room kind runs in
  CI, through the fake server and on the mesh (G3.5b, #201).
- **A Chat window** laid out like Messages, with unread counts in the
  sidebar. Two copies checked every room kind, the receipts, user groups
  and the history by hand (G3.5c, #202).

G3.6 gave it ATAK's coordinates:

- **The coordinate math is Swift** (`MacTAKCot`): MGRS (the default),
  UTM, DD, DM and DMS, written and read as 5.5 does, and altitude in
  MSL or HAE from the engine's EGM96 grid. 5.5's own formatter and the
  engine's geoid code are the golden test's oracles (G3.6a, #206).
- **The app shows them as set:** a Units pane in Settings under ATAK's
  preference keys; contacts and My Details in the chosen format and
  altitude; positions typed in any format, read exactly as 5.5 reads
  them; and a self readout over the map that pans to you or cycles the
  format. Two copies checked it all by hand (G3.6b, #207).

G3.7 put markers on the map, drawn as ATAK 5.5 draws them:

- **The 2525 renderers run in the app's JVM.** Spike #171 found that
  5.5's own renderers are public, under Apache-2.0: missioncommand's
  2525C set for markers, and 2525D/E for later. The CoT type → 2525C
  mapping is Swift. The kernel is the golden test's oracle: 1,200
  symbols drew pixel-identical to it (G3.7a, #209).
- **The map draws contacts and the self marker:**
  - Contacts get 5.5's role icons in their team colour, or their 2525
    symbol.
  - Stale contacts turn grey.
  - The self marker is 5.5's blue arrow, turned by the course.

  A CI render gate checks the markers' pixels (G3.7b, #210).
- **CoT markers that aren't contacts draw too**, with 5.5's icon for
  each:
  - its `icon_filters.xml` icon, its 2525C symbol, or else the
    unknown-type icon
  - the damaged icon when not ready, the marker's colour as a tint,
    and Spot Map dots

  They go stale and are removed on 5.5's timing, and a delete task
  greys or removes one. A hand check ran a marker for each rule
  (G3.7c, #214).

G3.8 added range and bearing as ATAK 5.5 has it:

- **The numbers are the engine's and the kernel's.** Range, bearing,
  slant range and grid convergence are Swift ports of the engine's C++.
  Magnetic north runs the engine's NOAA library on 5.5's own WMMHR-2025
  model, built into the app. The text is a port of `AngleUtilities` and
  `SpanUtilities`. A golden test holds all of it to the kernel's
  answers (`make test-rab-golden`). Settings › Units has 5.5's R&B
  preferences, and a contact's details show range and bearing from you
  (G3.8a, #233).
- **The map draws lines, and a click is a place or a marker.** Lines
  have an arrow and a label along them, and a CI render gate checks
  their pixels and the click round trip (G3.8b, #234). Routes and
  dropped points will build on this.
- **The R&B tool**: click a start and an end, a marker or a place.
  5.5's red line and label follow the markers they join, and change
  with the Units preferences. The sidebar lists and deletes the lines.
  The owner checked it by hand (G3.8c, #235).
- **Lines are shared as 5.5's `u-rb-a` CoT.** Send… goes to chosen
  contacts or everyone, written field by field as 5.5's `toCot` writes
  it. Others' lines import as 5.5 imports them, tied to the markers they
  name when this Mac has them. A CI leg sends a line between two clients
  (G3.8d, #236). Sending to chosen contacts awaits a hand check (#237).

Not in G3.8: range circles, the bullseye, Bloodhound, the dynamic R&B
tool, measuring along a path, and a menu on the line itself. Lines are
kept across launches since G3.9a.

G3.9 added points as ATAK 5.5 has them:

- **Map items are kept across launches**, as 5.5's StateSaver keeps
  them: archived items' CoT in SQLite, taken back through the importers
  at launch, deferred ones retried last. R&B lines and dropped points are
  kept, and so is a received marker that came with `<archive/>`
  (G3.9a, #242).
- **The Point Dropper** drops 2525C's four affiliations and Spot Map's
  eleven colours with a click, named as 5.5's `genCallsign` and
  `getCount` name them. The owner checked it by hand (G3.9b, #246).
- **Editing**: a right-click menu stands in for 5.5's radial (Details,
  Send…, Range & Bearing from Here, Move, Delete…), and an inspector
  beside the map for its details drop-down (name, affiliation, colour,
  remarks, location). A point drags to move. The owner checked it by hand
  (G3.9c, #247).
- **Points are 5.5's CoT.** A dropped point is written field by field as
  `createDefaultEvent` and the detail handlers write it, with where its
  altitude came from, its author and, once looked up in the inspector,
  its `<__address>`; the kernel's golden test holds it. Others' points
  update as `MarkerImporter` updates them, and a CI leg sends a point
  between two clients (G3.9d, #248).

Not in G3.9: the Mission Specific, user icon set and vehicle palettes,
2525D/E points and the type picker, coordinate entry for placing or
moving, the radial's other tools, menus for contacts and the self
marker, and sending a delete for a removed point.

G3.10 added routes as ATAK 5.5 has them:

- **Routes are 5.5's `b-m-r` CoT.** A route is written field by field
  as `Route.toCot` and the detail handlers write it, and read as
  `RouteImporter` reads it, with 5.5's naming ("Route n"; SP, the
  check points, VDO and the rest by method and direction). They are
  kept across launches, and a force delete removes one. The kernel's
  golden test holds the CoT, and a CI leg sends a route between two
  clients (G3.10a, #257).
- **Routes are drawn as 5.5 draws them**: one line in the route's
  colour, weight and basic line style (solid, dashed, dotted, outlined,
  `GLPolyline.refreshStyle`'s strokes in the engine), waypoints as
  5.5's waypoint icon in the route's colour with their names, control
  points hidden. A CI render step checks their pixels (G3.10b, #258).
- **The route tool, menus and details**: a toolbar Route button draws a
  new route or extends one (a click a control point, ⌥-click a
  checkpoint, a marker a checkpoint at its point); points drag to move,
  with undo. Right-click menus on waypoints, control points and the line
  stand in for 5.5's radials, and an inspector for its route details:
  name, method, direction, type, order, colour, line style, weight, the
  checkpoints with each leg's distance and climb, remarks, Send… and
  Delete…. The owner checked it by hand (G3.10c, #259).

Not in G3.10: navigation and its cues, the route planners, the
elevation profile, route-around regions, GPX and KML export, the Route
Manager list (G3.11), routes embedded in markers (`_route`), draw mode,
dragging a whole line, and dimming the other routes while one is
edited.

G3.11 added 5.5's Overlay Manager as a section of the map's sidebar:

- **The tree is 5.5's.** `filters/overlays_hier.xml`'s overlays and
  rules (first match, the litmus filters, role lists that don't claim
  their items, user icon sets left out), with Range & Bearing under
  Shapes and Routes from the Route Manager's list, over the contacts,
  CoT markers, R&B lines and routes. Counts, empty lists hidden, search,
  the two sorts (alphabetical, distance), Show All (`fov_filter`, 5.5's
  `MapState` view) and Self-Authored, held to 5.5's rules in model tests
  (G3.11a, #262).
- **The sidebar section and visibility.** Each row has 5.5's
  three-state eye, icon, title, and count or position with range,
  bearing and altitude from you. A click goes to the item as
  `scaleToFit` and the focus do (ported line by line) and selects it; a
  route's click opens its actions; a right-click gives the item's radial
  actions; Multi-Select deletes with 5.5's "Are you sure?". A hidden
  item leaves the map, a route takes its points with it, and visibility
  is kept across launches in `cotevents` as each 5.5 importer takes it.
  A CI render step checks a hidden item's pixels go and come back. The
  sidebar's Range & Bearing section folded into the tree. The owner
  checked it by hand (G3.11b, #264).

Not in G3.11: Alerts, Shapes other than R&B, File Overlays, Vehicles,
Waypoints, Track History, the Other Overlays, multi-select Export,
plugin handlers and Auto Send; a focus that follows a moving marker;
Navigate and Reverse in a route's actions; and Android drawables, for
which SF Symbols stand in.

**G3 is closed (2026-11-26) on its exit run** (§The G3 exit):

- **The server:** OpenTAKServer 1.8.3 as a compose project in VMPal's
  container engine on the dev Mac, with a preflight that enrolls and
  connects (PR a, #268). FreeTAKServer was dropped from the exit: it has
  no certificate enrollment (decision 4).
- **The copies' part:** the app's test-only `--exit-script` (PR b, #269).
  It enrolls, connects with the mesh off, drops and sends a point,
  chats, and reports. Two instances run it against the fake servers in
  CI.
- **The run:** `make g3-exit` (PR c, #271) starts from a clean slate,
  runs both copies, checks their reports and the other's dot in each
  window capture, and removes what it enrolled. It passes in about a
  minute, and the owner watched it pass.

Found on the way: ATAK's default Dynamic rate reports a still client to
the server every 180 s, so the exit sets the Constant rate (3 s); two
copies importing one CA raced in the Keychain (fixed); and commo crashed
when a server's TLS handshake finished during the quit (#270, fixed
2026-11-27: trap 23, commo patch 0010).

Next: G4 (`docs/roadmap.md`).

## The plan (approved 2026-11-13)

Decided before this plan (`docs/atak-feature-coverage.md` §The app-layer
decision): ATAK's app code is rewritten in Swift with the Java as the
spec; Swift calls commo's C++ API directly (the JNI binding is the
fallback); Swift reaches the engine through a narrow Java facade,
`EngineBridge`, and map items become engine features written in batches.

Decided with the plan:

- **The app is a SwiftPM package at `app/`**, not an Xcode project and
  not scripts under `dev/`: product code, buildable with `swift build`
  in CI.
- **SwiftUI for the panels; the map stays the AppKit Metal view**, hosted
  with `NSViewRepresentable`, so its render loop and input don't change.
- **The exit runs against FreeTAKServer and OpenTAKServer**, both in
  containers (narrowed to OpenTAKServer on 2026-11-26: FreeTAKServer has
  no certificate enrollment, §The G3 exit). G1 found OpenTAKServer stricter: it doesn't echo a client's
  own events back, so it catches a round trip that only passes on the
  echo (`dev/g1/NOTES.md` §Round-trip contract).
- **The exit runs over TLS with client certificates from the Keychain**
  (port 8089), which is how real TAK servers are run.

Found while planning: commo's own Objective-C binding
(`src/commoncommo/objc`) is not a shortcut. It targets iOS 9.1, has no
QUIC, and covers about half of the C++ API. commo's C++ API is C-shaped
(`const char*`, byte buffers, plain enums), which Swift's C++ interop
handles; its callbacks are abstract C++ classes, which Swift cannot
subclass, so G3.1 adds a small C++ shim that forwards them to Swift.

| Milestone | What | Gate |
|---|---|---|
| **G3.0** | the package, the SwiftUI skeleton, `EngineBridge` v0, `make app` | `make test-app` (CI); G2's gates unchanged |
| **G3.1** | commo from Swift: a C++ listener shim, a `CommoClient` actor | two clients through `fake-cot-server.py` see each other (CI) |
| G3.2 | servers and identity: `.p12` and data-package import into the Keychain, TLS, **certificate enrollment** (1) and the device profile, **QUIC** (2) | TLS and QUIC legs against fake servers, in a throwaway keychain; an enrollment leg against a fake `signClient` |
| G3.3 | **mesh networking** (3): multicast SA and chat, direct TCP, with no server | two clients on one Mac see each other with no server |
| G3.4 | SA: the CoT model, contacts, **`ReportingRate`** (4), and **the self details** (5): a persistent uid, extended roles, `precisionlocation`, the location source | CoT parse tests; golden tests against the kernel's serializer; the rates and stale times follow `ReportingRate`'s rules |
| G3.5 | **GeoChat** (6): All Chat Rooms, one-to-one, team and role rooms, user groups, delivered, read and pending receipts | a chat leg per room kind, with receipts |
| G3.6 | **coordinates** (7): MGRS (the default), DD, DM, DMS, UTM; altitude in MSL (the default) or HAE | conversion tests against the engine's |
| G3.7 | **markers on the map with 2525 symbols** (8), the self marker; the renderer comes from the #171 spike | markers' pixels where expected (CI) |
| G3.8 | **range and bearing** (added 2026-11-20): the numbers and units golden-tested against 5.5, lines on the map, the R&B tool, `u-rb-a` | the kernel's R&B golden test; a line's pixels; one client's R&B line on the other's map |
| G3.9 | **points** (split 2026-11-20): map items kept across launches; dropping, editing and deleting points; points as CoT | an R&B line survives a relaunch; a dropped point reaches the other client |
| G3.10 | routes: `b-m-r` made, edited, drawn and shared | a route render; one client's route on the other's map |
| G3.11 | the Overlay Manager: a sidebar tree of map items by kind, shown or hidden, gone to, sent, deleted, searched (plan 2026-11-25) | a hidden item's pixels gone (CI); hand check |
| Exit | `make g3-exit`: two app instances, TLS, FTS and OTS (narrowed to OTS on 2026-11-26, §The G3 exit) | each sees the other's contact, marker (on screen) and chat |

The numbers in bold refer to the sanity check's gaps (§Plan revision, below).
Before the revision, the order was G3.2 the CoT model and markers, G3.3
GeoChat, G3.4 servers and the Keychain, G3.5 routes and points, G3.6 the
layer manager and coordinate tools.

## Plan revision (2026-11-13): the 5.5 sanity check

After G3.1, the plan was checked against how ATAK 5.5 implements each
feature. The 5.5 app was read at the pin (`atak-civ` `9f6893d`), from
`src/`'s git objects, since the sparse checkout leaves the app out:
`git -C src show 9f6893d:<path>`. Findings came from reading code, not
from running it.

### What already matched

- **Map items as engine features.** 5.5 draws map items through
  `MapItemsFeatureDataStore`, `GLMarkerFeature` and `GLPolylineFeature`,
  on by default (`mapitem.features.enabled` = 1). That is what this plan
  does through `EngineBridge`.
- **commo as the comms core.** ATAK drives the same core through its Java
  binding (`CommsMapComponent`); G3.1 drives it from Swift.
- **The self-SA's shape.** `takv platform='macTAK'` stays: macTAK is not
  an official TAK product.

### The eight gaps, adopted by the owner in this order

1. **Certificate enrollment.** TAK Server users usually get a certificate
   by username and password. ATAK enrolls through commo's own API
   (`enableEnrollment`; `core/impl/enrollmentmanager.cpp` builds
   `signClient`). It then fetches a device profile from
   `/api/tls/profile/enrollment?clientUid=…`, with basic auth on port 8446
   (`CertificateEnrollmentClient`, `DeviceProfileOperation`).
2. **QUIC streaming.** 5.5's stream transports are `tcp`, `ssl` and
   `quic`, with `network_quic_enabled` on by default. ATAK also opens a
   QUIC inbound interface on port 4243. Our commo already has QUIC
   (`make test-quic`).
3. **Mesh networking.** With no server, ATAK still works peer to peer:
   SA on multicast 239.2.3.1:6969, chat on 224.10.10.1:17012, and direct
   TCP on port 4242 (`TadilJContact`, `ChatManagerMapComponent`,
   `CotMapComponent`). macOS's Local Network permission is asked for
   once, at the first multicast, and the app's `Info.plist` gives the
   reason (G3.3b).
4. **SA pacing (`ReportingRate`).**
   - It keeps two streams, unreliable (mesh) and reliable (servers).
   - The strategy is "Dynamic" by default: 30 s and 180 s when
     stationary, and between 20 s and 2 s when moving.
   - "Constant" sends every 3 s and 15 s.
   - The stale time is padded past the interval (`STALE_PADDING`, 15 s).

   G3.1 beacons on a fixed interval with a 30 s stale.
5. **The self details.**
   - **A persistent device uid:** ATAK's `bestDeviceUID` is never cloned
     with the preferences. Stable uids also matter on OpenTAKServer
     (issue 145).
   - **5.5's extended roles:** `customRole`, `customRoleAbbreviation` and
     `displayAsSymbologyGraphic`, mapped to `__group` by the kernel's
     `gov.tak.api.cot.detail.GroupDetailHandler`.
   - **`precisionlocation`.**
   - **A location source:** CoreLocation, manual entry ("set my
     location"), or both.
6. **GeoChat rooms and receipts.** Besides "All Chat Rooms" and
   one-to-one, ATAK has team rooms (`TeamGroup`), role rooms (`RoleGroup`)
   and user-made groups (`ChatDatabase`'s `Groups`), with delivered, read
   and pending receipts (`b-t-f-d`, `b-t-f-r`, `b-t-f-p`, through
   `__chatreceipt`).
7. **Coordinates.** `CoordinateFormat` has MGRS (the default), DD, DM,
   DMS, UTM and ADDR (a street address, which needs a geocoder). Altitude
   shows in MSL by default (`UnitPreferences`), which needs a geoid.
   ADDR waits for a geocoder.
8. **Marker symbols.** 5.5 renders MIL-STD-2525 symbols through the
   kernel (`gov.tak.platform.symbology.milstd2525`, on `mil-sym-java`).
   The revised plan uses a 2525 renderer instead of drawing an icon set
   of our own. Correction (2026-11-13, §Decided below): that code is not
   in our JVM and does not build from public sources, so which renderer
   is a spike (#171).

### Decided (2026-11-13): port the kernel's app-level code to Swift

5.5 moved code that used to be the app's into takkernel's `shared`
module. The question was whether the app calls it on the JVM through
`EngineBridge` or ports it to Swift. Measured at the pin (`main` and
`jre` source sets):

| Package | Lines | ATAK app files importing it | Runs on our JVM? |
|---|---|---|---|
| `gov.tak.api.cot` (CoT model, `CotDetailManager`, group and bullseye handlers, roles) | 6.5k | 29, plus 152 on `com.atakmap.coremap.cot.event` | mostly: `CotEvent` imports `Parcel`; `RolesManager` draws with `android.graphics` (Stub! at runtime) |
| `gov.tak.api.importfiles` (file-type resolvers) | 2.8k | 52 | partly: `android.net.Uri` (G2 has a shim), `android.util.Pair` (stub) |
| contacts API | 1.1k | 2 | yes |
| 2525 symbology | 6.4k | about 20 | **no**: the desktop glue compiles only against the TAK artifactory's renderer (G1.15 in `../g1/NOTES.md`) |
| widgets | 14.3k | — | GL widgets on the map; SwiftUI and AppKit replace them |

Two facts settled it:

- **The detail handlers G3.4 needs never moved.** The kernel has the
  manager and the group and bullseye handlers. The 31 others (contact,
  track, status, `precisionlocation`, `takv`, link, remarks, …) are
  still in the app (`com.atakmap.android.cot.detail`), written against
  `MapItem` and `MapView`, so they are ported to Swift either way.
- **The app doesn't ship `shared`.** `build/MacTAK.app` carries the
  engine, port and annotation jars only; `shared` is built for
  `make test-kernel` alone. The earlier "already in our JVM" was wrong.

**The decision (owner, 2026-11-13):**

- **Port to Swift**: the CoT model and detail manager, contacts and the
  import resolvers, as the original G3 plan had it. CoT stays on the
  commo → `CCommoShim` → Swift path with no JNI round trip, no Android
  stub runs at runtime, the security fixes (#167, #168) land in code we
  own, and the JVM stays the render engine only, which keeps G6 rung 8
  open.
- **The kernel is the test oracle.** Reuse's best upside, emitting what
  Android peers emit, is kept by golden tests: a test leg runs the
  kernel's `CotEvent` and `CotDetailManager` (already compiled and
  tested by `make test-kernel`) over the same inputs as the Swift port
  and diffs the XML. Upstream's serializer defines correct without being
  in the runtime path. G3.4 adds the leg.
- **2525 is decided separately**, after a spike (#171): neither the JVM
  nor Swift gets the symbols for free from public sources. G3.7 waits
  on it.
- **Widgets are skipped.** SwiftUI and AppKit replace them.

### Not adopted (yet)

A G3 exit leg against a real ATAK-CIV client, such as an Android
emulator, would catch interop drift that two macTAK clients can't. It
was suggested in the sanity check but not adopted.

## G3.0 — the app skeleton (2026-11-13, branch `g3/app-skeleton`)

### What changed

- **`app/Package.swift`**, with four targets:
  - `CJavaBoot`: the C that finds `libjli` and creates the JVM, moved
    from `dev/g2/shell` (`jni_boot.c`, `include/bridge.h`).
  - `MacTAKCore`: `JNI` (Swift over the JNI function table, main thread
    only), `JavaBoot`, `EngineBridge` (the Swift client and
    `MapConfig`) and `MetalView` (the map's view and its input, moved
    from the shell).
  - `mactak-shell`: the G2 harness, now only option parsing, the
    scripted input and the gates' window life cycle.
  - `MacTAK`: the SwiftUI app. `LaunchConfig` reads
    `Resources/engine/launch.json`; `EngineHost` boots the JVM, starts
    the map and tears it down on quit.
- **`jni.h` is the repo's pinned copy** (`dev/g1/jdk-include`). The JNI
  calls used are JNI 1.8's, which JDK 21 serves unchanged, so building
  the package needs no JDK; CI's shell job dropped its JDK step.
- **`mactak.engine.EngineBridge` and `MapConfig`**
  (`dev/g2/render/src/mactak/engine`). `MapConfig` is a plain data holder
  whose public fields Swift sets by name; `EngineBridge` delegates to
  `WindowApp`, which keeps the render thread, the gates and the frame log.
  `MapConfig.contentGate` (default true) lets the app skip the
  first-frame content check: its data may keep loading after the first
  frame.
- **`build-shell.sh`** runs `swift build -c release --product
  mactak-shell` and copies the binary to `dev/g2/build/mactak-shell`, the
  path `run.sh` and the gates use.
- **`app/bundle.sh`** (`make app`) assembles `build/MacTAK.app`: the app,
  the render classes, the jars, the engine natives and ANGLE, GDAL's JNI
  library, the starting data and `launch.json`, ad-hoc signed. It's a
  development bundle for this Mac: it starts the JDK 21 that `java_home`
  finds, and the natives link Homebrew's libraries by absolute path. A
  self-contained bundle is G5's work.
- **`make test-app`** builds every product and runs `swift test`. CI runs
  it in the shell job. Its two tests are drift checks across the JNI
  boundary: Swift's `MapConfig` sets exactly the fields `MapConfig.java`
  declares, and Swift's `Gesture` matches `InputBridge`'s kinds.

### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 2 tests pass. A/B: a field added to `MapConfig.java` alone fails the drift test ("Java fields Swift never sets: probe") |
| `make test-shell` | all four legs pass (first frame, exit code, live with resize, gestures) |
| `make test-render` | all four gates pass |
| `render/test/input-bridge.sh` | passes |
| `make exit-run` | 4 runs: 3 with zero dropped frames; 1 dropped one frame (27 ms at 4.48 s, 0.6 ms CPU, 0.26 ms GPU): trap 77 of G2, tracked in #125, at its usual rate |
| `make app` | the window opens with the sidebar and the map: NAIP imagery, terrain and the landmarks, interactive; ⌘Q tears the engine down and exits |
| `make lint` | passes |

### Traps

- **1 — SwiftUI sizes the map view twice before it settles.** The view
  joins its window and gets a first size, and SwiftUI then resizes it
  while laying out the window. Starting the engine on the first size
  created the window surface after the layer's drawable had moved on, and
  the surface check failed ("rebuilt surface did not take the new size").
  `MetalView` now reports ready only once it's in a window with a
  non-empty size, and the app starts the engine one run-loop turn later.
  A resize by the user in the half second before the surface exists could
  still race; the G2 gates never resize then, and the app shows the
  failure rather than hanging.

  **Follow-up (2026-11-30, `fix/live-resize-race`):** the same check also
  failed during a live drag-resize, long after start-up. The host sets the
  layer's next size and queues it while the render thread rebuilds the
  surface for the previous one, and ANGLE sizes the rebuilt surface from
  the layer as it is then. `adoptSurfaceSize` now keeps the size the
  surface took, `EglRenderContext.resize` reads it back
  (`NativeEgl.surfaceWidth`/`surfaceHeight`), and the queued resize to it
  is a no-op. The render harness's `--resize-race` reproduces it (CI's
  window-surface step) and failed before the fix with the app's message.

## G3.1 — commo from Swift (2026-11-13, branch `g3/commo-from-swift`)

### What changed

- **`CCommoShim`** (C++): one `Forwarder` class implements commo's
  `CommoLogger`, `CoTMessageListener`, `ContactPresenceListener` and
  `InterfaceStatusListener` and forwards each callback to a C function
  pointer with the caller's context. Its API (`commo_shim.h`) is plain C:
  create and destroy, add and remove a streaming interface (TCP, or SSL
  with PKCS#12 bytes), broadcast, and send to contacts. No C++ exception
  leaves the shim; each failure comes back as a message.
  `mactak_commo_init_libraries` does what the Java binding's
  `initThirdpartyNativeLibraries` does (libxml2, OpenSSL, curl), finding
  the functions with `dlsym` because commo has already loaded them, so the
  shim needs none of their headers or link flags.
- **`MacTAKComms`**: the `CommoClient` actor (connect, disconnect,
  broadcast, send, `shutdown`) with one `AsyncStream<CommoEvent>` for CoT,
  contacts, interface changes and commo's log (filtered by level). Its
  beacon sends self-SA on a period and once more 500 ms after each
  interface comes up. `Presence` builds the self-SA, ported from G1's
  `CotXml.presence` and `xmlEscape`.
- **`MacTAKCommsTests`**: two clients through `fake-cot-server.py` on a
  free port. A connects and beacons; B connects, beacons and drops a
  marker. The test passes when A sees B as a contact and gets B's marker,
  and B gets A's presence: G1's round-trip contract (`dev/g1/headless/run.sh`).
  Two smaller tests check that a shut-down client refuses to send and that
  the presence escapes its text.
- **`make test-app-comms`** runs the package's build and tests with
  `MACTAK_COMMO_LIB` set to commo's directory. (It first staged commo
  through `app/stage-commo.sh`, retired with trap 2's fix below.) CI runs it in
  the comms job, right after `build-commo.sh`.

### Decided while building

- **A C API, not Swift's C++ interop.** The plan had Swift calling commo's
  C++ API directly, with a shim only for the callbacks. Swift's C++
  interop is a per-module compiler mode that can carry over to the
  modules that import one built with it: here, `MacTAKComms` and then the
  app. With a plain C header, the shim does the C++ calls as well, and
  the rest of the package stays ordinary Swift. The shim is about 400
  lines with its header.
- **The comms targets are optional, for now.** `Package.swift` adds
  `CCommoShim`, `MacTAKComms` and their tests only when `MACTAK_COMMO_LIB`
  is set. Building them needs commo's headers (`src/`) and a built commo,
  which CI's shell job doesn't have and shouldn't build for every app
  change. The comms job has both. The switch is an environment variable,
  so it's explicit; the targets come and go with it (checked with
  `swift package describe`). G3.2 has to settle this, since the app itself
  will need commo: the likely answer is that the shell job builds against
  the comms job's commo artifact.
- **`MacTAKComms` is its own module**, not `MacTAKCore/Comms` as planned,
  so that `MacTAKCore` still builds without commo.

### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app-comms` | 3 comms tests pass; the two-client test takes 4.2 s and passed 5 more runs in a row. A/B: with the shim's CoT forwarding disabled, it fails after 15 s waiting for B's marker |
| `make test-app` | 2 tests pass; the package still builds without commo (the comms targets are absent) |
| `make lint` | passes |

### Traps

- **2 — commo's install name points next to its loader.**
  `build-commo.sh` names the dylib `@loader_path/libcommoncommo.dylib`,
  which is right for the JNI library beside it. A Swift binary linked
  against it would look for commo in its own directory: the test bundle's,
  or the app's `MacOS/`. `app/stage-commo.sh` copies it to
  `app/.build/commo` with the install name `@rpath/libcommoncommo.dylib`
  (signed again: `install_name_tool` breaks the signature), and the shim's
  target adds that directory as an rpath. G1's copy is left as it is.
  **Fixed at the source** (2026-11-16, #152, `dev/g1/NOTES.md` §G1.32):
  `build-commo.sh` now names commo `@rpath/libcommoncommo.dylib`, its JNI
  library finds it through an `@loader_path` rpath, and the Swift package
  links `dev/g1/native-dist` directly; `app/stage-commo.sh` is gone.
- **3 — the app claimed macOS 14; its floor is macOS 27.** G3.0 set
  macOS 14 in `Package.swift` and `Info.plist` without a decision behind
  it, while every native library the app loads was built for the build
  machine's macOS: commo and the engine for 27.2, Homebrew's GDAL for
  27.0 (ANGLE's pair for 12.0). The owner's floor is macOS 27, so both
  now say 27.0 (2026-11-13). Two consequences:
  - **CI:** a package built for 27 doesn't launch on 26, so the two jobs
    that run it, `shell compile` and `comms stack`, moved from `macos-26`
    to `xcode-27`, GitHub's macOS 27 image. It's a preview: GitHub warns
    it can be unstable and queue longer. actionlint doesn't know the label
    yet, so `.github/actionlint.yaml` lists it. The other jobs never
    launch the app and stay on `macos-26`.
  - **The libraries:** the linker still warns, because commo is built for
    27.2, newer than the floor. `build-commo.sh` and `build-native.sh` set
    no deployment target, so the libraries need whatever macOS built them.
    G5's self-contained bundle has to build commo, the engine and the
    Homebrew libraries for 27.0.

## G3.2 — servers and identity (plan approved 2026-11-16)

Four PRs (plan: `~/.claude/plans/refactored-wibbling-muffin.md`):

| PR | Branch | What |
|---|---|---|
| **a** (#184) | `g3/commo-in-app` | commo in every build; the QUIC transport; the mutual-TLS and QUIC legs |
| **b** (#186) | `g3/keychain-identity` | identities in a file-based keychain, exported to commo as in-memory PKCS#12; data-package import, ported from ATAK 5.5 with `DataPackage.java`'s hardening |
| **c** (#187) | `g3/enrollment` | certificate enrollment through commo; the device profile; a fake enrollment server |
| **d** | `g3/servers-pane` | the app's servers pane: add, import, enroll, connect |

Decided with the plan (owner, 2026-11-16):

- **The app always builds with commo.** This settles G3.1's open
  question: CI's shell job builds against the commo the comms job uploads
  instead of building its own.
- **One TLS stack: OpenSSL 3.** Every connection to a TAK server goes
  through commo, or through the curl and OpenSSL 3 that commo already
  carries, reached from `CCommoShim`. The device profile's HTTPS GET
  (G3.2c), which commo's own API can't make, is a shim function, not
  `URLSession`. No `URLSession` or Network.framework for TAK traffic, now
  or later. The Keychain stores identities and passwords; it does no TLS.
- **The keychain is the file-based kind** (`SecKeychain`), not the data
  protection keychain, which needs a team-ID entitlement that the
  ad-hoc-signed development bundle can't have. Tests use a throwaway
  keychain in a temporary directory.

### G3.2a — commo in every build, TLS and QUIC (2026-11-16, branch `g3/commo-in-app`)

#### What changed

- **`app/Package.swift`**: `CCommoShim`, `MacTAKComms` and their tests are
  always targets. commo comes from `dev/g1/native-dist`, or the directory
  `MACTAK_COMMO_LIB` names; the manifest stops with the fix when commo or
  `src/`'s headers are missing, rather than failing at link time.
- **The QUIC transport**: `MACTAK_COMMO_QUIC` in the shim, commo's
  `TRANSPORT_QUIC`, with the same certificate arguments as SSL. Swift's
  `CommoTransport` is `.tcp`, `.ssl(TLSCredentials)` or
  `.quic(TLSCredentials)`; `TLSCredentials` holds the identity and the CA
  as PKCS#12 bytes and their passwords, in memory.
- **`fake-cot-server.py --client-ca CA`**: mutual TLS, as a TAK server's
  port 8089 runs. A client must present a certificate that chains to the
  CA; the server logs each accepted client's CN.
- **`fake-quic-server.py` relays** each client's events to the other
  clients, on the bidirectional stream each client opened (commo's client
  reads its own stream), framed on `</event>` like the TCP server. Its
  aioquic venv moved into `test/quic-venv.sh`, which `quic.sh` and
  `make test-app` share.
- **The tests** (`app/Tests/MacTAKCommsTests`): the round trip from
  G3.1 is now `Support/TwoClients.swift`, run over each transport.
  `Support/TestPKI.swift` makes a throwaway PKI with Homebrew's openssl@3
  (one CA, a serverAuth leaf, clientAuth leaves, and an impostor from a
  second CA). `SecureTransportTests` adds three legs:
  - two clients over mutual TLS (the server sees CN `a` and `b`)
  - an impostor from another CA refused: its handshake fails at the server,
    and its marker never reaches the connected client
  - two clients over QUIC through `fake-quic-server.py`.
  `make test-app` passes the venv's python in `MACTAK_QUIC_PYTHON`, and
  `MACTAK_REQUIRE_ALL_LEGS` turns the QUIC leg's skip (outside make) into
  a failure.
- **`make test-app`** runs every leg, and `make test-app-comms` is now
  its alias. **CI:** the shell job `needs` the comms job, checks out
  `src/` (sparse), installs commo's runtime libraries from Homebrew
  (openssl@3, libxml2, protobuf with abseil), downloads the
  `commo-stack-macos-arm64` artifact into `dev/g1/native-dist` and runs
  `make test-app`. The comms job's own Swift step is gone.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 8 tests pass (2 core, 6 comms); the comms tests take 23 s; 5 runs in a row pass |
| CI's shell job | passes; its first run and one rerun hung until trap 5's fix |
| A/B: trap 5's fix reverted | the comms tests use 24.7 s of CPU in 25.7 s (one core spinning), against 3.7 s with the fix |
| A/B: the server stops verifying client certificates (`CERT_NONE`) | the impostor test fails ("server never printed tls handshake failed"), and the mutual-TLS test fails on the missing CNs |
| A/B: the shim sends QUIC as SSL | the QUIC leg fails: A's interface never comes up |
| `make test-quic` | passes (the relaying server and the shared venv) |
| `make test-tls` | passes (`fake-cot-server.py --tls` without `--client-ca` is unchanged) |
| `make lint` | passes |

#### Traps

- **4 — commo's socket writes raise SIGPIPE, and only the JVM ignored
  it.** commo writes with no `SO_NOSIGPIPE` or `MSG_NOSIGNAL`. When a
  server closes a connection commo then writes to (here, the server
  refusing the impostor's certificate), the process gets SIGPIPE, and a
  process that hasn't ignored it dies: the comms test runner exited with
  signal 13, 3 runs out of 3. G1 never saw it because the JVM ignores
  SIGPIPE. `mactak_commo_init_libraries` now ignores it for the whole
  process, so the write fails with `EPIPE` and commo reconnects. The app
  inherits the fix, since every `CommoClient` goes through it.
- **5 — a `FileHandle` readability handler spins at end of file.** The
  test helper `FakeServer` drains each fake server's output with
  `readabilityHandler`. At end of file, `availableData` is empty and the
  handler, left in place, is called again at once, forever: every server a
  test had stopped kept one dispatch queue busy-looping. On the dev Mac
  that cost a core and nothing else. On CI's 3-core runner, two spinning
  queues starved the code that notices a child exiting, and `stop()`'s
  `waitUntilExit()`, which has no timeout, waited for a python server that
  had already exited: the shell job hung for 18 minutes, then again on a
  rerun. A stack sample from a temporary watchdog step showed both: the
  test in `FakeServer.stop()` → `waitUntilExit`, and two queues in the
  handler. The handler now removes itself at end of file, and `stop()`
  waits on a `terminationHandler` for at most 10 s after SIGTERM and 5 s
  after SIGKILL. CI's test step has its own 12-minute limit.

### G3.2b — identities in the Keychain, data-package import (2026-11-17, branch `g3/keychain-identity`)

#### What changed

- **`DataPackage`** (`MacTAKComms/Import`): the server connections an
  ATAK data package carries. The plan said to port G1's
  `DataPackage.java`, but its key names turned out not to be ATAK's
  (§Found while building). So this is a port of what ATAK 5.5 does, read
  at the pin:
  - `PreferenceControl.loadSettings`: `cot_streams`' `count`, and for each
    index `connectString`, `description`, `enabled`, `useAuth`,
    `cacheCreds`, `caLocation`, `caPassword`, `certificateLocation`,
    `clientPassword`, `enrollForCertificateWithTrust` and `enrollUseTrust`.
  - `ImportCertResolver`: certificates named in `app_preferences` are the
    default for a connection that names none of its own;
    `locationCallsign` is the callsign.

  It reads every `.pref` in the package, as ATAK does, and finds each
  named certificate by basename, as ATAK copies every `.p12` into one
  directory. The hardening of `DataPackage.java` carries over:
  - suspicious entry names are refused
  - every entry is size-capped (#31)
  - two PKCS#12 files with one basename are refused (#32)
  - the connect string is parsed strictly (#32), now with `quic`
  - a DOCTYPE or entity declaration is refused
  - no description prints a password.
- **`ZipArchive`**: Foundation has no zip reader and commo carries none,
  so this is about 200 lines over the Compression framework (raw
  DEFLATE). It reads stored and deflated entries only, and refuses
  zip64, encryption and multi-disk archives. The size cap holds against
  the bytes actually inflated: an entry that claims fewer bytes than it
  holds fills a one-byte overflow and is refused. Every CRC-32 is
  checked. Nothing is written to disk.
- **`IdentityStore`** (`MacTAKComms/Identity`), over a file-based keychain
  (the login keychain, or a test's throwaway one):
  - A client identity is a real Keychain identity. `credentials` exports
    it as PKCS#12 under a random password, in memory, each time commo
    needs it. Apple exports with legacy algorithms (RC2-40, 3DES), which
    commo reads because it loads OpenSSL's legacy provider (trap 7).
  - A truststore is kept as the PKCS#12 bytes and password it came with,
    in one generic-password item. The Keychain can't export certificates
    alone as PKCS#12 (`SecItemExport` returns -50), and commo needs a
    PKCS#12.
  - Both are named by a certificate's SHA-256 (`Fingerprint`). Every
    `.p12` is parsed in memory first (`kSecImportToMemoryOnly`, macOS 15
    and later), so a wrong password reaches no keychain (trap 6), and a
    second import of the same identity is harmless.
- **`ServerConfig`**: what the app keeps per server, built from a package
  by `IdentityStore.importServers(from:)`: the address, ATAK's flags and
  the two fingerprints, no secret, `Codable`. `transport(using:)` gives
  commo `.tcp`, `.ssl` or `.quic`, with credentials exported from the
  store.
- **The tests**:
  - `ImportParsingTests`: connect strings, the zip reader (including an
    archive from the system's `zip`), a package with two servers and
    default certificates, and each refusal.
  - `IdentityStoreTests`: the gate leg, plus a wrong password, a second
    import, removal, a truststore offered as an identity, and nothing
    reaching the login keychain.
  - Test helpers: `Support/ZipWriter.swift` crafts the hostile archives,
    and `Support/TemporaryKeychain.swift` makes the throwaway keychain.
    `SecKeychainCreate` is deprecated, so it lives in the tests, not the
    library.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 24 tests pass: 2 core and 22 comms (16 new) |
| The gate leg | two clients import a data package each into a throwaway keychain and see each other over mutual TLS with the exported identities; the server logs CN `a` and `b` |
| A/B: the export hands commo a wrong password | the gate leg fails |
| A/B: no overflow byte in the inflate | "an entry larger than its header says" passes the cap, and its test fails |
| A/B: no entry-name check | the hostile-package test fails |
| Login keychain after the runs | no test certificate or identity; no throwaway keychain left behind |
| `make lint` | passes |

#### Found while building

- **G1's importer reads key names ATAK 5.5 doesn't write.**
  `DataPackage.java` takes the address from `addressN` and the
  certificates from `plugin_firecrypt`'s `ClientFile`, `CAFile` and
  `Password`. Its class comment says the shape was a guess ("not yet
  verified against a real OpenTAKServer package"). ATAK 5.5 reads
  `connectStringN`, `caLocationN`, `certificateLocationN` and the two
  passwords (`PreferenceControl`, `ImportCertResolver`). The Swift
  importer follows 5.5. G1's `--datapackage` flag and its canary still
  use the old names; whether to fix them is open.

#### Traps

- **6 — `SecPKCS12Import` without a keychain imports into the login
  keychain.** On macOS, leaving out `kSecImportExportKeychain` doesn't
  parse in memory: it imports into the default keychain. A probe written
  while designing the store left a test CA in the login keychain. It was
  found with `security find-certificate` and deleted by its hash. The
  store parses every `.p12` with `kSecImportToMemoryOnly` and imports
  only with an explicit keychain, or none (the login store), on purpose.
  `testNothingReachesTheLoginKeychain` guards it.
- **7 — the app bundle has no OpenSSL legacy provider.** Apple's PKCS#12
  export, and ATAK's own `.p12` files, use RC2 and 3DES, which OpenSSL 3
  reads only with its legacy provider. commo loads it
  (`cryptoutil.cpp`: `OSSL_PROVIDER_try_load(NULL, "legacy", 1)`), from
  OpenSSL's module directory, which on this Mac is Homebrew's cellar.
  `app/bundle.sh` doesn't stage `ossl-modules/legacy.dylib`, so a
  self-contained `MacTAK.app` could read neither. **Fixed in G3.2d**: the
  bundle stages it and the app sets `OPENSSL_MODULES`.

### G3.2c — certificate enrollment and the device profile (2026-11-17, branch `g3/enrollment`)

#### What changed

- **The shim** forwards commo's `EnrollmentIO` to a new callback,
  `enrollment_update`. Only signing's success carries data: the new
  identity and the server's CAs as PKCS#12. The private key from keygen
  is never passed out on its own. `mactak_commo_enroll_init` and
  `mactak_commo_enroll_start` are separate calls, so Swift can register
  its waiter for the id before any update can arrive. `enroll_init`
  refuses to run without a CA: commo with no CA accepts any server
  (#146), and an A/B below shows it enrolling with a server from another
  CA.
- **`mactak_commo_https_get`**: the device profile's GET, through the
  curl commo carries (8.23.0 on OpenSSL 3, from `fetch-curl.sh`), called
  directly against commo's exports, with curl's headers from
  `dev/g1/build-curl/prefix/include`. Settings:
  - the CA from a PEM blob only, with `CURLOPT_CAINFO` and `CURLOPT_CAPATH`
    cleared, so no system roots come in
  - peer verification always on; host verification as asked
  - https only, no redirects, a body cap, a timeout, basic auth.

  This is the one-TLS-stack rule (§G3.2) in practice.
- **Swift**:
  - `CommoClient.enroll(host:port:user:password:ca:…)`, with a
    watchdog timeout.
  - `TakHTTPS.get`.
  - `IdentityStore.enroll(_:user:password:using:)`, which runs ATAK
    5.5's flow (`CertificateEnrollmentClient`, `DeviceProfileOperation`,
    read at the pin). It enrolls on port 8446 with the server's
    truststore, with 4096-bit keys. It keeps the new identity, and the
    CAs the server sent as the server's truststore. Then it GETs
    `/Marti/api/tls/profile/enrollment?clientUid=` on the same port with
    the same basic auth. A data package comes back as a `DataPackage`
    (now allowed to carry no server); 204 or 404 means no profile.

  Host verification follows ATAK: off when the trust is the server's own
  truststore, as servers are often reached by an address their
  certificate doesn't name.
- **`dev/g3/test/fake-enroll-server.py`**: TAK Server's enrollment port.
  It's stdlib Python plus `openssl` to sign the CSR, serving `tls/config`,
  `signClient/v2` and `profile/enrollment` behind basic auth.
- **CI**: the comms job's artifact carries curl's headers too, and the
  shell job downloads it into `dev/g1`.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 28 tests pass: 2 core and 26 comms (4 new) |
| The gate leg | `alice` and `bob` enroll through two `CommoClient`s; the server signs `CN=alice, O=macTAK test, OU=fake enrollment`; the profile's callsign arrives; the two then see each other over mutual TLS with the enrolled identities (the TLS server logs CN `alice` and `bob`) |
| Refusals | a wrong password fails at the config request ("authentication failed", the server logs a 401); a server from another CA gets no request, from enrollment or the GET; a certificate without the host's name fails the GET's name check; an `http` URL is refused |
| A/B: curl stops verifying the peer | the untrusted-server test fails: the GET fetched, and a request reached the server |
| A/B: commo gets no CA | the untrusted-server test fails: commo enrolled with a server from another CA (#146) |
| `make lint` | passes |

#### Not yet

- **Quick connect**: ATAK's enrollment with no truststore, trusting the
  system's public CAs (`getQuickConnect()`). commo takes CAs only as
  PKCS#12, and the Keychain can't export certificates alone in that form
  (G3.2b). So `IdentityStore.enroll` refuses a server without a
  truststore. It needs a PKCS#12 of the public roots, built by OpenSSL
  in the shim, say. **Done in G3.2e (2026-11-20).**

#### Traps

- **8 — a pretty-printed signing reply crashes commo.**
  `parseSigningXML` (`enrollmentmanager.cpp`) builds a `std::string` from
  every child node's text, and a whitespace text node between
  `<signedCert>` and `<ca0>` has none: a NULL pointer, and the process
  dies with SIGSEGV. Checked by making the fake server indent its reply,
  which killed the test runner with signal 11. TAK Server sends the reply
  compact, so the fake does too. But any trusted enrollment server that
  indents its XML would crash the app. An empty element (`<ca0/>`)
  crashed it the same way.

  **Fixed (2026-11-17):** commo patch 0009 reads only element children,
  and fails the signing step ("Empty certificate returned by server")
  on an element with no text. The fake server's `--reply-shape indented`
  and `--reply-shape empty-ca` drive two tests in `EnrollmentTests`:
  - an indented reply enrolls
  - an empty CA fails at signing.

  Without the patch, both kill the test runner with signal 11. With it,
  all 44 app tests pass.
- **9 — `http.server` does a reverse DNS lookup when it binds.**
  `HTTPServer.server_bind` sets `server_name` from
  `socket.getfqdn(host)`. On CI's first run of this PR, three of four
  enrollment tests failed with "server never printed listening": the fake
  enrollment server was still running at the 15 s limit with no output,
  so it hadn't reached its "listening" line. The fourth, the first to
  run, passed. A lookup that hangs on the runner fits, and G1's
  `http-witness.py`, which binds through `socketserver.TCPServer` (no
  lookup), has never hung on CI. `fake-enroll-server.py` now binds the
  same way and keeps `http.server`'s request handling; nothing uses the
  name. The diagnosis is the likely cause, not a measured one: this Mac
  never showed the hang. CI's reruns of the shell job are the check.

### G3.2d — the servers pane (2026-11-17, branch `g3/servers-pane`)

#### What changed

- **`ServerConnections`** (`MacTAKComms/Servers`), the model under the
  pane:
  - one `CommoClient` for every enabled server, with a beacon
  - the server list persisted as JSON in a settings store (`UserDefaults`
    in the app); certificates only in the `IdentityStore` (the login
    keychain)
  - adding, removing, enabling and disabling servers
  - importing a data package, or a server's `.p12` files
  - enrolling (G3.2c), applying a package's or profile's
    `locationCallsign`
  - a status per server: off, connecting, connected, or failed with
    commo's reason (`NetInterfaceErrorCode` by name, from
    `netinterface.h`), matched by endpoint id. An interface can come up
    before `connect` returns its id, so up endpoints are remembered.

  The uid (`MACTAK-<UUID>`) and callsign persist too, as placeholders
  for G3.4's self details.
- **The app**: a Servers section heads the sidebar (`ServersView.swift`):
  - a row per server with its status and an on/off switch
  - a + menu: Add Server…, Import Data Package…
  - sheets to enroll and to import certificates; Remove in the row's menu.

  `AppDelegate` starts the connections at launch, and stops them before
  the engine at quit. The app target now depends on `MacTAKComms`.
- **OpenSSL's legacy provider in the bundle** (trap 7): `app/bundle.sh`
  stages `ossl-modules/legacy.dylib` as one more `stage-runtime.py` root,
  relinked to the bundle's `libcrypto`. `CommsRuntime.configure()` sets
  `OPENSSL_MODULES` to `Contents/Frameworks` before any `CommoClient`
  exists. commo loads the provider in every `Commo` constructor
  (`CryptoUtil::staticInit`).
- **`MacTAK --check-comms-runtime`**: starts commo as the app does,
  prints commo's own line about the legacy provider, and exits 0 when it
  loaded. `app/check-bundle-runtime.sh` (`make test-app-bundle`) runs it as
  its third leg. The leg requires `legacy.dylib` to come from the
  bundle's `Frameworks`, and its images join the "nothing from outside
  the bundle" check.
- **The commo rpath moved off `CCommoShim`**, which handed it to every
  binary linking the shim, onto `MacTAKCommsTests`: the app's binary must
  carry no absolute rpath. `dev/deps/check-bundle.py` now resolves an
  `@executable_path` rpath in an executable (the app's own directory),
  since the app links commo through one. In a library it still counts for
  nothing.
- **Tests** (`ServerConnectionsTests`):
  - a data package imported through the model connects over mutual TLS
    and shows connected
  - the list, uid and callsign persist
  - disabling disconnects (the server sees the client leave), and
    removing forgets the server
  - a refused connection shows "connection refused"
  - an SSL server with no certificates says so.

  `FakeServer.waitFor(_:within:)` is the async wait for main-actor tests
  (§Found while building).

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 31 tests pass: 2 core and 29 comms (3 new) |
| `make app` | the bundle builds; `check-bundle.py` passes 136 Mach-O files, `legacy.dylib` among them |
| `make test-app-bundle` | all three legs pass: commo in the bundle logs "ossl legacy provider loaded successfully" with `OPENSSL_MODULES` at the bundle's `Frameworks`, and nothing loads from outside the bundle |
| A/B: `CommsRuntime.configure()` made a no-op | commo still loads the provider, from Homebrew's cellar, and the check exits 0: the leg's dyld checks are what catch it (`legacy.dylib` from `/opt/homebrew/Cellar/openssl@3/…`) |
| The app, launched from the bundle | the map draws and commo starts beside it, with no commo error. The engine's three startup errors (`IO2.cpp` code 8, `file://`, system typefaces) appear on `main`'s bundle too. The first launch's first frame took 439 ms (cold); two relaunches, 19 ms |
| `make lint` | passes |

Not run by an agent: the pane by hand (add, import, enroll and connect
through the GUI), against a real TAK server.

#### Found while building

- **A main-actor test can't wait on the main actor with a sleep.** The
  first run of the disable test failed: the server never saw the client
  leave. `ServerConnectionsTests` is `@MainActor`, and the synchronous
  `FakeServer.waitFor` sleeps the thread, so the model's disconnect task,
  queued on the same actor, never ran until the wait gave up. Two probes
  showed `CommoClient.disconnect` closing the socket at once over TCP and
  TLS. Giving the async wait its own label (`within:`) keeps Swift from
  preferring it at the synchronous call sites: overloading on `async`
  alone broke them.

### G3.2e — quick connect (2026-11-20, branch `g3/quick-connect`)

G3.2c's "not yet": ATAK's TAK Server Quick Connect, enrollment against
the public CAs for a server with a certificate from one.

#### What 5.5 does (read at the pin)

- The dialog (`EnrollmentDialog`) takes an address, a username and a
  password. `onEnrollmentOk` drops any `scheme://`, takes the port
  after the host (8089 if none), and the proto `quic` if given, else
  `ssl`. It adds the server with `enrollForCertificate` on and
  `enrollUseTrust` off, and enrolls it with `isQuickConnect`.
- A server with `enrollUseTrust` off enrolls the same way however it was
  added (a data package's `enrollUseTrust=0`, the add dialog's "Enroll
  with Preconfigured Trust" unchecked).
- `CertificateEnrollmentClient.execute`, quick connect:
  - The enrollment trusts the local trust manager's issuers, Android's
    public CAs among them, as a PKCS#12.
  - commo's `verifyHost` is on.
  - A server that sends no CAs fails: "Server did not return trust
    configuration".
  - The CAs it sends become the server's truststore.
  - The device profile is fetched with host names checked
    (`allowAllHostnames` off).
- A quick connect that fails removes the server it added.

#### What changed

- **`mactak_commo_ca_pkcs12`** (`CCommoShim`): DER certificates in, a
  PKCS#12 holding each as a CA out (`PKCS12_create` with no key or leaf,
  OpenSSL 3's default algorithms), where commo's `readCACerts` finds
  them. OpenSSL's entry points are looked up with `dlsym`, as
  `initLibraries` looks up `OPENSSL_init_ssl`, so the shim still has no
  OpenSSL headers or link flags and there is one OpenSSL in the process.
  `TLSTruststore(certificates:)` wraps it.
- **`IdentityStore.publicRoots`**: the system's roots
  (`SecTrustCopyAnchorCertificates`), or the tests' CA standing in.
- **`IdentityStore.enroll`**: with `enrollUseTrust` off, it follows 5.5:
  - It trusts the public roots, with the name checked, on the enrollment
    and on the profile GET.
  - It requires the server's CAs, checked before the identity is kept,
    and keeps them as the server's truststore.
  - With `enrollUseTrust` on, it behaves as before.
- **`ConnectString(quickConnect:)`**: the dialog's address rules; IPv6 in
  brackets too, and a `/path` dropped.
- **`ServerConnections.quickConnect`**: adds the server under the address
  as typed, enrolls it, and removes it if the enrollment fails.
- **The app**:
  - a Quick Connect… item heads the Servers + menu, with ATAK's three
    fields
  - Add Server gets ATAK's "Enroll with preconfigured trust" toggle, on by
    default
  - the Enroll sheet and the row's menu no longer ask for a truststore
    when the server doesn't use one (`ServerConfig.canEnroll`).
- **Tests** (`QuickConnectTests`, 7):
  - The gate: a quick connect through `ServerConnections` against the
    fake server adds it with an identity and the CA it sent as its
    truststore, and the profile's callsign arrives over the name-checked
    GET.
  - A failed quick connect keeps no server.
  - The refusals:
    - a certificate that doesn't name the host
    - a server no public CA signed (neither reaches the server)
    - a server that sends no CA, which keeps no identity.
  - The system's real roots make a PKCS#12 commo reads: it refuses the
    test server as untrusted, not as an invalid CA.
  - The address rules.

  `TestPKI` gains a server leaf naming 127.0.0.1 (`subjectAltName`), and
  `FakeServer.enroll(named:)` serves it.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 132 tests pass (7 new) |
| A/B: the enrollment's name check off | the name test fails: the server is enrolled |
| A/B: the "sent no CA" check off | that test fails: the enrollment succeeds and keeps an identity |
| `make lint` | passes |

Not run by an agent: a quick connect by hand against a real TAK server
with a public CA's certificate.

#### Unlike 5.5

- 5.5's trust manager also holds the CAs ATAK itself carries and any the
  user installed. Here the public CAs are the system's roots only; a CA
  added to the Keychain by hand is not trusted.
- 5.5 keeps the username and password (`TYPE_COT_SERVICE`). macTAK keeps
  no passwords: a client certificate is what connects.

### G3.2f — tak:// links (2026-12-07, branch `g3/tak-links`)

A TAK Portal hands a new user two links, to tap or to scan as a QR code:
one enrolls the device, one sets its callsign, team and role. macTAK
opens both.

#### What 5.5 does (read at the pin)

- The manifest's `VIEW` filter takes every `tak://` URI. `ATAKActivity`
  broadcasts it as `ONSTART_URI`, and three receivers match on host and
  path.
- `CotMapComponent`, `com.atakmap.app/enroll?host=&username=&token=`:
  with all three present it asks "Would you like to perform quick
  enrollment as '…' with the server '…'? Please make sure you trust this
  server before connecting." Yes calls
  `CertificateEnrollmentClient.onEnrollmentOk(host, "", host, username,
  token)`: a quick connect (G3.2e) whose password is the token.
- `PreferenceControl`, `com.atakmap.app/preference?keyN=&typeN=&valueN=`:
  it asks "Would you like to apply the configuration from an external
  source?" Yes sets each `key…` with the `type…` and `value…` that share
  its postfix: `string` (also with no type), `boolean`, `integer`, `long`,
  in any case; another type sets nothing. A value that doesn't parse is
  false or 0 (`Parsers`).
- `ImportExportMapComponent`, `com.atakmap.app/import?url=`: not ported.
- Android's `Uri.getQueryParameter` takes the first value under a name,
  percent-decoded, with `+` a space.

#### What changed

- **`TakLink`**: a `tak://` URL as an enrollment or a list of typed
  preferences, read by the rules above.
- **`TakLinks`**: the links opened with the app, asked about one at a
  time in the order they came. Yes to an enroll link is
  `ServerConnections.quickConnect` with the token; a failure is shown and
  keeps no server. Yes to a preference link is `SelfDetails.take`.
- **`SelfDetails.take`**: stores the values under ATAK's keys and reads
  every detail again through the rules a launch reads them by
  (`ensureValidGroup`, the rate defaults), then saves and tells once. The
  loading moved out of `init` into `reload`, which `init` and `take` share.
- **The app**: `Info.plist` registers the `tak` scheme;
  `application(_:open:)` hands the URLs to `TakLinks`; a sheet over the map
  asks in 5.5's words, shows the enrollment's progress and what went
  wrong.
- **Tests** (10): `TakLinkTests` (5) for the reading, `TakLinksTests` (4)
  for the questions and what yes and no do, the enroll gate against the
  fake enrollment server, and `SelfDetailsTests` (1) for `take`.

#### Results (dev Mac, Apple M2, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 485 tests: 483 pass, 1 is skipped (it needs `MACTAK_NETWORK_TESTS=1`) and 1 fails, `MeshTests.testPresenceAdvertisesTheDirectTcpEndpoint`, which fails the same way on `origin/main` on this Mac, whose `lo0` carries a second address (`127.51.68.120`) |
| A/B: `take` sets the details without `loading` (before the review fixes below) | `testTakesALinksPreferences` fails: `("Cyan") is not equal to ("Pink")`, the first detail's save having written the old team back |
| A/B: `take` stores every key | it fails: `XCTAssertNil failed: "[]" - a key that isn't kept here is never written` |
| A probe app with macTAK's scenes and its own URL scheme | `application(_:open:)` gets the URL on a launch by it (before `applicationDidFinishLaunching`) and while running, and a sheet whose binding is already set when the window first shows is presented |
| `make lint` | passes (shellcheck, actionlint); markdownlint-cli2 0.24.2 on the changed documents: 0 issues |

#### Review fixes (replacement PR, 2026-12-07)

The contributor's branch is on an organisation's fork, so the owner's
review fixes came in a replacement PR, on top of their commit and `main`:

- **One split of a link's preferences:** `SelfDetails.sort` returns the
  kept and unused ones. `take`, `TakLinks` and the sheet's list each
  filtered with `keeps` before.
- **`reload`:** sets `loading`, reads the details and clears it with
  `defer`, for `init` and `take`; the flag was set and cleared by hand in
  both. A/B: `reload` without the flag fails 10 of `SelfDetailsTests`'s 13.
- **`TakLink` moved to `Servers/`,** next to `TakLinks`, and throws its own
  `TakLinkError`, not `ImportError`: a link isn't an import.
- **`Error.displayText`** (`ErrorText.swift`): the sheet shows a
  Foundation or Security error (an `NSError`) by its localized text, not
  the `Error Domain=… Code=…` dump; macTAK's own errors by their
  description, as before (`ErrorTextTests`). The Servers pane's Quick
  Connect sheet still shows `"\(error)"`; it can move to `displayText` in
  its own PR.
- **Nits:** the enrollment's three parts are read once; an empty key is
  still a key, as in 5.5's `generateUserRequest` (a test case covers it).

Not run by an agent: the app itself opening a link, and an enrollment by
link against a real TAK server.

#### Unlike 5.5

- 5.5 writes any key a preference link names. macTAK sets only the
  preferences it keeps, today the self details, and names the others as
  unused in the question; a link with none of them is refused. The app's
  own state (the server list, the mesh) lives in the same settings, so a
  link must not be able to write there.
- 5.5's `bestDeviceUID` check compares the parameter's name, so it never
  fires, and a link can set the uid. Here the uid is the device's and no
  preference.
- The preference question lists what the link sets. 5.5's doesn't.
- A link that can't be used says why. 5.5 drops an enroll link that lacks
  a part silently, and asks about a preference link that sets nothing.
- 5.5 logs the whole URI, token and all. Nothing here prints the token.
- The preferences 5.5 keeps that macTAK reads elsewhere (the Units
  settings' keys) are not set by a link yet.

## G3.3 — mesh networking (plan approved 2026-11-17)

Gap 3 (§Plan revision). Two PRs:

| PR | Branch | What |
|---|---|---|
| **a** (#191) | `g3/mesh-transport` | the shim's mesh calls; `CommoClient.startMesh`; two clients on one Mac over `lo0` with no server |
| **b** (#192) | `g3/mesh-pane` | the app's Mesh section, interface tracking, the Local Network permission |

What ATAK 5.5 does (read at the pin):

- **Defaults** (`CotService._addDefaultInputs`, `ChatManagerMapComponent`,
  `network_connections_preferences.xml`):
  - SA in and out on 239.2.3.1:6969
  - chat on 224.10.10.1:17012
  - unicast UDP and direct TCP in on 4242
  - multicast TTL 64, multicast loopback off, address reuse on
  - mesh on (`enableNonStreamingConnections`).
- **Interfaces:** one commo interface per network interface, by name
  (`CommsMapComponent.addInputsForMcastSet`).

Decided with the plan (owner, 2026-11-17): **mesh on by default**, as in
ATAK.

### G3.3a — the mesh transport (2026-11-17, branch `g3/mesh-transport`)

#### What changed

- **The shim** creates `Commo` with `MODE_NAME`, so interfaces are named
  as the system names them ("en0", "lo0"). By MAC address, the default,
  `lo0` can't be named at all: it has none. Streaming and enrollment take
  no interface address, so they don't change.
- **New shim calls:**
  - `mactak_commo_set_mesh_options` (TTL, loopback, address reuse)
  - `mactak_commo_add_inbound`, `mactak_commo_add_broadcast` (SA or chat)
    and `mactak_commo_add_tcp_inbound`
  - `mactak_commo_remove_mesh`.

  Each returns an id (`in:<if>:<port>`, `out:<if>:<group>:<port>`,
  `tcp:<port>`), and the status callbacks now carry that id for mesh
  interfaces. Before, they carried "" for anything not streaming. commo
  can report an interface before its add call returns, so the shim holds
  such statuses and replays them, in order, once the id is known.
- **Swift:**
  - `MeshConfig`, with `.atak` holding 5.5's defaults.
  - `NetworkInterfaces.meshCapable()`: the interfaces that are up,
    multicast-capable and IPv4. Not loopback, point-to-point, `utun`,
    `awdl` or `llw`.
  - `CommoClient.startMesh(_:interfaces:)`, `stopMesh()`,
    `addMeshInterface` and `removeMeshInterface`. Per interface: SA,
    chat and unicast UDP in; SA and chat out. TCP in, once.
- **Two commo patches** (`dev/g1/patches/commo/0007`, `0008`): traps 10
  and 11.
- **Tests** (`MeshTests`, on `lo0` with loopback on, off ATAK's ports so a
  real ATAK nearby neither hears nor disturbs them):
  - two clients see each other's SA on the SA group, with no server
  - a chat event goes out on the chat group and not the SA group
  - a send to one contact arrives over direct TCP
  - commo advertises `127.0.0.1:4242:tcp`
  - a client with no mesh, or on another SA port, hears nothing
  - a second `startMesh` is refused, and an interface comes and goes.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 37 tests pass: 2 core and 35 comms (8 new) |
| The gate leg | two `CommoClient`s on one Mac become contacts and get each other's SA over 239.2.3.1, with no server |
| A/B: SA inbound joins no group | the presence leg fails |
| A/B: no TCP inbound | the direct leg fails |
| A/B: without patch 0007 | every UDP listen socket fails ("Unable to create listening UDP socket"); every leg that needs to hear fails |
| A/B: without patch 0008 | removing `lo0` kills the test runner with SIGSEGV (`HWIFScanner::removeHWAddress`) |
| `make test-quic` | passes on the patched commo (G1's `QuicPeerTest` uses mesh interfaces on `lo0` too) |
| `make lint` | passes |

#### Found while building

- **commo writes the contact endpoint itself.** Every SA it sends gets
  a new `<contact endpoint>` (`datagramsocketmanagement.cpp`,
  `CoTMessage::endpointForType`):
  - on the mesh, `<source address>:4242:tcp`, with the port fixed at 4242
  - to a server, `*:-1:stcp`.

  What the event said is replaced, so `Presence` needs no mesh mode,
  and the address is right for each interface on a Mac with several.
  But peers only ever send direct messages to port 4242. A second client
  on one host takes another port and gets none (`MeshConfig.tcpPort`).
- **commo receives its own SA with loopback on.** A client hears its own
  multicast, and reports itself as a contact. ATAK keeps loopback off,
  and so will the app. The contacts list (G3.4) should still drop its
  own uid.
- **Multicast on `en0` from this Mac timed out** in a Python probe, while
  `lo0` worked. It was Local Network privacy: once the owner granted
  access, the probe worked (§G3.3b).

#### Traps

- **10 — commo's address reuse fails every bind on macOS.**
  `PlatformNet::socketSetAddrReuse` has branches for Windows and Linux.
  Anything else returns an error before `setsockopt`. With reuse on, as
  ATAK sets it, every UDP listen socket fails. Patch 0007 sets
  `SO_REUSEPORT` and `SO_REUSEADDR` on Apple. The BSD stacks need both
  for two sockets to bind one wildcard UDP port and each get the
  multicast, which is what `SO_REUSEADDR` alone does on Linux.
- **11 — removing the last interface on a network interface reads freed
  memory.** `removeBroadcastInterface` and `removeInboundInterface`
  (`datagramsocketmanagement.cpp`) delete the context, which is the
  interface, then pass `iface->addr` to `HWIFScanner::removeHWAddress`.
  Usually the freed memory still holds the pointer, so nothing shows.
  Here it crashed the second time the test removed `lo0`. Patch 0008
  passes the interface map's own copy of the address, which is freed
  only after.

### G3.3b — the Mesh section (2026-11-17, branch `g3/mesh-pane`)

#### What changed

- **`MeshNetwork`** (`MacTAKComms/Mesh`), the model under the section:
  - It runs the mesh on the app's one `CommoClient`. `ServerConnections`
    takes it as an optional dependency, hands it the client when commo
    starts, and forwards commo's events to it.
  - It is **on by default**, as in ATAK. Being on and the `MeshConfig`
    persist in the settings store.
  - It shows a status per interface (starting, up, down, or failed with
    the reason) and for direct TCP.
  - Changes queue one after another, so a refresh never interleaves with
    a restart.
- **`InterfaceWatcher`**: a `SCDynamicStore` watch on every interface's
  IPv4 state. Each change calls `MeshNetwork.refresh()`, which opens the
  mesh on interfaces that appeared (`NetworkInterfaces.meshCapable()`) and
  closes it on ones that went. SystemConfiguration only watches; no TAK
  traffic goes through it.
- **Direct TCP when the port is taken.** commo's `addTcpInboundInterface`
  doesn't fail when another process holds the port: it returns the
  interface and retries the bind, so `tcp:<port>` never comes up. The
  section shows direct messages as "waiting for the port" until it does.
- **The app:**
  - a Mesh section under Servers: an on/off switch, a row per interface,
    direct messages' port
  - a settings sheet for the SA and chat groups and ports, TCP and UDP
    ports, TTL and loopback, with ATAK's defaults a click away
  - `Info.plist` gains `NSLocalNetworkUsageDescription`
  - `--settings-suite NAME` keeps a copy's settings in another defaults
    suite, so a second copy on one Mac is a second client.
- **Tests** (`MeshNetworkTests`, plus one more `MeshTests` leg):
  - on by default, and the settings persist
  - it runs on its interfaces and follows them as they go and come back
  - turning it off closes everything, and an interface change while off
    opens nothing
  - an interface that can't open says why
  - a second client whose TCP port is taken still hears and is heard.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 42 tests pass: 2 core and 40 comms (5 new) |
| `make app` | the bundle builds; `check-bundle.py` and the license gate pass |
| The gate, in the app | two copies on `en0` see each other as contacts with no server (by hand, above) |
| `make lint` | passes |

**By hand, on the dev Mac (owner present, 2026-11-17):**

- **Local Network permission:** macOS asked for it twice, once for the
  terminal running the probe and once for macTAK. The owner allowed
  both. With it granted, the `en0` multicast probe that had timed out
  got its packet back at once. So the earlier timeout was the
  permission, not the network.
- **Two copies of the app on `en0`** (`--settings-suite mactak-mesh-1`
  and `-2`, loopback on in both, the second on TCP 4252): each copy's
  Mesh section showed `en0` up. Within a second of the second copy
  starting, each logged the other as a contact (`contact added:
  MACTAK-MESH-TEST-1` / `-2`, below). Copy 1 sent from `en0`'s address
  and listened on UDP 6969, 17012 and 4242 and TCP 4242.
- No ATAK device was on the LAN, so there is no check against ATAK
  itself yet.

`ServerConnections` logs each contact added or removed to the system log
(subsystem `io.github.matteskes.macTAK`, category `comms`) until G3.4
lists contacts in the app.

## G3.4 — SA (plan approved 2026-11-17)

Gaps 4 and 5 (§Plan revision) and decision 2's golden leg. Three PRs:

| PR | Branch | What |
|---|---|---|
| **a** (#196) | `g3/cot-model` | the CoT model in Swift (`MacTAKCot`); the kernel as its test oracle |
| **b** (#197) | `g3/sa-reporting` | `ReportingRate`, the self details, the location source |
| **c** (#198) | `g3/contacts-pane` | contacts and the My Details sheet |

What ATAK 5.5 does (read at the pin):

- **The self-SA** (`CotMapComponent.getSelfEvent`):
  - `how` is `m-g` with a location provider, `h-e` when placed by hand,
    and `h-g-i-g-o` otherwise.
  - The details, in order: `takv`, `contact`, `remarks`, `uid`,
    `precisionlocation`, `__group`, `status`, `track`.
  - `__group` comes from the kernel's `GroupDetailHandler`: `name`,
    `role`, and 5.5's `exrole`, `abbr` and `typeicon`.
- **`ReportingRate`**: two streams, reliable to servers and unreliable to
  the mesh, on a 1 s tick.
  - Dynamic (the default): 30 s and 180 s when stationary, and between
    20 s and 2 s when moving, linear between 1 and 30 mph.
  - Constant: 3 s and 15 s.
  - A report goes out at once on an altitude change over 50 m, a speed
    change over 7 mph, or a change to the callsign, team, role or
    remarks.
  - The stale time is the rate times 4 or 2, plus 15 s.

Decided with the plan (owner, 2026-11-17): **the device uid comes from
the hardware**, `MACTAK-<IOPlatformUUID>`, as ATAK's comes from the
device's serial or MAC address. It is kept apart from every settings
suite, so no import or settings copy carries it (G3.4b).

### G3.4a — the CoT model (2026-11-17, branch `g3/cot-model`)

#### What changed

- **`MacTAKCot`**, a new pure-Swift target with no commo, so its tests
  run in milliseconds:
  - `CotEvent`, `CotPoint` and `CotDetail` (an ordered tree), ported
    from the kernel's `com.atakmap.coremap.cot.event` classes.
  - **`CotEvent.parse`** follows the kernel's `CotContentHandler`:
    - uid and type are required, and so are a point's lat and lon.
    - hae, ce and le that are missing or NaN are 9999999.
    - A time that can't be read is now.
    - Only the first `<detail>` counts. Everything under it is kept,
      unknown elements included.
    - A leaf keeps its trimmed text.

    Unlike the kernel, a DOCTYPE refuses the whole event, as G1's parser
    did.
  - **`CotEvent.xml()`** writes the kernel's layout: the XML
    declaration, `'` quotes, `access='Undefined'`, and the point rounded
    to 7, 3 and 1 decimals. It escapes every value; the kernel leaves
    type and how alone.
  - **Typed views** of the SA details: `GroupDetail` (with
    `ensureValidGroup`: an unknown team reads as Pink), `PrecisionLocation`,
    `TakVersion` and `Track`.
  - **`SelfEvent`** ports `getSelfEvent` and replaces G3.1's `Presence`.
    `CommoClient` beacons it (still every 5 s with a 30 s stale, until
    G3.4b). `setPosition` became `setLocation(_:)`, which takes the
    source.

  `MacTAKComms` re-exports `MacTAKCot`.
- **The golden test** (decision 2). The fixtures are in
  `dev/g3/test/cot-golden`:
  - `parse/*.xml`: peer events. They cover ATAK 5.5's SA with extended
    roles, escaping, and unknown details including a second `<detail>`.
  - `self/*.properties`: self specs, one with no location, one from a
    provider and one placed by hand with an extended role.
  - `expected/*.xml`: what each one must write.

  Two legs check the same files:
  - **The Swift leg** (`MacTAKCotTests.GoldenTests`, in `make test-app`)
    holds the port to them.
  - **The kernel's leg** (`dev/g3/test/CotOracle.java`, `make
    test-cot-golden`) holds the kernel's own `CotEvent` to them. It runs
    as a source set added to takkernel's `:shared` by an init script
    (`cot-oracle.gradle`), on `:shared`'s test classpath. CI runs it as
    its own step in the `jvm-tests` job, after the kernel's unit tests.

  Both legs compare in one canonical form: attributes sorted, `<point>`
  numbers to 7 decimals, and empty text the same as none. The kernel keeps
  attributes in a `HashMap`, so byte equality was never on offer.
  `MACTAK_COT_GOLDEN_WRITE=1 swift test --filter GoldenTests` rewrites
  the expected files from the port. The kernel's leg must then pass on
  them unchanged.
  - **The self specs:** precisionlocation and `how` come from app code
    (`PrecisionLocationHandler`, `getSelfEvent`), which isn't in the
    kernel. For those, the oracle restates ATAK's rules. The rest of
    each event is the kernel's own work: the event, point and detail
    classes, and `GroupDetailHandler.toCotDetail` for `__group`.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 58 tests pass: 13 CoT (new), 2 core and 43 comms |
| `make test-cot-golden` | the kernel writes all 6 fixtures as expected |
| A/B | `role='Medic'` → `'Medics'` in one expected file fails both legs (the kernel's: "FAIL: 1 of 6"; Swift's: `testSelfEventsAreWhatTheKernelBuilds`) |
| `make app` | the bundle builds; `check-bundle.py` and the license gate pass |
| `make lint` | passes |

#### Traps

- **12 — android-port's XML pull parser is a stub, and the kernel's parse
  swallows it.** On `:shared`'s test classpath, the android-port
  substitute comes before kxml2. Its
  `org.xmlpull.v1.XmlPullParserFactory.newInstance` throws "Stub!".
  `CotContentHandler.parseXML` catches every `Throwable`, logs it and
  returns an empty event, so `CotEvent.parse` "succeeds". The first sign
  was an NPE in `toString` (no time). `cot-oracle.gradle` puts kxml2
  first and fails if it isn't on the classpath. This is G55 trap 6's
  shape (android-port shadowing real classes) in a new package.

### G3.4b — ReportingRate, the self details, the location (2026-11-17, branch `g3/sa-reporting`)

#### What changed

- **`ReportingRate`** (`MacTAKComms/SA`) ports ATAK 5.5's class. It is a
  value with a `tick(now:altitude:speed:)` that returns the reports due,
  so tests drive it without a clock. Upstream's constants and quirks are
  kept:
  - Dynamic pads both streams' stale with the reliable multiplier (2).
  - An ASAP before any report records stale 0, so the next tick reports
    again.
  - The stale buffer only matters when the rate grows past the last
    stale.
- **Two streams.** `mactak_commo_broadcast` takes a send method (commo's
  `CoTSendMethod`), and `CommoClient.broadcast(_:via:)` a `SendRoute`. As
  ATAK's `CotDispatcher` does, reliable goes to `.server`
  (`SEND_TAK_SERVER`) and unreliable to `.mesh` (`SEND_POINT_TO_POINT`).
- **`CommoClient.startReporting(_:)`** replaces G3.1's fixed beacon:
  - A 1 s tick asks `ReportingRate`.
  - An interface coming up asks for a report at once.
  - `updateSelf` reports at once when the identity changes: callsign,
    unit type, `__group` or remarks. These are ATAK's monitored
    preferences.

  Tests that need a fast beacon use `.every(seconds: 1)` (Constant).
- **`SelfDetails`** persists under ATAK's own preference keys, as
  strings:
  - `locationCallsign`, `locationTeam` (`ensureValidGroup` on load),
    `atakRoleType`, `customRole`, `customRoleAbbreviation`,
    `customRoleUseTypeIcon`, `locationUnitType`, `userRemarks`
  - the strategy and the eight rate keys. A negative or non-numeric rate
    falls back to the default, as in ATAK.

  G3.2d's `mactak.callsign` carries over once. A data package or profile
  `locationCallsign` lands here.
- **`DeviceUID`** (owner's choice): `MACTAK-<IOPlatformUUID>`.
  - It is kept in `~/Library/Application Support/macTAK/device-uid`,
    outside every settings suite. A random UUID is the fallback if IOKit
    won't say.
  - `--settings-suite NAME` appends `-NAME`, and the suffix isn't kept.
  - G3.2d's random `mactak.uid` setting is dropped, so each install's uid
    changes once.
- **The location.**
  - `LocationMode` picks the source:
    - device: CoreLocation only
    - manual: the placed position only
    - both (the default): CoreLocation while it has a fix, else the
      placed position.

    A still Mac may get one fix and no more, so a fix counts until
    CoreLocation fails or is denied, not until it ages. This narrows the
    plan's "while it is fresh".
  - A fix's HAE comes from `ellipsoidalAltitude`: CoT altitude is HAE,
    and `CLLocation.altitude` is MSL. Invalid accuracies are unknown.
  - `how` and `precisionlocation` follow the source (G3.4a's
    `SelfEvent`).
  - `Info.plist` gains `NSLocationUsageDescription` and
    `NSLocationWhenInUseUsageDescription`.
- **`SelfReporter`** joins the details, the location and the battery
  (IOPowerSources, 100 on a Mac with none, once a minute). It pushes them
  to the client in order: each update waits for the previous one.
  `ServerConnections` takes it (`me:`) and gets its uid and callsign from
  it. The app builds it with a `LocationService`; the UI to edit it is
  G3.4c.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 82 tests pass: 13 CoT, 2 core and 67 comms (24 new: `ReportingRateTests` 10, `SelfDetailsTests` 12, `SelfReportingTests` 2) |
| `make test-cot-golden` | the kernel writes all 7 fixtures as expected (a placed position with altitude added) |
| A/B, the routes | every route sent as `SEND_ANY`: the routing test fails ("B gets the server broadcast happened") |
| A/B, at once | no ASAP on an identity change: the team change misses its 5 s (Dynamic's next mesh report is 30 s away) |
| `make test-app-bundle` | passes |
| `make lint` | passes |

The app's CoreLocation prompt and a placed position seen by a peer are
checked by hand with the owner in G3.4c, with the sheet that sets them.

### G3.4c — contacts and My Details (2026-11-17, branch `g3/contacts-pane`)

#### What changed

- **`ContactStore`** (`MacTAKComms/Contacts`) keeps everyone the client
  hears, on a server or the mesh.
  - A contact is an atom (`a-…`) event with a `<contact endpoint>`, as
    ATAK's `ContactListDetailHandler` takes it. A dropped marker has a
    callsign but no endpoint, so it isn't one. The client's own uid is
    dropped.
  - Each `Contact` keeps its team, role and custom role, point, `how`,
    `precisionlocation`, takv, track and battery. It also keeps how it
    was heard (`.mesh` or `.server(id)`, matched by commo's endpoint id).
  - Stale and removal follow ATAK 5.5 (`MarkerImporter`,
    `CotMarkerRefresher`), timed by this Mac's clock from when the SA
    arrived:
    - a contact goes stale 1.5 × (stale − start) after its last SA
      (`autoStaleDuration`), and is listed greyed
    - it is removed 5 minutes after it went stale
      (`expireStaleItemsTime`), or when commo reports the contact gone.
  - `ServerConnections` feeds it commo's CoT and expires it every 5 s.
    This replaces G3.3b's `os_log` of contacts.
- **The Contacts section** of the sidebar:
  - "me" first: callsign, role, where the self-SA says this Mac is, and
    the My Details button
  - then a row per contact: team colour, callsign, role, how long ago,
    greyed when stale
  - a popover per contact: team, role and custom role, position, source,
    track, battery, how it was heard, the client and the uid.
- **My Details** (`MyDetailsView.swift`) edits a draft and applies it on
  Save:
  - callsign, team (ATAK's 14 teams), role (the kernel's `RolesManager`
    defaults), custom role and abbreviation, the type-icon flag, unit
    type, remarks
  - the location source and a placed position
  - the reporting strategy and its rates.

  The unit type is a CoT type text field. ATAK picks it from the whole
  2525 type tree (`CoTSelector`), which comes with G3.7's symbols, so a
  short list would have been invented.
- **`TypedPosition.parse`** reads a position as people type it:
  - `lat, lon`, `lat lon` or `lat, lon, hae`
  - N/S/E/W and degree signs
  - any dash or minus character (trap 13).

  If the field can't be read, the sheet quotes it, with the codes of any
  non-ASCII characters. MGRS and the other formats are G3.6's.
- Positions show as decimal degrees until G3.6.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 90 tests pass: 13 CoT, 2 core and 75 comms (8 new: `ContactStoreTests` 6, `TypedPositionTests` 2) |
| `ContactStoreTests.testTwoClientsOnAServerListEachOther` | two `ServerConnections` on `fake-cot-server.py` list each other with team and role, heard via the server |
| `make app` | the bundle builds; `check-bundle.py` and the license gate pass |
| `make lint` | passes |

**By hand, on the dev Mac (owner present, 2026-11-17).** Two copies ran
from `build/MacTAK.app` (`--settings-suite mactak-mesh-1` and `-2`,
loopback on, the second on TCP 4252), with copy 2 set to Red and Medic:

- **The contacts list:** copy 1 listed MAC-COPY-2 with a red dot and
  "Medic", heard seconds before.
- **CoreLocation:** macOS asked for location permission.
- **A detail change at once:** copy 2's team set to Green in My Details
  turned its dot green in copy 1 right away. Dynamic's next mesh report
  was 30 s off.
- **A placed position:** after trap 13's fix, copy 1's
  `51.5007, -0.1246` saved, and copy 2's popover for MAC-COPY-1 showed
  it.

The device uid file holds `MACTAK-<IOPlatformUUID>`.

#### Traps

- **13 — a minus typed into the sheet may not reach it as `-`.** Placing
  a position failed twice by hand while the parser's tests passed on the
  same text:
  - first with separate latitude and longitude fields, which couldn't
    take the pair the owner was asked to type
  - then with one field that read "lat, lon", but only ASCII
    hyphen-minus.

  The next build read every dash and minus character (U+2010–2015,
  U+2212, U+FE63, U+FF0D) and a no-break space, and it worked. Nothing
  else about the parsing changed between the second and third tries, so
  a substituted character is the likely cause. The owner's account has
  macOS's smart dashes at their default, on. The character itself was
  never seen: the warning that would have shown it shipped with the
  fix. Text that people type in this app should be read with that
  substitution in mind.

## G3.5 — GeoChat (plan approved 2026-11-17)

Gap 6 (§Plan revision). Three PRs, then a docs PR:

| PR | Branch | What |
|---|---|---|
| **a** (#200) | `g3/chat-model` | the chat and receipt events in `MacTAKCot`; chat fixtures in the golden test |
| **b** (#201) | `g3/chat-service` | rooms, sending, receiving, receipts; history and user groups in SQLite |
| **c** (#202) | `g3/chat-pane` | the sidebar's Chat section and the Chat window |

What ATAK 5.5 does (read at the pin, `atak/.../android/chat`):

- **A message** is a `b-t-f` event (`GeoChatService.bundleToCot` and
  `addSendDetails`):
  - uid `GeoChat.<sender>.<room>.<messageId>`, how `h-g-i-g-o`, stale a
    day later, at the self position (0,0 when hidden)
  - `__chat` with the room (`id`, `chatroom`), `messageId`,
    `senderCallsign`, `parent` and `groupOwner`; a `chatgrp` child lists
    the sender (`uid0`) and the destinations; a user group adds its
    members as a `hierarchy`
  - a `p-p` link to the sender, `__serverdestination`, and `remarks`
    with the text (`to` only in a one-to-one).
- **Rooms.** All Chat Rooms is a broadcast (its old name, All Streaming,
  is still read). One-to-one, team, role and user-made rooms go point to
  point to each member. A team room has a member for each contact in the
  team and the parent `TeamGroups`. A role room has one for each contact
  with the role (no Team Member room). Only your own team's and role's
  rooms take messages (`setUnmodifiable`).
- **Receipts** are `b-t-f-d` (delivered) and `b-t-f-r` (read), with
  `__chatreceipt` in place of `__chat`, the message id as the event uid,
  and sender and receiver swapped. 5.5 sends them **only in one-to-one
  chats**: delivered on arrival, read when the line is shown. A status
  only replaces a lower one, in `ChatLine.Status`'s order. `b-t-f-p`
  (pending) is in that enum but 5.5 never sends it.

Decided with the plan (owner, 2026-11-17):

1. History and user groups persist in **SQLite**, as `ChatDatabase`
   does: system `libsqlite3`, in Application Support, one file per
   settings suite.
2. Conversations show in a **Chat window** laid out like Messages; the
   sidebar gets a Chat section with unread counts.
3. Receipts **match 5.5 exactly**: delivered and read in one-to-one
   chats only; pending is read and shown, never sent.

Left out: TADIL-J, plugin connectors, attachments, canned replies, and
the access, caveat and releasability preferences (`Undefined`).

### G3.5a — the chat events (2026-11-17, branch `g3/chat-model`)

#### What changed

- **Sending** (`ChatEvent.swift`):
  - `OutgoingChat` builds a message event and `ChatReceipt` a delivered
    or read receipt, both through one port of `addSendDetails`. What 5.5
    reads from the map, the contacts and the preferences comes in as
    values: `ChatSender` is this client (uid, callsign, type, position,
    address), and the service (G3.5b) supplies the room's members,
    parent and hierarchy.
  - `ChatStatus` keeps `ChatLine.Status`'s order, and `takes(_:)` is its
    forward-only rule.
  - `ChatHierarchy` is a user group's member tree (`Contacts.buildPaths`,
    `ChatMessageParser.getPaths`).
- **Receiving** (`ReceivedChat.swift`) ports `ChatMessageParser` as far
  as the event alone goes:
  - CHAT3 (with a `chatgrp`) and the older GeoChat. In GeoChat the room
    and the sender are named by callsign, which the contacts resolve in
    G3.5b.
  - The sender's uid comes from WinTAK's `sourceID`, else from `remarks`
    `source`, else from the event uid. The room falls back to the event
    uid, and the destinations fall back to `__serverdestination`.
  - A receipt's message is the event's uid.
  - `isLegacyGroupCandidate` is 5.5's legacy-group test, short of the
    contact lookup.
- **Golden fixtures**: 11 ATAK-shaped chat events in
  `dev/g3/test/cot-golden/parse`, written by hand from `addSendDetails`.
  There is one for each room kind, plus a user group with its hierarchy,
  escaped text, delivered and read receipts, a pending receipt from a
  peer, an ATAK one-to-one and an old GeoChat event. The kernel's leg
  round-trips them like the SA fixtures. `ChatTests` holds the builders
  to them, so what this client sends is ATAK's form, not just
  self-consistent.

#### Found while building

- **`pending` outranks `read`.** `ChatLine.Status` is `NONE, DELIVERED,
  READ, PENDING`, and `GeoChatService.onCotEvent` drops a receipt whose
  ordinal isn't higher. A pending receipt after a read one is therefore
  taken. That's an upstream quirk, kept (decision 3), and pinned in
  `testStatusOnlyMovesUpIn55sOrderPendingLast`.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `swift test --filter MacTAKCotTests` | 31 tests pass: 18 chat (new), 11 model and 2 golden |
| `make test-cot-golden` | the kernel writes all 18 fixtures as expected (11 new) |
| A/B | numbering `chatgrp` from `uid1` fails 8 of the 18 chat tests |
| `swift build` | every product builds |

### G3.5b — rooms, sending, receipts, history (2026-11-17, branch `g3/chat-service`)

#### What changed

- **`ChatStore`** (`MacTAKComms/Chat`) keeps the history and user groups
  in SQLite through the system's `libsqlite3`. It uses `ChatDatabase`'s
  table and column names where they carry over, and adds `outgoing` and
  `seen`. The app opens `Application Support/macTAK/chat.sqlite`, or
  `chat-<suite>.sqlite` for a `--settings-suite` copy. Deleting a group
  deletes its history, as `ChatDatabase.removeGroup` does.
- **`ChatService`** ports `GeoChatService` and the sending half of
  `ChatManagerMapComponent`:
  - **Rooms** (`ChatConversation`) come from the contacts:
    - All Chat Rooms
    - a room for each of the 14 teams
    - a room for each role but Team Member, hidden while empty
    - the user groups
    - a one-to-one for each contact, and for each past conversation with
      a contact that has gone.

    Only your own team's and role's rooms take messages.
  - **Sending:** All Chat Rooms is broadcast (`SendRoute.any`). Any other
    room is sent to each member's uid through commo, and a user group
    carries its hierarchy. The line is kept even when no member is there.
  - **Receiving** does the contact lookups G3.5a left out:
    - an old GeoChat event is resolved by callsign
    - a room equal to this client's uid is a one-to-one, filed under the
      sender
    - a hierarchy updates the user groups. A group made here never
      changes; the owner replaces a group's members, anyone else adds to
      them
    - a legacy group is made from the `chatgrp`
    - `deleteChild` removes the group.
  - **Receipts:** a one-to-one from a known contact is answered with
    delivered, and with read when `markSeen` shows it. Read is sent once.
    An incoming receipt moves the status up only.
  - Sends go out in order on one task. A failure is shown in
    `lastError`, not thrown.
- **`ServerConnections`** takes an optional `ChatStore`. With one, every
  CoT event also goes to its `ChatService`, which sends through the same
  `CommoClient`. A change to the self details refreshes the rooms.
  `SelfReporter.chatIdentity` names the sender: the uid, callsign, unit
  type and self position, plus this Mac's address
  (`NetworkInterfaces.primaryIPv4`).

#### Unlike 5.5 (decided while building)

- **A sender with no SA gets no receipt.** 5.5 makes a contact from the
  packet's source address. commo doesn't pass that address on, and
  `CommoClient.send` reaches only contacts commo knows.
- **A message heard twice is kept once**, for example over a server and
  the mesh.
- **TADIL-J messages are dropped** (out of scope).
- **A group-delete notice isn't kept as a line.** Its "Deleted group: …"
  would otherwise open a stray Groups room.
- **An old GeoChat room named by this client's callsign is a one-to-one.**
  5.5 looks the callsign up in its contacts, which this client isn't in.
  It would then file the message under a room named by the callsign.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | passes; `MacTAKCommsTests` 99 tests, 24 new: 16 `ChatServiceTests`, 5 `ChatStoreTests`, 3 `ChatCommsTests` |
| the G3.5 gate legs (`ChatCommsTests`) | over `fake-cot-server.py`: All Chat Rooms, a team, a role and a user group each reach their members, with no receipts; a one-to-one comes back delivered, then read. On the mesh (lo0): All Chat Rooms on the chat group, and a one-to-one over direct TCP |
| A/B | sending a delivered receipt in every room fails 6 assertions in `ChatServiceTests` and 12 in the server's room leg |
| `make app` | the bundle builds; `check-bundle.py` and the license gate pass |

### G3.5c — the Chat window (2026-11-17, branch `g3/chat-pane`)

#### What changed

- **The sidebar's Chat section** (`ChatView.swift`) lists All Chat Rooms
  and the rooms with messages, newest first, with unread counts. A row,
  or "Open Chat…", opens the Chat window on that room.
- **The Chat window** is a second `Window` scene (`id: "chat"`), laid out
  like Messages (decision 2):
  - Rooms, grouped as All Chat Rooms, Teams, Roles, Groups and Direct.
    The Groups header's + opens a New Group sheet (a name and contacts),
    and a group's context menu deletes it.
  - The conversation: bubbles with the sender in rooms and the time
    under each. This client's own one-to-one lines show "sent",
    "delivered", "read" or "pending".
  - The composer. Return sends, and so does ⌘Return. In another team's
    or role's room it gives way to a note saying who can write there.
- **Read receipts follow what is seen.** A room's lines are marked seen
  only while the Chat window is key and that room is open. In a
  one-to-one, that is when the read receipt goes out.
- `ChatSelection` holds the open room. The app shares it between the
  sidebar and the window.

#### Checked by hand (owner present, 2026-11-17)

On one Mac, only the copy holding TCP 4242 takes direct mesh sends, and
every peer sends a one-to-one there (MeshTests). So the check ran through
`fake-cot-server.py` on 127.0.0.1:8087 with the mesh off. Two copies ran
from `build/MacTAK.app` (`--settings-suite mactak-chat-1` and `-2`). Copy
2 was set to Red and Medic. Each leg was confirmed in the server's log
and in both copies' `chat-*.sqlite`:

1. **All Chat Rooms**, both ways.
2. **One-to-one**, both ways: delivered, then read once the other
   copy's Chat window showed it.
3. **Team rooms:** copy 1's Cyan room was writable. Its Red room showed
   "Only the Red team can write here" (the owner's report).
4. **The Medic room**, with both copies medics: a message from copy 2
   reached copy 1.
5. **User groups:**
   - A group made on copy 2 reached copy 1.
   - Copy 1, a member, deleting it removed only copy 1's own copy, as in
     5.5: `ContactPresenceDropdown.deleteGroups` notifies only when
     `isUserCreated()`.
   - Copy 2, the owner, deleting it sent `deleteChild`, and it left both
     copies.
   - A group made on copy 1 reached copy 2, and copy 1's delete removed
     it from both.
6. **History:** both copies quit and relaunched with their All Chat Rooms
   and one-to-one lines.

## G3.6 — coordinates (plan approved 2026-11-17)

Gap 7 (§Plan revision). Two PRs, then a docs PR:

| PR | Branch | What |
|---|---|---|
| **a** (#206) | `g3/coord-model` | MGRS, UTM, DD, DM and DMS, the geoid and altitude in `MacTAKCot`; the coordinate golden test |
| **b** (#207) | `g3/coord-pane` | the Units settings, positions in every format in the app, typed positions in any format, the self readout over the map |

What ATAK 5.5 does (read at the pin):

- **`CoordinateFormat`** (app): MGRS (0, the default), DD, DM, DMS, ADDR
  and UTM, under the `coord_display_pref` key. An unknown name reads as
  MGRS.
- **`CoordinateFormatUtilities`** (app) writes and reads each format. It
  puts N/S and E/W in place of signs and a left-to-right mark (U+200E)
  before each space, and rounds HALF_UP with `DecimalFormat`. Its parsing
  is the reverse; it returns null for some bad input and throws for the
  rest. It uses only kernel classes.
- **`MGRSPoint`** and **`UTMPoint`** (kernel, pure Java) cover WGS84
  between 80°S and 84°N, with no UPS. Norway's 32V and Svalbard's
  31X–37X zones are special-cased.
- **Altitude** (`UnitPreferences`): `alt_display_pref` is MSL (the
  default) or HAE, and `alt_unit_pref` is feet (the default) or metres.
  The strings come from `EGM96.formatMSL` and `formatHAE`, through
  `SpanUtilities.format`.
- **The geoid.** `EGM96.getOffset` calls
  `ElevationManager_getGeoidHeight`. 5.5 configures no `egm96-file`, so it
  always falls through to the WMM grid compiled into the engine
  (`formats/wmm/EGM9615.h`: 721 × 1441 floats at 15′), interpolated
  bilinearly by `MAG_GetGeoidHeight`. The WMM code is public domain.
- **The self readout** (`SelfCoordOverlayUpdater`) shows the location
  source, the callsign, the position in the chosen format, the altitude,
  heading, speed and accuracy. A tap does what `self_coord_action` says:
  pan to self (the default) or cycle the format DD → DM → DMS → UTM →
  MGRS.

Decided with the plan (owner, 2026-11-17):

1. **The geoid grid is committed**, as `app/Resources/egm96-15.grid`: 4.2
   MB of float32s, written from the engine's own `EGM9615.h`. CI checks
   that it still matches the pin. App builds then need no ATAK source.
2. **The self readout goes over the map in G3.6**, not with G3.7's self
   marker.

Left out: ADDR, which needs a geocoder; AGL (`alt_display_agl`, off by
default), which needs elevation data; and the north reference for the
readout's heading (true only until there is a magnetic model).

### G3.6a — coordinates in `MacTAKCot` (2026-11-17, branch `g3/coord-model`)

#### What changed

- **`MacTAKCot/Coordinates`**, ported from 5.5 at the pin:
  - `UTMPoint` and `MGRSPoint`, from the kernel's classes. The USGS
    series are copied term by term, because floating point isn't
    associative and the strings floor to the metre.
  - `CoordinateFormat`, and `Coordinates.format` and `Coordinates.parse`
    from `CoordinateFormatUtilities`: the long and short strings, and
    convert for each format, with 5.5's error messages.
  - `Geoid`: `MAG_GetGeoidHeight` line for line, over the committed grid.
  - `Altitude`: MSL or HAE, in feet or metres, with 5.5's strings.
  - `JavaNumber`: the Java rules the strings depend on.
    - `DecimalFormat` rounds the double's exact value HALF_UP, so 1.005
      is 1.00. A negative value that rounds to zero keeps its sign
      ("-0.00").
    - `Math.round` takes halves up, so −2.5 is −2, where Swift's
      `.toNearestOrAwayFromZero` gives −3.
    - `Double.parseDouble` takes "2d" and "Infinity", but not "inf".
    - The `(int)` cast never traps.
- **The coordinate golden test**, `dev/g3/test/coord-golden`. Fixtures:
  - points: 5.5's own test points, every quadrant, Norway and Svalbard,
    the band edges and beyond, the poles, the antimeridian, ±0, and
    rounding edges
  - typed text: each format, good and bad
  - altitudes
  - extra geoid points: the grid's edges, NaN, off the earth.

  Two oracles write the expected files, both at the pin
  (`make test-coord-golden`, CI's `jvm-tests` job):
  - `CoordOracle.java` compiles **5.5's own** `CoordinateFormat` and
    `CoordinateFormatUtilities` (the app's, from `src/`) against the
    kernel jars. The job's sparse checkout gains that one app folder.
    Locally, the script reads the files from `src/`'s git objects.
  - `geoid-oracle.cpp` is built from the engine's `formats/wmm`
    unchanged. It writes the grid, which must equal the committed file,
    and the heights at the fixture points.

  `CoordinateTests` (`make test-app`) holds the Swift port to every
  expected file. Strings must match exactly; positions and heights must
  agree to 1e-9 (relative above 1).

#### What 5.5 does that the port keeps

- The poles have no UPS: 90°N writes `31X EV 00000 97964`. Reading UTM
  back at 90°S gives a latitude near −8 × 10³³.
- Minutes and seconds round up to 60, so 72.4999595°N writes DMS short
  as `29' 60"`.
- Typed DD, DM and DMS read only 5.5's own spacing.
  `N 38.89770° W 77.03650°`, typed with plain spaces, is null. Only the
  form with left-to-right marks, or plain signed numbers, reads.
- A bad band or square letter in MGRS reads as a position, not an
  error: `18IUJ12345678` reads as 86°S.
- An unknown or out-of-range altitude shows "-- ft MSL", even with
  metres set.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

- `make test-coord-golden`: 4 expected files from 5.5's formatter, plus
  the grid and 50 geoid heights from the engine's code, all PASS.
- `swift test --filter MacTAKCotTests`: 40 tests, including
  `CoordinateTests`' 9, all PASS on the first run. Every string matched
  5.5's, the pole and rounding quirks included.
- A/B: making the port round only digits above 5 (not HALF_UP) failed
  18 of 5.5's strings. Restored, they pass.

### G3.6b — coordinates in the app (2026-11-17, branch `g3/coord-pane`)

Decided while building (owner, 2026-11-17): **typed positions read
exactly as 5.5 reads them** (`Coordinates.parse`). Only text in 5.5's
own spacing, or plain signed numbers, reads; making entry more forgiving
can come later. The only thing undone first is macOS's own text
substitution: a smart dash or typographic minus is a minus (trap 13).

#### What changed

- **`UnitPreferences`** (MacTAKComms) keeps the choices under 5.5's keys:
  `coord_display_pref`, `alt_display_pref`, `alt_unit_pref`,
  `speed_unit_pref` and `self_coord_action`. The defaults are 5.5's:
  MGRS, MSL, feet, MPH, pan to self. A value ATAK would have written (a
  data package's or device profile's) reads back. The geoid comes from
  the bundle (`app/bundle.sh` stages `egm96-15.grid`). Without it, MSL
  shows unknown rather than passing HAE off as MSL.
- **The Settings window** (⌘,) has a Units pane: coordinate format (with
  an example), altitude reference and units, speed units, and what a
  click on the self readout does. ADDR isn't offered.
- **Contacts:** the Me row, a contact's position, and a new Altitude row
  follow the settings.
- **My Details:** a placed position is typed in a chosen format (the
  display format by default), and its altitude in the chosen reference
  and units. A field left as shown keeps the placed point as it was,
  since MGRS and UTM floor to the metre. A change of format rewrites
  what's typed. 5.5's own error messages show.
- **The self readout** sits in the map's lower right, as 5.5's
  `SelfCoordOverlayUpdater` lays it out:
  - the source, green for CoreLocation, or "NO GPS" in red for a placed
    position
  - the callsign (cut at 40 characters)
  - the position (MGRS as `getFormattedString`)
  - altitude and heading (AngleUtilities' bearing, then T)
  - speed and accuracy.

  With no location at all, only NO GPS shows. A click pans to self (the
  default) or cycles the format DD → DM → DMS → UTM → MGRS.
- **`EngineBridge.panTo(lat, lon)`** (Java and Swift) queues
  `CameraController.Programmatic.panTo` (animated) on the render thread.
  It is the map's first programmatic camera call.
- `SelfReporter` publishes the self track, for the readout.
- The oracle gains AngleUtilities' headings (`headings.tsv`).
  `Motion.heading` must match them, plus the T.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

- `make test-coord-golden` PASS, with headings added.
- `UnitPreferencesTests`: 7 tests, and `CoordinateTests`: 11 tests, all
  PASS.
- `make app` PASS: the grid is in `Contents/Resources`, and
  `check-bundle.py` and the license check pass.

#### To check by hand (owner present)

1. **Settings › Units:** every coordinate format shows its example. The
   choices survive a relaunch.
2. **The readout:**
   - It shows NO GPS with no location.
   - With CoreLocation or a placed position, it shows the position in
     each format.
   - A click pans the map to the position.
   - With "Changes the coordinate format" set, a click steps DD → DM →
     DMS → UTM → MGRS.
3. **My Details:** place yourself by MGRS (e.g. `10S EG 53376 83302`,
   the Ferry Building), with an altitude in ft MSL. The Me row and the
   readout show it, and reopening the sheet shows the same text.
4. **Contacts:** a second copy's position and altitude follow the Units
   settings.

Two things to know first:

- **Test inside San Francisco.** The bundle's only basemap is
  `sf-naip-2024.tif`. A pan to anywhere else (DC, say) works, but the
  map shows black because there's nothing to draw there.
- **Two copies on one Mac need loopback.** In each copy's Mesh
  settings, turn on "Hear this Mac's own multicast" and click **Save**:
  the sheet keeps nothing without Save. The second copy can't hold TCP
  4242 (its Direct messages waits for the port) unless it is moved, to
  4252 say. SA doesn't need it.

**By hand, on the dev Mac (owner present, 2026-11-17):**

- **Settings › Units** (1): each picker takes effect at once. The
  choices are saved under 5.5's keys (`coord_display_pref = UTM`,
  `alt_display_pref = HAE` read back from the suite). A relaunch wasn't
  run for this leg; the copies were relaunched earlier in the session.
- **The readout** (2): NO GPS with no location, the position with a
  placed one, and a click pans to it. The first try looked like a
  black-screen bug: the point was in DC, outside the imagery. With
  "Tapping my coordinates" set to "Changes the coordinate format", each
  click steps to the next format.
- **My Details** (3): the Me row and the readout show the typed MGRS
  and its altitude, and the sheet reopens with the same text. That
  holds only after a fix found here: the Me row showed the position
  without the altitude. It now adds the altitude, when known, in the
  chosen reference and units, on up to two lines.
- **Contacts** (4): two copies (default suite and `--settings-suite
  mactak-coord-2`), mesh with loopback on. Each lists the other, and
  the other's position and Altitude row follow every change in Settings
  › Units: format, MSL/HAE and ft/m.

### G3.6c — ADDR, address lookup (2026-11-20, branch `g3/addr`)

Decided (owner, 2026-11-20):

- The geocoders: Apple's (MapKit) as the default, the counterpart of
  5.5's "Native Android Geocoder", plus Nominatim servers imported from
  ATAK's `<NominatimProperties>` files, with a picker.
- The scope: address entry, and the `<__address>` detail.

#### What 5.5 does (read at the pin)

- **ADDR as a display format is DD.** `CoordinateFormatUtilities` formats
  ADDRESS exactly as DD, so readouts never show an address.
- **Address entry** (`AddrPane`, the coordinate dialog's ADDR tab):
  - Typed text is looked up within the map's view first, then anywhere.
  - With no text and a point, it looks up the point's address when the
    pane opens.
  - It records `address_text`, `address_geocoder` and
    `address_lookuptime` with the point.
- **`<__address text geocoder time>`** (`AddressDetailHandler`):
  - Sent with a map item whose address was looked up for where it still
    is (`locationHash`, five decimal places).
  - Read into the item's metadata.
  - Only point markers get one (`GenericPointDetailsView`). The self SA
    doesn't: `getSelfEvent` builds its details by hand.
- **Geocoders** (`GeocodeManager`):
  - Android's own comes first and can't be removed.
  - Nominatim servers are read from `tools/address/*.xml`
    (`<NominatimProperties><entry name url serviceKey/>`, the url as the
    uid).
  - The choice is kept under `selected_geocoder_uid`.
  - `GeocoderNominatim` builds the requests: `reverse?format=json[&key]
    &accept-language&addressdetails=1&lat&lon`, and `search?…&limit
    &q&viewbox=W,N,E,S&bounded=1`, then `bounded=0` if that found
    nothing.
  - It keeps `display_name` less its last part (the country).

#### What changed

- **`AddressDetail`** (MacTAKCot): `<__address>`, read and written as
  5.5 does, with `locationHash`.
- **Received:** `Contact.address` and `CotMarker.address`. A contact's
  popover shows it.
- **Geocoding** (`MacTAKComms/Geocoding`):
  - `AppleGeocoder`: MapKit's `MKGeocodingRequest` and
    `MKReverseGeocodingRequest`, available from macOS 26. The address is
    the full address on one line, without the country.
  - `NominatimGeocoder`: 5.5's requests and reading of the reply, and
    the import of `<NominatimProperties>` files. It uses URLSession, not
    commo's curl: a geocoder isn't a TAK server, and 5.5 allows plain
    http.
  - `GeocoderRegistry`: the selection under `selected_geocoder_uid`, and
    the imported servers in the settings store.
- **The placed position's address:** `SelfReporter.place(_:address:)`
  keeps the address with the position it was looked up for (persisted).
  `addressOfPlaced` returns it only while the position hasn't moved
  (`locationHash`).
- **The app:**
  - Units offers ADDR, shown as DD.
  - My Details' ADDR mode:
    - Type an address and Find it.
    - Switching to ADDR looks up the placed position's address, as 5.5's
      pane does when it opens.
    - The caption names the geocoder that receives the query.
    - Saving a new placed position that this client now reports pans
      the map to it, so a place found far away is on screen (found in
      the owner's hand check: the marker moved, the map didn't).
  - Settings has an Address Lookup pane: the picker, the imported
    servers, and Import Geocoder File….
- **Tests:**
  - `AddressDetailTests` (3).
  - `GeocodingTests` (9), run against
    `dev/g3/test/fake-nominatim-server.py`:
    - 5.5's URLs, key and viewbox included
    - reading replies: the country dropped, "nothing there" as nil
    - the bounded-then-unbounded search, the User-Agent, an HTTP error
    - ATAK's file import
    - the registry: persistence, selection, fallback, the native
      geocoder can't be removed
    - the placed address kept, and dropped once the position moves
    - `<__address>` on received contacts and markers
  - `testApplesGeocoderFindsAnAddress` runs only with
    `MACTAK_NETWORK_TESTS=1`.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | 141 tests, 1 skipped (Apple's, which needs the network) |
| `MACTAK_NETWORK_TESTS=1`, Apple's test | passes: "1600 Pennsylvania Ave NW, Washington, DC 20500" found at the White House, and that point's address read back |
| A/B: no unbounded fallback | the server test fails: "far" isn't found |
| `make lint` | passes |

Checked by hand (owner, 2026-11-20): an address in Tucson found with
Apple Maps, saved as the placed position (with Placed by hand only),
and the map pans to it.

#### Unlike 5.5

- 5.5 searches within the map's view first. The app's map doesn't
  report its bounds, so the search prefers ±0.25° around this client's
  position.
- 5.5 imports geocoder files from data packages too. Here they are
  imported in Settings.
- No `<__address>` was sent here. 5.5 sends it with point markers; since
  G3.9d a point's address is looked up in its inspector and sent with it.
  The self SA carries none, as in 5.5.
- A received marker's address is kept; since G3.9c the point inspector
  shows it.

## G3.7 — markers with 2525 symbols (plan approved 2026-11-18)

Gap 8 (§Plan revision). Three PRs, then a docs PR:

| PR | Branch | What |
|---|---|---|
| **a** (#209) | `g3/milsym` | missioncommand's 2525 renderers in the app's JVM; `EngineBridge.symbolPng` / `canRenderSymbol`; the CoT type → 2525C mapping in Swift, golden-tested against the kernel |
| **b** (#210) | `g3/map-markers` | the engine's marker layer; contacts drawn as 5.5 draws them, and the self marker; a render test in CI |
| **c** (#214) | `g3/cot-markers` | received non-contact CoT as markers: `icon_filters.xml`, then 2525, then unknown-type; hand check |

Not in G3.7: placing markers by hand, the CoT type picker
(`CoTSelector`), marker details and the radial menu, tactical graphics,
user icon sets.

### Spike #171: a public 2525 renderer (2026-11-18)

- **It exists, on Maven Central, under Apache-2.0.** ATAK 5.5's 2525
  providers run on missioncommand's renderers, and their desktop builds
  are public: `mil-sym-renderer` 0.1.41 with five sibling jars
  (`ArmyC2.C2SD`, `sec.web.renderer`) for 2525C, and `mil-sym-java`
  2.1.5 (`armyc2.c5isr`, with jsvg 1.6.1 and geodesy 1.1.3) for 2525D
  and E. Both draw headless on JDK 21 (`java.awt`). takkernel's own
  `gradle/versions.gradle` pins exactly these versions.
- **5.5's CoT markers are 2525C.** A marker's code comes from
  `CotUtils.mil2525cFromCotType`: 15 characters, which picks the 2525C
  provider. `mil-sym-java` 2.1.5 serves only the 2525D and E providers,
  which the type picker and the drawing tools use.
- **G1.15 had the cause wrong** (trap 14): the glue doesn't need an
  artifactory-only renderer; android-port shadowed the public one.
- **Decided (owner, 2026-11-18):** the renderers run on the app's JVM,
  called through `EngineBridge`; Swift ports only the type → code
  mapping; the app still ships no `shared` (decision 2 stands). **Both
  families ship now**: the 2525C set for markers, and 2525D/E ready for
  the drawing tools (about 3.5 MB of jars).

### G3.7a — the renderers in the app (2026-11-18, branch `g3/milsym`)

#### What changed

- **Nine jars join the engine's** (`dev/g1/kernel/runtime-classpath.gradle`
  resolves them at takkernel's own versions into `kernel-dist`;
  `classpath.sh` already puts android-port last). Each has an
  `inventory.csv` row and is in `engine-jars.txt`. JSVG's MIT text is its
  jar's own (`licenses/texts/jsvg-license.txt`); `JavaRendererUtils`
  carries the project's symbol fonts under its Apache-2.0.
- **`mactak.engine.Symbols`** draws one code as 5.5's providers would
  for a marker. A 15-character code goes to the 2525C renderer, anything
  else to 2525D/E. The icon is 32 pixels times the relative scaling;
  for 2525C, `KEEPUNITRATIO` and `ICON` are false. Civilian units are
  filled purple unless hostile or suspect. No modifiers are drawn. A
  2525C code renders only if 5.5's symbol table would take it (a graphic,
  or a unit, with a path and not under "Basic Shapes") and it is a point.
  `EngineBridge.symbolPng(code)` returns PNG bytes, and `canRenderSymbol`
  says whether that call would draw.
- **`CotSymbols`** (`MacTAKCot`) is the Swift port of
  `mil2525cFromCotType`, with its quirks: a lower-case result, the
  parent-type fallback, the cache, and "" for non-atoms. The app passes
  `EngineBridge.canRenderSymbol` to it.
- **The golden test** (`make test-symbol-golden`, CI's `jvm-tests` job)
  works like this:
  - takkernel compiles `:shared` with its 2525 glue, with the mil-sym
    jars ahead of android-port.
  - It registers 5.5's three providers, as `ATAKUtilities` does.
  - The kernel's own mapping runs over 900 types: one per 2525C unit,
    plus `types.txt`'s edge cases.
  - For every code the mapping can ask about (1,233), it records
    whether the kernel draws it.
  - `Symbols` must answer every code the same way. Each symbol both
    draw (1,200) must match the kernel's pixel for pixel.

  `CotSymbolsTests` holds the Swift port to the same files, answering
  its renderer's questions from `renderable.tsv`.
- **`MacTAK --check-symbols`**: the bundle's JVM draws a 2525C and a
  2525D code, and refuses nonsense; `check-bundle-runtime.sh` leg 4 runs it.
- **G2's `android.graphics.Bitmap`** gains the private
  `(BufferedImage)` constructor and `getAwtBufferedImageImplementation`.
  takkernel's desktop `BitmapMarshal` reaches for both by reflection
  (trap 15).
- **Left out of the plan's PR a:** `get2525DFrom2525C`. It needs the
  kernel's C→D table and both providers' affiliation and status setters,
  and nothing in G3.7 draws 2525D. It comes with the type picker.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

- `make test-symbol-golden` PASS: 900 types, 1,233 codes, and 1,200
  symbols pixel-identical to the kernel's.
- `CotSymbolsTests` 4 tests PASS. The port matched every type on the
  first run.
- `make app` PASS: 59 jars, and the license gate passes.
  `make test-app-bundle` PASS, leg 4 included.

#### Traps

- **14 — android-port shadows missioncommand's 2525 renderer.**
  `android-port-3.1.0-g55.jar` (from the 5.5.1.8 apk) carries its own
  Android-typed `armyc2.c5isr` classes, 326 entries. Ahead of the real
  jars on a classpath, they break the kernel's desktop glue at compile
  time; G1.15 read that as "artifactory-only renderer". With the
  mil-sym jars first, all of `:shared` compiles. The app's classpath
  already ends with android-port.
- **15 — the kernel's 2525 providers fail silently on the public
  android-port.** Three things break, each silently:
  - The symbol tables open a raw resource through
    `JavaResourceManager`, which is `new Context()`: android-port's
    `getResources()` is null.
  - `BitmapMarshal` builds `android.graphics.Bitmap(BufferedImage)` by
    reflection, which the substitute lacks, and returns null.
  - `AtakMapView.getDefaultTextFormat()` dereferences android-port's
    null `Typeface.DEFAULT`.

  `mil2525cFromCotType` swallows the failures, so every type maps to
  its root. The oracle runs the providers on G2's Android runtime
  (`dev/g2/render/src/android`, which the app runs on), with the new
  `Bitmap` hooks, plus a test-only `Context` and `Resources` that open
  `:shared`'s `res/raw` (`dev/g3/test/oracle-android`). The app never
  calls the providers.

### G3.7b — markers on the map (2026-11-18, branch `g3/map-markers`)

#### What changed

- **`mactak.render.MapMarkers`**: the map's marker layer. It is an
  in-memory `FeatureSetDatabase2` under its own `FeatureLayer3`, which
  `WindowApp` adds after the data layers so markers draw on top.
  - Each marker is one feature, as 5.5's `GLMarkerFeature.toFeature`
    writes it: a point clamped to the ground, at its altitude (0 when
    unknown).
  - The point carries an `IconPointStyle` with the icon URI, tint, size
    and rotation.
  - The feature's name is the label.

  `EngineBridge.putMarker`, `removeMarker` and `markersReady` drive it.
  Markers sent before the map exists are dropped, as `panTo`'s calls
  are.
- **`MarkerIcons`** (`MacTAKComms`) picks the icon as
  `Icon2525cIconAdapter.adapt2525cMarkerIcon` does:
  - A team member draws its role's icon
    (`icons/roles/<role>[_human|_nogps].png`) tinted with
    `teamToColor`'s exact colour. A custom role draws `team.png`.
  - Anything else, and a team member shown as a symbol, draws its type's
    2525C symbol (G3.7a) as a `base64://` PNG, or else
    `unknown-type[-f|-n|-h|-u].png`.
  - Stale is `CotMarkerRefresher`'s tint: GRAY for a team member, DKGRAY
    otherwise.

  The contacts list's team dots now use the same exact colours.
- **The self marker** is `LocationMapComponent.refreshGpsIcon`'s icon:
  - `ic_self_tintable` tinted 0xff44b2dd under `ic_self_stroke_tintable`
    in white, flattened, 32 × 43, sent as `base64://`
    (`mactak.render.SelfIcon`, `EngineBridge.selfIconUri`).
  - It turns with the track's course, and has no label.
- **`MapMarkerSync`** (the app) works out the wanted markers once a
  second: every contact, and the self position. It sends the engine only
  what changed, and everything again when the map starts. The tick also
  catches contacts going stale, which publishes nothing.
- **5.5's icons** are copied from the pin into
  `dev/g2/render/resources/assets/icons` (136 KB): the role icons, the
  unknown-type and damaged icons, and the two self drawables.
  `render/env.sh` copies `resources/` into the classes, so
  `asset://icons/...` resolves through `ClasspathAssets` as 5.5's URIs
  are written.
- **G2's `android.util.Base64`** is real now (trap 16).
- **`RenderSmoke --marker LAT,LON,ICON[,AARRGGBB]`** (ICON is a URI or
  `self`). Markers count as content, so the render waits for their icons.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

- `dev/g2/render/test/markers.sh` PASS (CI's render job, `make
  test-render`):
  - A cyan team marker draws #00ffff over its point, and the self marker
    5.5's #44b2dd.
  - The ground between them stays black.
  - With no markers, the same checks fail.
- `MarkerIconsTests`: 5 tests PASS.
- `make app` PASS. In the app, the placed self position shows 5.5's
  self marker (owner looked, 2026-11-18).

#### Not yet (5.5 has them)

- **Labels:** 5.5's label manager puts the callsign under the marker.
  The engine draws a feature's name above it and to the right. A
  `LabelPointStyle` aligned below drew it over the icon.
- A custom role's abbreviation drawn on `team.png`.
- Heading arrows on moving contacts.
- The jumper icons. (The `readiness=false` damaged icons came with
  G3.7c.)

#### Traps

- **16 — android-port's `android.util.Base64` is a stub.** The engine's
  `base64://` icon loader (`GLBitmapLoader.Base64BitmapLoaderSpi`)
  decodes with it (`URL_SAFE | NO_WRAP`). Every such icon failed with
  "failed to handle URI base64://…", and the marker drew as a plain
  white dot. G2's runtime now has `android/util/Base64.java` on
  `java.util.Base64`, and the encoder must use the URL-safe alphabet.
  `markers.sh` fails on any "failed to handle URI" line.
- **17 — `dev/g2/.gitignore` ignores every `*.png`.** The icons in
  `dev/g2/render/resources` were never committed: the first CI run of
  #210 had no resources directory, and `env.sh`'s staleness `find`
  failed the first render step. The ignore file now makes an exception
  for `render/resources/**/*.png`.

### G3.7c — CoT markers on the map (2026-11-18, branch `g3/cot-markers`)

#### What changed

- **`CotMarkerStore`** (`MacTAKComms`) holds the CoT markers the client
  hears that aren't contacts. These are atoms (`a-…`) with no `<contact
  endpoint>`, which 5.5's marker importers put on the map.
  - A contact's SA under a marker's uid removes the marker, and a uid the
    contacts hold is never a marker. Its own uid is dropped.
  - Stale and removal are 5.5's, timed by this Mac's clock as contacts
    are: stale 1.5 × (stale − start) after it arrived, removed 5 minutes
    later (`expireEverything`, on by default).
  - A delete task (`t-x-d-d`, `CotDeleteImporter`) makes the marker stale
    now, or removes it with `<__forcedelete>`.
  - The label is the callsign, else the uid unless it is a UUID
    (`MarkerImporter`).
  - Each event's details replace the last one's. 5.5 keeps a detail an
    update leaves out; senders resend them all.

  `ServerConnections.markers` feeds it every CoT event, expires it with
  the contacts and clears it on stop. `MapMarkerSync` draws its markers;
  a contact wins a uid both hold.
- **`MarkerIcons.icon(_:stale:symbol:)`** follows 5.5's order for any
  marker (`MarkerTraits`), and contacts go through it too:
  1. `<usericon iconsetpath>` (`IconsMapAdapter`): `COT_MAPPING_SPOTMAP`
     draws an atom as `reference_point.png` in its affiliation's colour;
     a `base64://` path is the icon itself. Anything else (2525C, a user
     icon set) goes on to the 2525C adapter, 5.5's default mapping.
  2. `readiness=false`: the damaged icon for its affiliation.
  3. A team member: its role icon in its team colour (this replaces 2).
     Otherwise `<color argb>` (else `value`) tints the icon.
  4. Its type: `icon_filters.xml`, then its 2525C symbol, then the
     unknown-type icon, untinted.
- **`IconFilters`** is 5.5's `filters/icon_filters.xml`, all 63 entries
  in order. A type matches by prefix, and the last match wins, as
  `FiltersConfig.lookupFilter` does. A copy of 5.5's file sits in
  `dev/g3/test/icon-filters`, and a test holds the table to it.
- **Six more of 5.5's icons**: `ttl-icon[-f|-n|-u].png`, `green_flag.png`
  (the filters' atom entries) and `reference_point.png` (Spot Map). A test
  checks that every icon an atom can name ships.
- **`dev/g3/test/send-markers.py`** sends a typed set of markers to a
  copy's direct TCP port, one per rule, or a delete task.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

- `CotMarkerStoreTests` 7, `MarkerIconsTests` 11, `ContactStoreTests` 6:
  PASS.
- `make app` PASS (the license gate included).
- **Hand check** (owner, 2026-11-18): one copy, its self position placed
  at the Ferry Building, `send-markers.py` to its port 4242. The row
  drew as 5.5 would:
  - friendly infantry, hostile armour, neutral ground and unknown air as
    2525C symbols
  - `a-f-G-E-S-t` as the filters' `ttl-icon-f`, not a symbol
  - `readiness=false` as the hostile damaged icon
  - `<color argb=-65536>` tinting the symbol red
  - the Spot Map mapping as a red dot
  - `a-u-Q` as the unknown-type icon
  - the 20-second marker dark grey once stale.

  Resending at a new latitude moved every marker in place. A delete task
  greyed one marker at once, and a forced one removed another.

#### Not yet (5.5 has them)

- User icon sets (`<usericon>` with a set's uuid): they fall through to
  2525C, as 5.5 does when the set isn't installed.
- 2525D/E markers (`__milsym`), with the type picker.
- 5.5's b-/u- point items (waypoints, SPIs, Spot Map points, CASEVAC):
  their importers, their filter icons, and the rule that a non-atom is
  removed as soon as it goes stale.
- Readiness for contacts: a non-team contact with `readiness=false`
  still draws its symbol.

#### Found during the hand check (not in this PR)

- **The wheel pans with a Logitech MX Master 3** (#211). Its smooth scrolling
  reports precise deltas, which `MetalView.scrollWheel` reads as a
  trackpad: the wheel pans instead of zooming, and there is no way to
  zoom out with it. Trackpad scrolls carry a gesture phase; a wheel's
  don't. Fixed: `ScrollSource` pans only scrolls with a phase or momentum
  phase and zooms the rest, a precise wheel delta taken as 10 points per
  line. The shell's scripted trackpad pans now set a phase
  (began/changed/ended), or they would zoom.
- **The map stopped once while the owner was zooming** (#212) (app launched
  with `open`, so no log). The UI stayed up; the engine's render thread
  was gone. Not seen again with the log on.
- **EGL failed at start (exit 3) once** (#213): `eglCreatePbufferSurface`
  returned `EGL_BAD_ATTRIBUTE` (0x3004) when the binary was started
  straight from a background shell, not through LaunchServices. Started
  with `open`, it drew. Found later (2026-11-20): the window's size, not
  the launch path; fixed, trap 21.

#### Traps

- **18 — commo reads a TCP connection to its direct port as one
  message.** `send-markers.py` first sent ten events on one connection,
  and none arrived. It now opens one connection per event, as a TAK
  client sends to port 4242.

- **19 — the JVM's SIGTERM handler exits around the app's teardown**
  (#226). The JVM installs handlers for SIGTERM, SIGINT and SIGHUP, and
  they call `Runtime.exit` while the map is up. The process then exits
  without `WindowApp`'s teardown, and the engine's C++ statics destroy a
  Java-backed elevation source after the JVM is gone (G2 trap #73).
  Every MacTAK crash report from 2026-11-16 to 11-18 (six) was this, from
  a signal; ⌘Q was never affected. `SignalQuit` takes the three signals
  back once the JVM is up and quits through `NSApp.terminate`. Not
  `-Xrs`: it would also turn off SIGQUIT, which `jcmd` and `jstack` need.
  Calling `terminate` from the signal's main-queue block deadlocks:
  AppKit's quit loop runs inside that block, and
  `applicationShouldTerminate`'s `Task` needs the main queue. It goes
  through `RunLoop.main.perform`. A/B on the dev Mac (launch with `open`,
  wait 20 s, signal): before, SIGTERM leaves a crash report with
  `JVM_Halt` and `~ManagedElevationSource`; after, SIGTERM, SIGINT and
  SIGHUP each quit cleanly with no crash report.

- **20 — the feature renderer could draw a batch still mapped** (#228).
  `GLBatchGeometryFeatureDataStoreRenderer3`'s worker hands a batch over
  in `updateRenderableLists` under `monitor_`, its buffers still mapped
  and queued for `drawImpl` to unmap. `drawImpl` unmapped without the
  lock and took it only in the base class's draw, so a batch landing in
  between was drawn mapped: `GL_INVALID_OPERATION`, "An active buffer is
  mapped" on ANGLE (`glDrawArrays`, then `glDrawArraysInstanced`). It
  failed CI's basemap smoke once, at about 105 ms a frame; the dev Mac,
  at 23 ms, went 0 in 20. A diagnostic build with a 40 ms sleep after
  the unmap failed 5 runs in 8 with CI's exact errors; with the fix and
  the same sleep, 0 in 8. Fix:
  `../g1/patches/featurerenderer-unmap-under-monitor.patch` holds
  `monitor_` (recursive) from the unmap through the draw, and around
  patch 42's unmap and delete in `draw()`. The lock order is the
  worker's, `monitor_` then the discard mutex. In the app the engine
  clears GL errors, so this was a silently bad frame.

- **21 — ANGLE's Metal backend caps a pbuffer at 4096 pixels a side**
  (#213, fixed 2026-11-20). `DisplayMtl.mm` gives every config
  `maxPBufferWidth/Height` 4096, and a bigger pbuffer fails with
  `EGL_BAD_ATTRIBUTE`. `WindowApp` started EGL on a pbuffer the map's
  size in pixels before swapping in the window surface, so a map wider or
  taller than 2048 points on a 2× display (a window restored large) failed
  at start with exit 3. The launch path in the first report was a red
  herring. A/B with the shell at 2200 × 300 points (4400 px): before,
  exit 3 with #213's exact message; after, the window draws. Fix:
  `WindowApp`, and RenderSmoke's `--window`, start EGL on a 16 px
  pbuffer (`NativeEgl.BOOTSTRAP_SIZE`), which the window surface
  replaces at once; a window surface on a CAMetalLayer has no cap, and
  resizes rebuild the window surface. RenderSmoke refuses a pbuffer past
  the cap with a usage error. CI's window step has a 4200 px leg resized
  to 4400 px.

- **22 — `Symbols` drew 2525D/E unlike 5.5, and nothing checked it**
  (2026-11-21, branch `g3/symbol-2525de-golden`). The golden test held
  only the 2525C path to the kernel: the kernel's CoT mapping never
  produces a 2525D/E code, so the Swift port has nothing to answer about
  them and `renderable.tsv` stays 2525C only. `symbol-golden/des.txt`
  now lists 16 2525D/E codes (the six civilian prefixes, one across
  identity and context, and two 2525E twins), and the oracle holds
  `Symbols` to the kernel's 2525D and 2525E providers, pixel for pixel.
  A/B: `main`'s `Symbols` fails all 16, every one the wrong size (40×40
  against the kernel's 25×25, for one); this branch passes all 16.
  What was wrong on `main`:
  - **The size key.** The 2525D/E path passed the 2525C renderer's
    `SIZE`; mil-sym-java's is `MilStdAttributes.PixelSize`
    (`PIXELSIZE`), so the size was ignored and mil-sym's default drew.
  - **The civilian prefix.** `full.substring(4, 8)` read the symbol set
    and the status and HQ digits (`1500`), not the set and entity
    (`1516`), so civilian codes didn't fill purple.
  - **Hostile and suspect** read the identity digit alone, so the
    exercise context's Joker and Faker stayed red. They are now the
    provider's: mil-sym's affiliation digit, simulated variants
    included, exercise left to the civilian check, so it fills purple.

  The trap inside the fix: there are two `SymbolUtilities`. The
  provider's `getBasicSymbolID` is mil-sym-java's (`armyc2.c5isr`);
  `Symbols` imports the 2525C renderer's (`ArmyC2.C2SD`) for its 2525C
  path, and that one reads a 2525D code as 2525C and never matches. The
  2525D call is fully qualified; written unqualified, every civilian
  code drew in its affiliation's colour.

  Also as the provider has it, and not proven by the oracle: the label
  font is the interop's `serif`. It is global mil-sym state, and in the
  oracle the kernel's provider sets it before each of our renders, so
  the test passes without our call. `MacTAK --check-symbols` on a bundle
  with the new `Symbols` passes, so `AtakMapView.getDefaultTextFormat()`
  (trap 15) works in the app's JVM. The icon size needs no change:
  the 2525D provider's `GLRenderGlobals.getRelativeScaling()` returns
  `DisplaySettings.getRelativeScaling()`, the 2525C one's.

- **23 — a stream that came up while commo shut down crashed it** (#270,
  2026-11-27, branch `fix/commo-quit-crash`). `ContactManager`'s
  constructor registers it with the streaming layer for interface
  status, and its destructor never unregisters it. `CommoImpl`'s
  destructor deletes it before `dgMgmt`, `tcpMgmt`, `quicMgmt` and
  `streamMgmt`, and the streaming layer's connection thread runs until
  that last delete (0.5 to 1.2 s on the dev Mac). A TLS handshake that
  finished in that window called `interfaceUp` on the freed
  `ContactManager`: SIGSEGV in `fireInterfaceChange`, or SIGBUS through
  a freed vtable, on commo's connection thread. The crash in #270's
  cleanup copy was this: its saved server's handshake finished during the
  quit. Removing the server first doesn't matter; quitting while a
  handshake is in flight is enough. The bug is in 5.5's commo (unchanged
  at the pin). Commo patch 0010 unregisters the listener in the
  destructor, before `stopThreads()`. That call takes the mutex
  `fireInterfaceChange` holds, so after it returns, nothing calls the
  `ContactManager` again.
  `QuitRaceTests` connects to `dev/g3/test/held-tls-server.py`, which
  holds each handshake until a file exists, and releases it 20 ms into
  `shutdown()`. A/B: without 0010 it killed the test runner (signal 11
  or 10) in 10 of 10 runs, and in 21 of 21 for releases from 0 to
  400 ms; with 0010 it passed 10 of 10, and 21 of 21.

## G3.8 — range and bearing (plan approved 2026-11-20)

Asked for by the owner after ADDR (2026-11-20). Not in the 2026-11-13
plan. It goes **before routes and points** (which become G3.9): the R&B
line tool needs what routes need, drawing lines on the map and turning a
click into a position or a marker, and it is smaller, so that groundwork
lands with a small feature on top.

### What 5.5 does (read at the pin)

- **The numbers** are the kernel's, in the app's JVM already:
  - range: `GeoCalculations.distance`, Vincenty on WGS84
    (`atakmap::util::distance::calculateRange`); slant range and the
    depression angle when both ends have an altitude
  - bearing: `GeoCalculations.bearing`, true north
  - magnetic: `GeomagneticField` on the engine's NOAA library with the
    kernel's `wmm_cof`, **WMMHR-2025** (`ATAKUtilities.convertFromTrueToMagnetic`)
  - grid: `GeoCalculations.computeGridConvergence` (UTM grid north)
  - text: `AngleUtilities.format` (degrees or mils) and
    `SpanUtilities.formatType` (ft/mi, m/km, NM, switching at
    `rng_feet_display_pref` 5280 ft and `rng_meters_display_pref`
    2000 m).
- **The preferences** (Units): `rab_brg_units_pref` (degrees),
  `rab_rng_units_pref` (metric), `rab_north_ref_pref` (**magnetic**),
  `rab_dist_slant_range` (clamped to the ground).
- **From me, on an item's details** (`RangeAndBearingTableHandler`): range
  in all three unit systems, bearing magnetic and true in degrees and
  mils, and the cardinal direction.
- **The R&B line** (`RangeAndBearingMapItem`, `RangeAndBearingTool`): two
  ends, each a marker it follows or a fixed point; a label
  `→ 245°M   1.2 mi   3°↓` (direction arrow, bearing with its north,
  range, the depression angle with slant range on); `u-rb-a` CoT with
  `range`, `bearing`, `inclination`, `rangeUID`, `anchorUID`,
  `rangeUnits`, `bearingUnits` and `northRef` details.

### The PRs

| PR | Branch | What | Gate |
|---|---|---|---|
| **a** (#233) | `g3/rab-math` | the numbers and text in Swift: Vincenty range and bearing, slant range and angle, grid convergence, `AngleUtilities`/`SpanUtilities`, magnetic from the engine's NOAA library and `wmm_cof` built into the app; the Units preferences under 5.5's keys; range and bearing from me in a contact's details | golden tests against the kernel's own Java (`make test-rab-golden`, in CI's `native-engine` job: it needs the engine's natives); the label against 5.5's `updateLabel` by reading |
| **b** (#234) | `g3/map-lines` | the engine side: lines (a line-string feature with a stroke and a label) beside the markers in `MapMarkers`; a click as a ground position (`InputBridge.groundAt`) or a marker (hit test); `EngineBridge` calls for both | a line's pixels where expected (CI render job, as the markers' gate); the click → position round trip in a test |
| **c** (#235) | `g3/rab-tool` | the R&B tool: pick two ends (markers or places), the line and its label drawn and kept current as a marker moves; delete; the Units choices apply | hand check (owner); the label strings from **a**'s tests |
| **d** (#236) | `g3/rab-cot` | sharing: a line sent as `u-rb-a` and others' lines drawn (`RangeAndBearingImporter`), stale and delete as markers | two clients: one's line on the other's map (CI comms leg); the event's details field by field against `toCot` |

Then a docs PR, as after each milestone.

Not in G3.8: range circles (`RangeCircle`), the bullseye, Bloodhound and
its ETA, the dynamic R&B tool (from me to the cursor), measuring along a
path. Each can follow on **b**'s groundwork.

### Decided with the plan (owner, 2026-11-20)

1. G3.8 is range and bearing; routes and points move to G3.9.
2. Magnetic north uses the engine's NOAA library and 5.5's `wmm_cof`
   (WMMHR-2025) built into the app package, not a Swift port: one model,
   the one 5.5 ships, and the golden test checks the same code.
3. The details show range and bearing from where the self-SA says this
   client is (CoreLocation or placed), as 5.5 uses the self marker.

### G3.8a — the numbers, the units and the details (2026-11-20, branch `g3/rab-math`)

#### What changed

- **`MacTAKCot/RangeBearing`**, ported from the engine's C++ and the
  kernel's Java:
  - `Geodesy`:
    - range is `util/Distance.cpp` `calculateRange`, Vincenty's inverse
      with that file's own WGS84 constants
    - bearing is `computeDirection` (Vincenty after Rainsford, from
      GeoTools), with the great-circle fallback; the Java wrapper adds
      360 to a negative bearing
    - slant range is the straight line in ECEF (`EcefWGS84.forward`)
    - grid convergence is the bearing to the point the line's length
      north in the start's UTM zone
  - `RangeBearingText`: `AngleUtilities`, `SpanUtilities` and
    `DirectionType`
  - `RangeBearing`: 5.5's R&B label (`updateLabel`) and details table
    (`RangeAndBearingTableHandler`).
- **Magnetic north**: `CMagnetic` vendors the engine's NOAA library
  (`formats/wmm`, `port/Platform.h`), unchanged until #352 added
  `dev/g3/wmm-patches`, and ports
  `util/GeomagneticField.cpp` around it. 5.5's `wmm_cof` (WMMHR-2025) is
  `app/Resources/wmm_cof`, and `bundle.sh` stages it. Both come from
  takkernel, under its GPL-3.0, as the engine natives do
  (`licenses/inventory.csv`).
- **`UnitPreferences`** keeps 5.5's six R&B keys (magnetic north,
  degrees, m/km, ground range, 5280 ft, 2000 m by default).
  Settings › Units has a Range & Bearing section with an example label.
- **A contact's popover** shows the range in all three unit systems
  (the chosen one first) and the bearing magnetic and true in degrees
  and mils, with the compass point, from where the self-SA says this
  client is. Checked by hand (owner, 2026-11-20) with a test contact
  sent over loopback: the first layout drew the mils line over the
  bearing (an empty Grid label has no height), so each line has its
  own label.
- **The golden test**, `make test-rab-golden`, runs in CI's
  `native-engine` job:
  - `RabOracle.java` runs 5.5's `GeoCalculations`, `magneticDeclination`
    and `convertFromTrueToMagnetic` (with `world-magnetic-model-file`
    set), `AngleUtilities` and `SpanUtilities` on the engine's natives.
    The output must match `dev/g3/test/rab-golden/expected`.
  - The vendored WMM files must be the engine's, byte for byte.
  - `RangeBearingTests` holds the Swift port to the same files.

#### What 5.5 does that the port keeps

- **A bearing under 1° writes as 360°**, and 0 as 360°
  (`AngleUtilities.wrapDeg`). Mils don't wrap: 0 is "0 mils".
- **Whole metres and feet round half to even.** `DecimalFormat`'s
  default is HALF_EVEN, and `SpanUtilities` doesn't round first, so
  0.5 m is "0 m" and 2.5 m is "2 m".
- **`FEET_TO_MILES` is 0.000189394**, not 1/5280.
- **The engine counts a leap year's extra day from January 1**: in a
  leap year, January and February run a day late for magnetic north.
- **Magnetic north is taken at sea level**, with the latitude and
  longitude cast to float, on the local calendar day.
- **The label's north letter follows the unit with no space**
  ("4,145 milsG").
- **The up or down angle is `acos(ground / slant)`**, shown only with
  slant range on and both heights known. The engine's own
  `slantAngle` is not used for it.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-rab-golden` | the vendored files match; 23 pairs, 12 magnetic dates, 20 angles and 23 ranges, all the kernel's |
| `RangeBearingTests` (5) | every value matched on the first run, except grid convergence for the same point twice: a 4×10⁻¹¹ m line whose bearing is rounding noise in both, which the test skips |
| A/B: no leap-year day | the February 2028 magnetic rows fail |
| A/B: whole metres HALF_UP | 0.5 m and 2.5 m fail |
| `make test-app` | passes; `RangeBearingLabelTests` (3) and `RangeBearingPreferencesTests` (4) new |
| `make app` | the bundle carries `wmm_cof`; `check-bundle.py` and the license check pass |
| `make lint` | passes |

### G3.8b — lines on the map and clicks (2026-11-20, branch `g3/map-lines`)

#### What changed

- **Lines** beside the markers: `MapMarkers.putLine` writes a line
  string to the same in-memory store, clamped to the ground:
  - a stroke in an ARGB colour and a width in pixels, with an arrow head
    at the last point when asked (`ArrowStrokeStyle`, 16 px as 5.5's
    `GLArrow2` draws it)
  - a label drawn along the line, white on a translucent black box, at
    every resolution
  - `remove` takes markers and lines alike.
- **A click as a place**: the render thread keeps a copy of the scene
  model after every frame (`WindowApp.publishScene`), and
  `EngineBridge.groundAt` turns a pixel into a latitude and longitude
  through it on the main thread, without waiting for the render thread
  (`MapPick`). The height comes from the elevation data there
  (`ElevationManager`, as 5.5 takes a tapped point's), NaN where none
  covers it.
- **A click on a marker**: `EngineBridge.markerAt` returns the marker
  nearest the pixel within a radius, each marker's point taken through
  the same scene model. Lines are not picked.
- **Swift**: `EngineBridge.putLine`, `groundAt` and `markerAt`, with
  `JNI` double-array helpers; `MetalView.onClick` for a press that
  didn't drag (`ClickTracker`: 4 points of slop, scaled by the backing).
  Nothing calls them yet: the R&B tool (c) does.

#### What 5.5 does that this keeps

- **The label hides when it doesn't fit along the line.** 5.5's
  `GLArrow2` gives its text to the label manager with the line as its
  geometry, as the engine's feature renderer does here; on a short line
  neither draws it.

#### What it doesn't do yet

- **The ground under a click ignores terrain.** The scene model's
  inverse hits the earth model, so with the map tilted over hills the
  place can sit off the one under the pointer. Looking straight down it
  is the same place. A ray cast against the terrain needs the render
  thread.
- **Marker hits use a radius**, not the icon's box, and a marker's point
  is taken at its own height (0 when unknown), not on the terrain the
  engine clamps it to.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `dev/g2/render/test/lines.sh` (new, CI render job) | the line's pixels orange at two points, black beside it; clicks at two points came back 0.00 m off (a pixel is 2 m); a click 6 px off a marker picked it, one on bare ground picked none; with no line and no marker the same checks fail |
| `dev/g2/render/test/markers.sh` | passes (`put` now shares the store write with lines) |
| `dev/g2/render/test/input-bridge.sh` | passes |
| `dev/g2/render/test/args.sh` | passes, with four new bad-argument cases |
| `make test-app` | 145 tests pass; `ClickTrackerTests` (5) new |
| `make lint` | passes |

### G3.8c — the range and bearing tool (2026-11-20, branch `g3/rab-tool`)

#### What changed

- **`RangeBearingLines`** (MacTAKComms) is the tool and the lines, as
  5.5's `RangeAndBearingTool` and `RangeAndBearingMapItem` have them:
  - two clicks, the start then the end. A click on a marker (a contact, a
    CoT marker, the self marker) ties that end to it; a click on the map
    fixes the end there, and the first such click shows 5.5's red start
    point (`shape_marker`, `reference_point.png`) until the line is made
  - the same marker twice is ignored; the second click makes the line
    and ends the tool; Cancel (Esc) makes nothing
  - 5.5's prompts, with "Click" for "Tap"
  - titles "R&B n", the lowest n free (`getInstanceNum`)
  - when a marker an end is tied to goes, the line stays and that end
    stays where the marker was last seen (`removePoint`).
- **On the map** (`MapMarkerSync`): each line red (`rab_color_pref`'s
  default), 3 px, with an arrow at the end and 5.5's label from the Units
  preferences, redrawn when a tied marker moves or a preference changes.
  A click, a delete or the tool starting shows at once, not at the next
  one-second tick.
- **Clicks**: `EngineHost` turns a click into the marker under it (16
  points around its point) or the ground (G3.8b) and hands it to the
  tool. The start point can't be clicked, as in 5.5.
- **The controls**: an R&B Line button in the map's toolbar, the prompt
  over the map, and a Range & Bearing section in the sidebar listing the
  lines with their labels; a line's context menu deletes it, the
  header's trash deletes them all.
- `dev/g3/test/send-markers.py --north M` sends its markers M metres
  further north, to move them.
- Settings › Units asks for 780 points of height: a grouped form has
  none of its own, and the window opened cut off above Range & Bearing
  (found in the hand check).

#### Not done (5.5 has them)

- Lines are not kept across launches (5.5 persists them).
- No line menu on the map: lines can't be clicked, so delete is in the
  sidebar. No moving an end after the line is made
  (`RangeAndBearingEndpointMoveTool`), no reversing, no colour choice.
- No long press: 5.5's long press on a marker measures from the self
  marker to it. Here, click the self marker first.

#### Hand check (owner)

1. `make app`, then `open --stdout L --stderr L build/MacTAK.app`;
   send markers with `python3 dev/g3/test/send-markers.py`.
2. Click the toolbar's R&B Line: the prompt shows. Click the map: the
   red start point shows, the prompt changes. Click elsewhere: a red
   line with an arrow and a label; the tool ends; R&B 1 is in the
   sidebar with the same label.
3. Start the tool, click your self marker, then a marker: the line runs
   from you to it. Run `send-markers.py --north 300`: the line follows.
4. Settings › Units › Range & Bearing: change the north reference and
   the range units: the labels change within a second.
5. Start the tool, click the map, press Esc: the start point goes,
   nothing is made.
6. Delete a line from its context menu; delete the rest with the trash.
7. `send-markers.py --delete g37c-friend --force` with a line tied to
   it: the line stays, its end where the marker was.

All seven passed (owner, 2026-11-20), after scrolling the Units pane to
reach Range & Bearing; the pane's height is fixed since.

### G3.8d — sharing lines as CoT (2026-11-20, branch `g3/rab-cot`)

#### What changed

- **`RangeBearingEvent`** (MacTAKCot) writes a line as 5.5's
  `RangeAndBearingMapItem.toCot` does, field by field:
  - the event: the line's uid, `u-rb-a`, how `h-e`, stale a day on, the
    start as its point
  - `range`, `bearing` (true), `inclination`, then `rangeUID` and
    `anchorUID` only for an end tied to a CoT marker
    (`isEndpointSerializable`: not a fixed place, the self marker or a
    contact), then `rangeUnits`, `bearingUnits`, `northRef` as the Units
    preferences' numbers
  - what the detail handlers add for a line: `contact callsign` (the
    title), `strokeColor`, `strokeWeight`, `strokeStyle` solid, `color`
    (toCot sets it for `ColorDetailHandler`), and `creator` (the line's
    author: `setAuthorInformation` at the tool's second click, or a
    received line's own).
  It reads one as `RangeAndBearingImporter` and the detail handlers do:
  the anchor is the event's point unless `anchorUID` is a marker here;
  the far end is `rangeUID`'s marker, else `range` along `bearing` from
  the anchor; `strokeColor` then `strokeWeight` win over the importer's
  colour (`StrokeFillDetailHandler` runs last); `creator` is kept.
- **`Geodesy.pointAtDistance`**: the engine's `pointAtRange` (Vincenty's
  direct formula), with the inclination's flat-earth height, for that far
  end. `make test-rab-golden` has a new leg, `destinations.tsv`: the
  kernel's `GeoCalculations.pointAtDistance` for 10 starts, which the
  Swift port matched on the first run.
- **`RangeBearingLines`** now lives in `ServerConnections`, which hands
  it every CoT event. A `u-rb-a` event adds the line or updates the one
  with its uid, whoever made it: an end the event names a marker for is
  tied to it; otherwise an end tied to a marker stays tied and a fixed
  end moves to the event's place. A delete task with `__forcedelete`
  removes the line it names, made here or not.
- **Send…** in a line's context menu, 5.5's Send: pick contacts, or
  Broadcast to everyone (`ServerConnections.share`). It says why when it
  can't (nothing connected, or a marker with no place here). Each line
  draws in its own colour and weight.

#### What 5.5 does that this keeps

- **A line's inclination is 0.0 when a height is unknown**: 5.5's
  `_depAngle` starts at 0 and is only set with a slant range.
- **The far end's height is flat-earth**: start + tan(inclination) ×
  range, which over 13 km sits 17 m above the true end. The engine's own
  note says so.
- **Without an inclination the far end has no height**: the kernel's
  Java `pointAtDistance(src, azimuth, distance)` returns none.
- **A marker a received line names but this client hasn't heard** leaves
  that end at the event's place. 5.5's importer returns DEFERRED, but
  only loading saved state (`StateSaverPublisher`) retries it; a live
  event isn't.
- **A plain delete task leaves lines alone**: without `__forcedelete`,
  `CotDeleteImporter` only makes a marker stale.
- **A missing title takes the next "R&B n"**, on an update too.
- **An echo of a line made here is imported like any event**, and keeps
  its ends tied by the update rule above.

#### Not as 5.5

- **An update doesn't move another client's marker.** When an existing
  line's end is tied to a marker and the event names none, 5.5's
  importer moves that marker to the event's place (`setPoint`); here
  the end stays tied and the marker stays where its own events put it.
- **`strokeStyle` is read but lines draw solid**: 5.5 sends solid; a
  dashed or dotted line from another client draws solid here.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `RangeBearingCommsTests` (2, new) | two `ServerConnections` on `fake-cot-server.py`: A's line to a CoT marker both have arrives tied to B's marker; a line between two places arrives with its far end within a centimetre of A's; sharing with nothing running, no line or no place says so; the creator arrives with the line. The first send right after connecting went nowhere once in six runs (commo reports an interface up before it can send on it, G1); the test resends until the line arrives, and passed 8 of 8 |
| `RangeBearingEventTests` (5, new) | the event field by field; no heights is inclination 0.0, no uids, no creator; read back with its creator; the importer's defaults; `strokeColor` and `strokeWeight` win |
| `RangeBearingReceiveTests` (8, new) | added; a marker not here becomes a place; an update replaces; an update keeps a tied end and moves a fixed one; only a force delete removes a line, one made here too; colour, weight and creator come with it; a line made here has this client as creator; other events ignored |
| `make test-rab-golden` | passes, with the new `destinations.tsv` leg |
| `make test-app` | 165 tests pass |
| `make app` | builds; bundle and license checks pass |
| `make lint` | passes |

## G3.9 — points (plan approved 2026-11-20)

The 2026-11-13 plan's last milestone was routes, points and the layer
manager together. Planned against 5.5 it is about seven PRs, so the
owner split it three ways: **G3.9 points** (with the store that keeps
map items across launches), **G3.10 routes**, **G3.11 the Overlay
Manager**. Each closes with its own docs PR.

### What 5.5 does (read at the pin)

- **Map items are kept across launches** (`StateSaver`): every item
  marked `archive` (placed here, or received with an `<archive/>`
  detail, `ArchiveDetailHandler`) is stored as its CoT XML in
  `statesaver2.sqlite`, table `cotevents` (uid, type, event, visible,
  lastUpdateTime, queryOrder). At start `StateSaverPublisher` feeds the
  events back through the CoT importers, retrying any that come back
  `DEFERRED` (a line whose marker isn't loaded yet). R&B lines are kept
  this way too; G3.8 doesn't keep them.
- **The Point Dropper** (`EnterLocationDropDownReceiver`) places points
  from icon palettes: 2525C, Spot Map, Mission Specific, user icon sets
  and vehicles. 2525C has quick drops for the four affiliations
  (`a-h-G`, `a-f-G`, `a-n-G`, `a-u-G`); Spot Map drops coloured dots
  (`b-m-p-s-m`).
- **Placing** goes through `PlacePointTool.MarkerCreator`: `archive` on,
  `readiness` true, `how` `h-g-i-g-o`. The name, unless one is given, is
  `genCallsign`'s: a prefix by type (the hostile prefix, `F`, `N`, `U`,
  `S` for Spot Map, `MED`), then the day and the time (`U.20.1432`); a
  name already on the map gets `.n` (`getCount`/`getHighestNumbered`).
  The `legacyPointDropNaming` preference uses the device callsign
  instead.
- **Editing** is the point's radial menu and its details drop-down
  (`cotdetails`): name, type, colour, remarks, moving, deleting,
  sending, R&B from the point.
- **As CoT**, a point is written by `CotMapComponent` and the detail
  handlers a marker triggers (`contact`, `link` to its creator,
  `archive`, `color`, `usericon`, `remarks`, `precisionlocation`,
  `__address`, `creator`, …) and read by `MarkerImporter`.

### The PRs

| PR | Branch | What | Gate |
|---|---|---|---|
| **a** (#242) | `g3/map-items-store` | 5.5's StateSaver: archived items' CoT XML in SQLite, one store per settings suite (as the chat history), reloaded through the importers at launch with deferred ones retried; R&B lines join it | store and reload tests; an R&B line tied to a marker survives a relaunch |
| **b** (#246) | `g3/point-dropper` | dropping a point with a click: 2525C's four affiliations and Spot Map's colours, named by `genCallsign` | the naming rules in tests against 5.5's; hand check (owner) |
| **c** (#247) | `g3/point-edit` | a right-click menu in place of the radial (move, delete, send, R&B from here); a click opens an inspector beside the map (name, type, colour, remarks); drag to move | hand check (owner) |
| **d** (#248) | `g3/point-cot` | points as 5.5's marker CoT, field by field, with `__address` (waiting since G3.6c); others' points through `MarkerImporter`'s rules | golden test against the kernel; **a dropped point reaches the other client** (CI comms leg) |

Then a docs PR, as after each milestone.

Not in G3.9: the Mission Specific, user icon set and vehicle palettes;
2525D/E points and the type picker; shapes and drawing; routes (G3.10);
the Overlay Manager (G3.11).

**G3.10, routes:** `b-m-r` routes with waypoints (`b-m-p-w`) and control
points (`b-m-p-c`) as `<link>`s and `link_attr` (colour, method,
direction, route type, order, prefix); made by clicking points and
edited as `RouteEditTool` edits; drawn with their points' labels and
leg distances; sent and read as `Route.toCot` and `RouteImporter` do.
Not in it: navigation and cues, the route planners, the elevation
profile, route-around regions, GPX and KML export.

**G3.11, the Overlay Manager** (`hierarchy`): a tree of map items by
kind (markers by affiliation, Spot Map, R&B, routes), each shown or
hidden, gone to, deleted, sent or searched. Not in it: file overlays.

### Decided with the plan (owner, 2026-11-20)

1. Split three ways: G3.9 points, G3.10 routes, G3.11 the Overlay
   Manager.
2. The store comes first, so points are kept from the start and R&B
   lines stop being lost at quit.
3. The first palettes are 2525C's four affiliations and Spot Map; the
   others can follow as their own PRs.
4. On the Mac a right-click menu stands in for the radial menu, and a
   click opens an inspector beside the map; a point drags to move.

### G3.9a — map items kept across launches (2026-11-21, branch `g3/map-items-store`)

#### What changed

- **`MapItemStore`**: 5.5's StateSaver table, `cotevents` (uid, type,
  event, visible, lastUpdateTime, queryOrder), one row per uid, loaded
  by query order (routes 2, jump points 1, the rest 0) and then as first
  saved. Application Support/macTAK/`statesaver.sqlite`, or
  `statesaver-<suite>.sqlite`, as the chat history. Left out:
  `point_geom` (SpatiaLite) and `json_serialized` (always empty for CoT).
- **`MapItemArchive`**: the StateSaver's listener and publisher.
  `ServerConnections` hands it every archived item as it is now, after
  any change to the markers, lines, contacts or self position (coalesced
  to the main queue's next turn), and only what changed is written; what
  is gone is removed. At launch the kept events go back through the
  importers, and the deferred ones are tried again last. Taking them
  back writes nothing. `stop` writes once more before it clears the
  markers, then stops writing until `start` takes them back.
- **What is archived**, as 5.5 marks it:
  - every line the R&B tool makes (5.5 makes it persistent)
  - a received line or marker that came with `<archive/>`
    (`ArchiveDetailHandler`); once archived, it stays so.
- **An archived marker never goes stale** and isn't removed by time (5.5
  sets no `autoStaleDuration` on one). A delete task without
  `<__forcedelete>` leaves it alone.
- **A line's CoT carries `<archive/>`** when it is kept, sent or stored,
  as `ArchiveDetailHandler` writes it. G3.8d's sends left it out, so a
  5.5 peer didn't keep a macTAK line across its own restarts.
- **`RangeBearingLines.restore`**: returns DEFERRED while a marker the
  line names isn't in yet. A restored line is shown as received unless
  its creator is this client.
- **`SQLiteDatabase`**: the SQLite plumbing `ChatStore` had, now shared
  by both stores.

#### Kept as 5.5 has it

- A line is stored as its u-rb-a event. An end tied to a contact or the
  self marker is written as a place (`isEndpointSerializable`), so after
  a relaunch that end is fixed where it was.
- A line tied to a marker that wasn't kept comes back with that end
  fixed where the marker was.
- Stored units are 5.5's defaults: a line here keeps no units of its
  own, and the label follows the Units preferences.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `MapItemArchiveTests` (6) | a line tied to a kept marker survives a relaunch, still tied; a line stored before its marker is tied on the deferred try; unarchived items aren't kept; deletes leave the store; `stop` keeps what it clears; changes are written unasked |
| A/B: no deferred retry | the deferred test fails |
| `MapItemStoreTests` (5), `CotMarkerStoreTests` (+2), `RangeBearingReceiveTests` (+3), `RangeBearingEventTests` | pass |
| `make test-app` | 181 tests pass, 1 skipped (Apple's geocoder, network) |
| `make lint` | passes |

### G3.9b — the Point Dropper (2026-11-23, branch `g3/point-dropper`)

#### What changed

- **`PointNaming`** (MacTAKCot): 5.5's `genCallsign` (prefix by type,
  then the day of the month and `HHmmss` in this Mac's time zone:
  `R` for a-h (`civ_tgtPrefix`), `F`, `U`, `N`, `S` for Spot Map, `MED`;
  else, or with `legacyPointDropNaming`, the device callsign),
  `placePoint`'s `.count` de-duplication, and `getCount` (the lowest
  unused n for "<prefix> n", with Java's `split(" ")` and `parseInt`).
- **`PointKind` and `PlacedPoint`** (MacTAKCot): 2525C's four
  affiliations with the default subtype Ground (`a-?-G`, iconsetpath
  `COT_MAPPING_2525C/a-?/a-?-G`) and Spot Map's eleven colours
  (`b-m-p-s-m`, iconsetpath `COT_MAPPING_SPOTMAP/b-m-p-s-m/<signed
  colour>`); a placed point's CoT is MarkerCreator's (archive, readiness
  true, how `h-g-i-g-o`, colour white unless Spot Map's, stale a year on)
  with the details 5.5 reads back for its icon and name (`contact`,
  `status`, `archive`, `color`, `usericon`). G3.9d writes it field by
  field.
- **`PointDropper`** (MacTAKComms, on `ServerConnections`): the tool.
  It stays on, one point per click; a click on a marker, contact or the
  self marker places the point at that item (`Tool.findPoint`); a click
  on a point placed here since launch places nothing (5.5 opens its
  radial there: G3.9c). Points go into the `CotMarkerStore` as their own
  CoT, archived, so they draw and are kept as any archived marker.
- **Names**: 2525C points are made unique among the same-type points
  placed here since launch (5.5's User Objects groups; restored and
  received points sit in its CoT groups and don't count). Spot Map dots
  are "<abbr> n" by `getCount` over every Spot Map point, received
  included, then made unique among them.
- **`CotMarkerStore`** takes Spot Map points (`SpotMapImporter`), never
  stale whether archived or not (`isAtakSpecialType`).
  **`MarkerIcons`** draws one as `reference_point.png` in its `<color>`
  (`SpotMapIconAdapter`), white when it has none.
- **App**: a Point Dropper toolbar button with the 2525C and Spot Map
  palettes; the prompt with Done (Esc) at the top of the map; clicks go
  to the dropper while it runs, else to the R&B tool; starting one tool
  ends the other. A change to the markers redraws at once, not at the
  next tick.

#### Not yet (5.5 has them)

Long-press coordinate entry, double-click R&B entry, the recently-added
list, custom naming, the 2525C subtypes and type picker, Spot Map's
label-only and custom colours, a settings toggle for
`legacyPointDropNaming` (the key is read from the settings suite).

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `PointNamingTests` (9) | genCallsign prefixes, legacy naming, time zone; `.n` de-duplication; getCount gaps, case, edited titles, word counts, empty prefix; Java split; palette types and paths; the placed point's CoT |
| `PointDropperTests` (11) | tool off/on, archived and never stale, `.n` among points placed here only, Spot Map numbering over all Spot Map points, clicks on items, no point on a point placed here, a placed point survives a relaunch, the legacy key read from settings |
| A/B: no de-duplication, unsorted getCount | the naming and dropper tests fail |
| `make test-app` | MacTAKCommsTests 192 pass, 1 skipped (Apple's geocoder, network); MacTAKCotTests 72 pass |
| `make lint` | passes |
| Hand check (owner, 2026-11-23) | passes: palettes, names (`R.<day>.<HHmmss>`, `.1` in the same second, `W 1`/`W 2`), drop on an item, one tool at a time, points back after a relaunch |

### G3.9c — editing points (2026-11-23, branch `g3/point-edit`)

#### What changed

- **A right-click menu** (or control-click) on a CoT marker stands in for
  5.5's radial (`menus/a-?.xml`, `b-m-p-s-m.xml`): Details, Send…, Range &
  Bearing from Here (5.5's pairing line), Move, Delete…. Move is off for
  a machine-generated marker (`how` `m-g`, MarkerImporter's movable).
  Delete asks first, as `RemoveBroadcastReceiver` does, and removes the
  marker here only; nothing is sent.
- **The inspector** beside the map stands in for the details drop-down
  (`CoTInfoView`, `SpotMapPointDetailsView`): a click on a marker opens
  it, a click on the map closes it. It edits the name (`<contact
  callsign>`; empty or the uid is ignored), the affiliation (an atom that
  isn't `m-g`: the type's second letter, the iconset path left as 5.5
  leaves it), the colour (5.5's `ColorPalette`, shown when the marker has
  an iconset path) and the remarks (`<remarks>`, trimmed; empty removes
  it), and shows where it is in the Units format, its altitude and
  address. Its buttons are the menu's.
- **Move**: the next click places the marker (on the map, or at another
  item's point); a marker also drags to move while no tool runs. A press
  that doesn't drag is still a click.
- **Every CoT marker edits**, received ones too, as 5.5's MarkerImporter
  makes them editable and removable; contacts and the self marker have
  menus of their own in 5.5 and get none here yet.
- **`CotMarkerStore`** keeps each marker's last event; `edit` changes it
  and reads the marker back from it, keeping its timing and, when it was
  archived, the kept copy (so edits survive a relaunch). A newer event
  heard for it replaces the edit, as in 5.5.
- **`ServerConnections.share(marker:)`** sends a marker as it is now,
  edits included, timed now with its stale as long after as it was; G3.9d
  writes it field by field.
- **One tool at a time**: the R&B tool, the Point Dropper and Move each end
  the others. With the dropper on, a click on a point placed here opens
  its inspector (5.5 opens its radial).
- **`MetalView`**: `grabsItem`/`onItemDrag` (a press on a marker that
  drags moves it, not the map) and `contextMenu` (right-click and
  control-click).

#### Not yet (5.5 has them)

Coordinate entry for Move (`mgrs_entry_submenu`), the radial's other
buttons (breadcrumbs, 9-line, tasking, compass, polar coordinates, label
toggle, danger close), the 2525C type picker, Spot Map's label-only
switch, attachments, menus for contacts and the self marker, sending a
delete for a removed point.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `PointEditorTests` (11) | the inspector's edits change the kept CoT; empty and uid names ignored; Move takes the next click (not onto itself); a drag moves; `m-g` doesn't move or change affiliation; received markers edit until a newer event; delete closes the inspector and a move; only CoT markers inspect; R&B from a point; a sent point timed now with its edits; edits and deletes survive a relaunch |
| A/B: no kept copy on edit, `m-g` moves | the editor tests fail |
| `make test-app` | MacTAKCommsTests 203 pass, 1 skipped (Apple's geocoder, network) |
| `make lint` | passes |
| `make app` | builds; brew pins, bundle and licence checks pass |
| Hand check (owner, 2026-11-23) | passes: the right-click menu and each action (Delete asks first), the inspector's name, affiliation, colour and remarks, Move by click and by drag (the map still pans), R&B from a point, edits and deletes kept after a relaunch |

### G3.9d — points as 5.5's CoT (2026-11-23, branch `g3/point-cot`)

#### What 5.5 does (read at the pin)

- **A placed point is written by `CotEventFactory.createDefaultEvent`**
  (a `Marker` exports only KML, KMZ, packages, GPX and OGR itself): the
  point, type, uid, the `how` meta, access from `AccessUtils` (Undefined),
  version 2.0, stale a year on; `<status readiness>` and `<archive/>`; then
  `CotDetailManager.addDetails`: the kernel's handlers (nothing for a point:
  no group, no `milsym` on a palette drop), then the app's, held in a
  `HashSet` and so run in no set order, then the marker handlers (`uid` only
  for self) and `OpaqueHandler`.
- **What those handlers write for a dropped point:** `<contact callsign>`;
  `<precisionlocation>` from the point's `GeoPointMetaData`
  (`inverseWithElevation`: altsrc is `ElevationManager`'s result type, or
  `???`; no geopointsrc); the parent `<link uid type relation="p-p"
  production_time parent_callsign>` and `<creator uid type callsign time>`
  from `setAuthorInformation` (the device type, not the self type);
  `<archive/>` a second time (`ArchiveDetailHandler`); `<usericon
  iconsetpath>`; `<color argb>`. `<remarks>` once it has remarks,
  `<__address>` while it is where its address was looked up.
- **`MarkerImporter` on an update:** point, type and `how` replace the
  marker's; each detail present goes through its handler; a detail left out
  leaves the metadata it set, so it is kept. `setPoint` replaces the
  `GeoPointMetaData`, so the old precisionlocation goes; an address stays
  in the metadata but isn't shown or sent once the point has left its
  `locationHash`. Late events are only dropped with a developer option
  (`mapitemimporter.ignore-late-cot`, off).

#### What changed

- **`PlacedPoint`** (MacTAKCot, now its own file) writes a dropped point
  field by field: `status`, `archive`, `contact`, `precisionlocation`, the
  parent `link`, `archive` again, `creator`, `usericon`, `color` (the
  handlers in their registration order). **`SourcedPoint`** is a place with
  its precisionlocation; `.clicked` is a map click's (altsrc from the
  elevation data, else `???`).
- **`Author`** (MacTAKCot): `setAuthorInformation`'s values with
  `creatorDetail` and `parentLink`; it replaces `RangeBearingEvent.Creator`.
- **`PointEdits`**: a move sets the point's precisionlocation too and drops
  an `<__address>` it has left (`AddressDetail.sameLocation`, the
  `locationHash`); `setAddress` and `address`.
- **`CotMarkerStore`**: an update keeps the details it leaves out, but not
  the old precisionlocation, nor an address for a place the marker has left
  (MarkerImporter); an archived marker is kept with them.
- **One `locate`** in `ServerConnections` for the Point Dropper and Move: the
  ground with its altitude source (`ServerConnections.elevation`, set by the
  app from the engine; `MapLocator` since the gate audit: `EngineBridge.altitudeSource`, `MapPick.altitudeSource`
  in Java), a marker, contact or the self marker with its own
  precisionlocation. Dropped points carry this client as author.
- **The inspector's Address** has Look Up: the chosen geocoder's address for
  the point, kept only if the point hasn't moved meanwhile (5.5's address
  pane does this for a point with no text).

#### Not as 5.5

- **A received marker is sent on as it was heard**, with the edits made
  here. 5.5 rebuilds its CoT from the metadata its handlers kept, so it drops
  what they don't keep (a `<remarks>` source or time, say) and adds what
  they write (a parent link to the first author).
- **Cleared remarks remove `<remarks>`**; 5.5 keeps an empty remarks meta and
  sends `<remarks/>`.
- **A moved point loses its address for good**; 5.5 keeps it and sends it
  again if the point goes back within 1.1 m.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-cot-golden` | the kernel writes all 20 fixtures as expected, 2 new: a hostile point with no elevation data, and a Spot Map dot on DTED1 with remarks and an address (`cot-golden/point`) |
| `GoldenTests.testPlacedPointsAreWhatTheKernelBuilds` | the Swift leg holds `PlacedPoint` and the edits to the same files, and the palette to each spec's type and colour |
| A/B: `parent_callsign` changed in an expected file | both legs fail (the kernel's: "FAIL: 1 of 20") |
| `PointCommsTests` (1, new) | two `ServerConnections` on `fake-cot-server.py`: A's dropped point reaches B with its name, type, icon, colour, altitude, remarks, address, altsrc and author, archived, every detail A sent; moved and sent again, B moves it, keeps its remarks and drops the address. Passed 4 of 4 |
| `PointCotTests` (5, new) | an update keeps what it leaves out (not the old precisionlocation, nor an address it has left); an archived one is kept so; a move says where its place came from and drops an address it has left; an address is kept only for where the point is; a dropped point's altsrc, author and parent link, and the self marker's precision when dropped on it |
| A/B: no update rule, a move keeping the address | the store and comms tests fail |
| `make test-app` | MacTAKCotTests 73, MacTAKCoreTests 14, MacTAKCommsTests 209 pass (1 skipped, Apple's geocoder, network) |
| `make lint` | passes |
| `make app`, `make test-app-bundle` | builds; brew pins, bundle and licence checks pass; the bundle's JVM finds `altitudeSource` |

### G3.9's gate audit (2026-11-23, branch `g3/points-cleanup`)

The owner asked for a clean-code audit of the G3.9 gate. Both gates hold
and run in CI's shell-compile job (`make test-app`): an R&B line survives
a relaunch (`MapItemArchiveTests`; placed points in `PointDropperTests`
and `PointEditorTests`), and a dropped point reaches the other client
(`PointCommsTests`). Each was A/B'd in its PR.

#### What the audit found, and what changed

- **The kernel leg of the point golden is not an independent oracle for
  the detail list.** `CotOracle.pointEvent` writes the details in Java in
  the handlers' order, as `PlacedPoint` does: 5.5's handlers
  (`CotDetailManager`) need a `MapView`, so they don't run headless. The
  leg holds the envelope, serialisation, escaping and time format to the
  kernel's `CotEvent`; which details a point carries is one reading of
  5.5, written twice. `selfEvent` has the same limit. Recorded here; no
  code change.
- **`locate` had no test of its own.** It was a closure in
  `ServerConnections.init`, and the tools' tests use a stand-in
  (`Locating.swift`), so a marker's own precisionlocation and a contact's
  were never checked. It is now **`MapLocator`** (MacTAKComms,
  `ServerConnections.mapLocator`), which also holds the engine's
  `altitudeSource` in place of the `ElevationSource` box.
  `MapLocatorTests` (6) cover every branch; A/B: a marker or contact
  located without its precision fails two of them.
- **The inspector's Look Up belonged to the view, not the point.**
  Switching points during a lookup left the new point's button on
  "Looking Up…" and showed the old lookup's failure under it (the address
  itself was safe: `setAddress` checks the uid and the place). The lookup
  and its problem now carry the uid they are for. A SwiftUI view, so no
  test; owner hand check passed (2026-11-23).
- **`MapItemArchive.restore` counted an event deferred twice as taken.**
  It now counts only `.taken`, as its doc says
  (`testRestoreCountsOnlyWhatWasTaken`, which fails with the old count, 3
  for 2). The app doesn't use the count.
- **The colour as Android's signed int** was spelled out at three sites;
  it is `UInt32.androidColor` (MacTAKCot).
- **`PointEditor.click`** located the click twice; it now locates once.

Not changed: `hae == CotPoint.unknown` is spelled out at six sites, five
of them older than G3.9; it goes with the G3 clean-code audit.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-app` | MacTAKCommsTests 216 pass (1 skipped, Apple's geocoder, network); 7 new |
| A/B: restore's old count; a marker and a contact without precision | 3 tests fail |
| `make lint` | passes |

## G3.10 — routes (plan approved 2026-11-23)

Routes are the second of the three milestones G3.9's plan split out
(§G3.9). Started 2026-11-24, done 2026-11-25 (#257, #258, #259).

### What 5.5 does (read at the pin)

- **A route is a `b-m-r` event** written by `EditablePolyline.toCot` and
  `Route.toCot`: how `h-e`, stale a day after time, version 2.0. Each
  point is a `<link>` in order, with `point`; a waypoint or control point
  also has `uid`, `type`, `relation="c"`, `callsign` and `remarks`.
  Waypoints are `b-m-p-w`; control points are `b-m-p-c`, shape points
  with no label. A closed route repeats its first link.
- **The event's own point is never set.** `EditablePolyline.toCot` says
  "set the point to the first waypoint" and doesn't, so the point stays
  the kernel `CotEvent`'s default, `CotPoint.ZERO`: 0, 0, with hae, ce
  and le unknown. macTAK writes the same.
- **`link_attr`** carries the rest: `color` (Android's signed int),
  `stroke`, `style`, `type` (transport, On Foot by default), `method`
  (Driving), `direction` (Infil), `routetype` (Primary), `order`
  (Ascending Check Points), `planningmethod` and `prefix`. Then
  `CotDetailManager` adds the details its handlers write for a route
  (`archive`, `creator`, `remarks`, the stroke details, `contact`, …);
  **a** lists them handler by handler.
- **Reading** is `RouteImporter`: a missing `link_attr` value takes the
  defaults above; a link with no `uid` or `type` becomes a control
  point; a route with fewer than two points is refused.
- **Naming:** a new route is `Route n`, skipping names in use. The ends
  are named by method and direction (`getFirstWaypointName`,
  `getLastWaypointName`): infil starts at SP; exfil starts at VPU when
  driving, TGT otherwise; both after the route's title. Infil ends at VDO
  when driving, TGT otherwise; exfil ends at EP. The waypoints between
  are the prefix (`waypointPrefix`, CP by default) and a number,
  ascending or descending with `order`. `fixSPandVDO` renames them after
  every edit, except a waypoint the user named (`isAutomaticName`).
- **Making and editing** is `RouteEditTool`: the first tap places a
  waypoint, later taps control points; a long press or a tap on a marker
  places a waypoint. Points drag to move; a point's radial menu makes it
  a waypoint or control point, renames or deletes it. The Route Manager
  lists routes; a route's details drop-down sets its name, colour,
  method, direction, type, order and prefix, and sends it.

### The PRs

| PR | Branch | What | Gate |
|---|---|---|---|
| **a** (#257) | `g3/route-cot` | the route model and its CoT, field by field as `Route.toCot`, read as `RouteImporter`; 5.5's naming; a route store in `ServerConnections`, archived, removed by a force delete | golden test against the kernel; the naming rules in tests against 5.5's; a route survives a relaunch; **one client's route on the other's map** (CI comms leg) |
| **b** (#258) | `g3/route-draw` | routes on the map: one line per route in its colour, width and line style, waypoints labelled, control points hidden (leg distances moved to **c**: §G3.10b) | route pixels as a CI render step |
| **c** (#259) | `g3/route-edit` | a route tool in the toolbar; right-click menus for a point and the line; drag to move; a route details inspector, with its leg distances; Send… (§G3.10c) | model tests; hand check (owner) |

Then a docs PR, as after each milestone.

Not in G3.10: navigation and cues, the route planners, the elevation
profile, route-around regions, GPX and KML export, the Route Manager
list (G3.11), routes embedded in markers (`_route`,
`MarkerIncludedRouteDetailHandler`).

### Decided with the plan (owner, 2026-11-23)

1. A click places a control point (the first click a waypoint),
   ⌥-click a waypoint, and a click on a marker a waypoint on it.
2. 5.5's Route Manager list goes to G3.11 with the Overlay Manager;
   G3.10 has only the route details inspector.
3. Routes embedded in markers (`_route`) are out.
4. The kernel leg of the golden test writes the details in Java, as the
   point golden does (§G3.9's gate audit): 5.5's handlers need a
   `MapView`.

### G3.10a — routes as 5.5's CoT (2026-11-25, branch `g3/route-cot`)

#### What 5.5 does, beyond the plan's reading

- **The transport type follows the method.** `setRouteMethod` sets it:
  "On Foot" for Walking and Swimming, "Vehicle" otherwise. A new route
  is Driving, so "Vehicle". The importer's "On Foot" default is
  overwritten too, because it calls `setRouteMethod("Driving")` right
  after it. A received `type` stays only when `link_attr` has no
  `method`.
- **Every point is a marker with a uid.** Control points are
  `ControlPointMapItem`s, so their links carry uid, `b-m-p-c`,
  relation c, and an empty callsign and remarks, as takcot's
  `examples/Route.cot` shows. A link of another type is the map item
  with that uid when there is one. Otherwise it becomes a control point.
- **Details for a route**, handler by handler: `contact` (the title);
  `precisionlocation` (`Shape.getCenter`: the average of the points,
  with the altitude source that `getElevationMetadata` looks up there,
  else `???`); `remarks` (only when set); `archive`; `creator`
  (`RouteCreationDialog` calls `setAuthorInformation`); `color value`
  (a shape's colour is `value`, not `argb`); `labels_on value='false'`;
  `strokeColor`, `strokeWeight`, `strokeStyle`; and
  `<__routeinfo><__navcues/>`, written by `NavigationCueHandler`
  (registered by `RouteMapComponent`; it has no cues). No parent link:
  `LinkDetailHandler` only handles point items. The kernel's handlers
  (bullseye, milsym, group) add nothing.
- **"Route n" counts every route.** n starts at one more than the
  number of routes there are, and goes up past names already in use.
- **Ends are fixed when a route is added to the map.** The receiver runs
  `fixSPandVDO` on `ITEM_ADDED`, so a received route also gets waypoint
  ends and automatic names. Waypoints between the ends count down from
  n−2 when Descending. A name the user gave still takes its number.
- **A link attribute that doesn't parse.** If `link_attr color` isn't
  an int (`Integer.parseInt`), the import fails. `stroke` and `style`
  are logged and ignored. A method, direction, type or order 5.5
  doesn't know is ignored. The stroke details then override the
  `link_attr` values (white, 6.0 or solid when a value doesn't parse).

#### What changed

- **`Route`, `RoutePoint`** (MacTAKCot/Routes): the model, with 5.5's
  enums, defaults and naming rules: `newTitle`,
  `firstWaypointName`/`lastWaypointName`, `isAutomaticName`
  (Character.isDigit: any Unicode decimal digit), `nameWaypoints`
  (validateWaypointNamesNoSync), `fixEnds` (fixSPandVDO(true)), and
  `center` (computeAverage, which handles a route that crosses the
  antimeridian).
- **`RouteEvent`**: `make` writes the route field by field as
  `Route.toCot` does, with the handlers' details in their registration
  order. `read` reads it as `RouteImporter` does, onto the route that
  already has the uid. `decimate`/`parsePoint` are the kernel's
  `CotPoint.decimate` and `GeoPoint.parseGeoPoint`.
- **`Routes`** (MacTAKComms): the route store. `add` makes a "Route n"
  with this client as author and fixed ends. `update` renames the
  waypoints. `receive` takes b-m-r events and force deletes. `restore`
  marks a route as received unless this client made it.
- **`ServerConnections.routes`**: routes are received from commo, kept
  in the `MapItemArchive` (every route is archived), and restored
  after the markers (b-m-r has query order 2). `share(route:)` sends
  one. Routes are watched for changes like the lines.
  `MapLocator.elevationSource(at:)` looks up the centre's altitude
  source; this happens only when a route is written, so the archive's
  change check (its signature) needs no engine call.

#### Not as 5.5

- **A received route is rebuilt from the model** when it is sent on or
  stored, as R&B lines are. Details macTAK doesn't model (other
  handlers' details, nav cues) are not kept.
- **An updated route is renamed the same way as a new one.** 5.5 runs
  `fixSPandVDO` only on `ITEM_ADDED`. On an update it runs `setPoints`
  with refreshes off, which can leave automatic names that skip
  validation until the next edit. macTAK fixes ends and names on every
  route it takes in.
- **A waypoint on a route doesn't move the map marker with its uid.**
  5.5's `createMarker` moves an existing waypoint marker to the link's
  point. Since G3.10b a waypoint whose uid is a marker here draws as
  that marker.
- **Changing a control point's name.** `fixSPandVDO` renames the old
  end point after it has been replaced. For a control point, that point
  shares `cpMeta` with every other control point on the route. Read
  literally, this would rename all of them. takcot's example shows them
  with empty names, so macTAK keeps them empty.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `make test-cot-golden` | the kernel writes all 22 fixtures as expected, 2 of them new (`cot-golden/route`): a new Driving/Infil route with a control point and an altitude; a Walking/Exfil/Descending route, red, dashed, weight 5, with remarks, a waypoint the user named, and `???`. Each link's point is the kernel's own `CotPoint.decimate` |
| `GoldenTests.testRoutesAreWhatTheKernelBuilds` | the Swift leg builds the same routes with only the user's names, lets the naming name the rest, and checks each name and the transport against the spec |
| `RouteNamingTests` (11, new) | "Route n"; the end names for each method and direction; automatic names; ascending and descending numbering; a user name kept while still taking its number; renaming on title and method changes; another map item isn't a waypoint; fixEnds; transport by method |
| `RouteEventTests` (12, new) | the importer's defaults; what `link_attr` sets and ignores; a non-numeric colour and fewer than two points are refused; a link with no uid or type becomes a control point; another type, missing here, becomes a control point; stroke details override `link_attr`; an update keeps what it leaves out; write then read gives the same; decimate; the centre |
| `RoutesTests` (9, new) | a new route; an update renaming waypoints; routes heard (added, updated, unnamed, given waypoint ends, refused); only a force delete removes one; restore as mine or received; **a route survives a relaunch** (the marker it runs through comes back first, the stored event has the centre's altsrc) |
| `RouteCommsTests` (1, new) | **one client's route on the other's map**: two `ServerConnections` on `fake-cot-server.py`; A's route reaches B with its uids, types, names, places, line, details and author. Renamed and sent again, it is updated in place |
| A/B | an expected callsign changed: both legs fail ("FAIL: 1 of 22"). Descending numbering starting one higher: naming and golden tests fail. No `routes.receive` in `handle`: the comms test times out. Routes left out of the archive: the relaunch test fails |
| `make test-app` | MacTAKCotTests 97, MacTAKCoreTests 14, MacTAKCommsTests 226 pass (1 skipped, Apple's geocoder, network) |
| `make lint` | passes |

### G3.10b — routes on the map (2026-11-25, branch `g3/route-draw`)

#### What 5.5 draws, read at the pin

- **One line per route** (`GLPolyline` over the `EditablePolyline`):
  the route's colour, its stroke weight, never closed. The basic line
  style is `GLPolyline.refreshStyle`'s: solid; dashed, a stipple of
  `0x3F3F`; dotted, `0x0303`; outlined, a black stroke two pixels wider
  under the line. A route's `strokeStyle` is the basic line style
  (`Shape.setStrokeStyle` redirects to `setBasicLineStyle`). A new route
  is solid.
- **The line's label is the route's title** (`EditablePolyline.setTitle`
  calls `setLineLabel`). `GLPolyline.validateLabels` draws it only while
  `labels_on` is set, and a new route has it off.
- **Waypoints are markers** of type `b-m-p-w`, so they draw
  icon_filters.xml's `icons/gugpgpow------.png`. `Route` sets each
  waypoint's `color` meta to the route's colour, which tints the icon.
  The label is the waypoint's name.
- **Control points draw nothing**: `ControlPointMapItem` is
  `setVisible(false)`.
- **No leg distances on the map.** The plan listed them for **b**, but
  5.5 sets no segment labels on a route (`Polyline.setLabels` is never
  called for one). The distances between waypoints are
  `Route.getRouteDetails`, which the route details' waypoint list shows
  (`RoutePlannerView`). They move to **c**, with the inspector.
- **A marker on the route is where it is now.** The route holds the
  marker itself, so the line follows it.

#### What changed

- **`RouteGraphics`** (MacTAKComms): what a route draws, from the model.
  The line has uid `mactak-route-<id>`, every point in order, the colour,
  the weight as its width, the style, and the title as its label when
  labels are on. A point that is another map item is placed where that
  item is now. Fewer than two points draw no line. Each waypoint draws
  the `b-m-p-w` icon (through `MarkerIcons`, so tinted as 5.5 tints it)
  with its name.
- **The engine draws 5.5's line styles.** `MapMarkers.putLine` takes a
  style, and `lineStyle` builds `GLPolyline.refreshStyle`'s stroke for
  it. `EngineBridge` (Java and Swift) passes it through; R&B lines stay
  solid with their arrow.
- **`MapMarkerSync`** draws every route: waypoints join the markers, and
  the route's line joins the R&B lines, both sent only when they
  change. The app refreshes the map when the routes change.
- **5.5's `gugpgpow------.png`**, copied from the pin into the engine's
  assets (`dev/g2/render/resources/assets/icons`), as G3.7c copied its
  six icons.
- **The render harness** gains `--polyline` (any number of points, a
  colour, a style and a width) and `--expect-run`: of the pixels on the
  straight run between two ground points, a given share must be a given
  colour, within a given tolerance. A single pixel can't tell a dashed
  line from a solid one, or an outlined line from a plain one. The share
  of a run can.

#### Not as 5.5

- **A click goes through a waypoint**, to the ground under it, until
  **c** gives waypoints their menus. 5.5 opens a waypoint's radial menu.
- **A waypoint whose uid is a marker here draws as that marker.** 5.5's
  `RouteImporter.createMarker` takes the existing marker as the waypoint
  (§G3.10a); here the marker keeps its own icon and label.
- **No `minRenderScale` or label resolution limits.** The title label,
  when on, draws at every scale; the engine hides it where it doesn't
  fit, as it does R&B labels.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `routes.sh` (new; CI render step "Render a route in 5.5's line styles") | at 2 m a pixel: the green route's two legs are 98% and 100% green; 29% of the run just west of SP is the waypoint icon's green, and 0% east of the control point; 62% of the dashed red line is red (the rest are gaps); 11% of the run across the outlined blue line over a white one is the dark edge. With the lines solid, no waypoint icons and an icon on the control point, those four checks fail: 100% red, 0% dark, 0% and the control point's icon. With nothing drawn, both legs fail |
| `RouteGraphicsTests` (8, new) | the line through every point in its colour, weight and style; a new route white, solid, 3 wide; the four styles and an unknown one; the title label only with labels on; waypoints in the route's colour with their names, control points not drawn; a marker on the route where it is now; fewer than two points, no line; an unnamed waypoint, no label |
| A/B | `MapMarkers.stroke` drawing every style solid: `routes.sh` fails on the dashes (100% red) and the outline (0% dark) |
| `lines.sh` | still passes: R&B lines draw as before |
| `dev/g2/shell/run.sh` | the shell's `EngineBridge` resolves the new `putLine` signature and renders |
| `make test-app` | MacTAKCotTests 97, MacTAKCoreTests 14, MacTAKCommsTests 234 pass (1 skipped, Apple's geocoder, network) |
| `make lint` | passes |

### G3.10c — making and editing routes (2026-11-25, branch `g3/route-edit`)

#### What 5.5 does, read at the pin

- **The route tool** is `RouteEditTool`, started on a new route
  (`getNewRoute`: "Route n", the `waypointPrefix`) or on an existing one
  (`edit_route`). A tap on the map adds a point at the end: a waypoint
  when the route is empty, else a control point (`MAP_CLICK`). A long
  press adds a waypoint (`MAP_LONG_PRESS`). A tap on a marker adds a new
  waypoint at its point (`ITEM_CLICK` on a `PointMapItem`), not the
  marker itself. A tap on the route's own point opens its menu instead.
- **Ending the tool** (`onToolEnd`): a route with two points or more gets
  `fixSPandVDO` (its ends made waypoints, its waypoints named); one with
  fewer is removed. Undo takes back the last edit action and then runs
  `fixSPandVDO(false)`.
- **The menus.** Outside editing, a waypoint (`b-m-p-w.xml`) has Details
  and Edit, and the line (`b-m-r.xml`) has Delete, Details (with Send),
  Edit, the label toggle and more. While editing, the line has
  `route_line_menu` (insert a waypoint or a point where it was touched,
  after the segment hit: `ROUTE_INSERT_WAYPOINT` and `insert_vertex`),
  and a point has `route_corner_menu` (delete the vertex, make it a
  waypoint by `RouteExchangePointAction`, move). A waypoint that is
  removed becomes a control point where it was (`Route.removeMarker`).
- **While a route is editable** every point draws a vertex,
  `polyline_vertex_cropped`, `ceil(max(4, weight) * 3)` pixels across
  (`GLEditablePolylineFeature`), and points drag to move.
- **The route details** (`RoutePlannerView`): the name, the colour, the
  line style (`line_styles`), the weight (a slider up to 24), the
  method, direction, type and order (`RouteCreationDialog`'s dialog:
  choosing Exfil also picks Descending, Infil Ascending), the remarks,
  and the waypoint list (`Route.getRouteDetails`). Each row is a
  waypoint ("Wpt#n" without a name) with the distance from the waypoint
  before, through its control points. The distance is in km when the R&B
  range units are metric, else NM for flying and watercraft and miles for
  the rest, always in that one unit (`SpanUtilities.format`). The climb
  from the waypoint before is shown only when both altitudes are known
  and it goes up ("+ n ft"). The totals are the line's length in the
  range units' own way (`formatType`) and the highest point less the
  lowest. Delete asks first ("Delete route: …").

#### What changed

- **`RouteEditor`** (MacTAKComms) is the tool and the details' edits.
  - `begin` makes "Route n" and edits it; `edit` edits a route; `end`
    runs 5.5's `onToolEnd`.
  - `click` follows 5.5's rules, with ⌥-click for the long press. A
    click on another route's waypoint or control point adds a waypoint
    there.
  - `undo` undoes one change at a time, and a whole drag is one step.
  - The menus' changes (`makeControlPoint`, `makeWaypoint`,
    `deletePoint`, `insert`) apply only to the route being edited.
  - `update`, `toggleLabels` and `delete` serve the inspector, for any
    route.
- **The route model's edits** (`Route.insert`, `removePoint`,
  `makeControlPoint`, `makeWaypoint`, `movePoint`, `renamePoint`,
  `setDirection`) and **`RouteDetails`** (the rows and totals, their
  text). `RangeBearingText.fixed` is `SpanUtilities.format` into a single
  unit.
- **`RouteHit`** says which route line a click is on. The engine gives
  only the ground under a pixel, so the app measures its click radius
  (8 points) as metres on the ground beside the click, and `RouteHit`
  finds the nearest segment on a local flat plane.
- **The app:**
  - a Route button in the toolbar, and a prompt with Undo (⌘Z) and Done
    (Esc);
  - right-click menus for a waypoint, for a control point while its route
    is being edited, and for the line;
  - a click on a waypoint or a line opens the route inspector, which
    shares the side column with the point inspector;
  - Send… uses `share(route:)` and `SendItemSheet`;
  - starting the route tool ends the other map tools, and starting one of
    them ends the route tool.
  - the Point Dropper, R&B and Move take a click on a route's point as the
    ground where that point is (5.5's `findPoint` on a waypoint); their
    stores know markers, not route points.
- **`MapMarkerSync`** draws the edited route's control points as
  vertices and keeps each route line's points for the hit test.
  Waypoints can now be clicked; in **b** a click went through them.
- **5.5's `polyline_vertex_cropped.png`** is copied from the pin into the
  engine's assets.
- **A route still being drawn, under two points, isn't archived.** 5.5
  removes such a route when the tool ends.

#### Not as 5.5

- **⌥-click stands in for the long press**, and right-click menus stand
  in for the radial menus (owner's decision 1, §G3.10).
- **The line doesn't drag as a whole**, and there is no draw mode
  (freehand segments). Only points drag.
- **The other routes aren't dimmed** while one is edited
  (`dimRoutes`).
- **Clicking the line being edited does nothing.** 5.5 opens its menu on
  a tap; here a right-click does.
- **The leg distances use the route's own points.** The line follows a
  marker on the route (§G3.10b), but the inspector's distances don't yet.
- **The inspector's weight slider starts at 1**, not 0, so a route can't
  be made invisible.
- **No creation dialog.** 5.5's route toolbar can ask for a planner
  first; the planners are out of G3.10.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `RouteEditorTests` (23, new) | a new route is "Route n" under the tool; the first click a waypoint and the rest control points; ⌥-click a waypoint; a click on a marker a new waypoint at its point; on the route's own point nothing; on another route's point a waypoint there; ending names the ends (SP, VDO) or, under two points, removes the route; starting again ends the route before; editing extends a route. Undo, and a drag as one undo step. Only the edited route drags. The menus: a waypoint becomes a control point and back (a new uid), delete, insert after the segment hit, and nothing on a route not being edited. The inspector: only a route that exists; an undo step only while editing; delete lets go of the route; labels toggle. A line hit: the nearest within the radius, its segment, none beyond the radius or for a single point |
| `RouteDetailsTests` (13, new) | a row per waypoint, each leg through its control points; a marker on the route adds distance only; the line where it is now; "Wpt#n"; a climb only with both altitudes, going up; the totals; legs in km, mi or NM, never m or ft; `SpanUtilities.format`'s decimals; climbs in feet; the edits rename waypoints, a named waypoint keeps its name; Exfil picks Descending (VPU, CP2, CP1, EP) |
| `RouteGraphicsTests` (+1) | while edited, control points are vertex markers `ceil(max(4, weight) * 3)` across, and waypoints keep their icon |
| `make test-app` | MacTAKCotTests 110, MacTAKCoreTests 14, MacTAKCommsTests 258 pass (1 skipped, Apple's geocoder, network) |
| `make lint` | passes |
| `make app` | the bundle carries `polyline_vertex_cropped.png`; the app starts and runs with a fresh settings suite |
| Hand check (owner, 2026-11-25) | passes: drew a route, ⌥-clicked a checkpoint, ended it, dragged a point, used the menus, the inspector's fields and legs, Send… to a second copy |

## G3.11 — the Overlay Manager (plan approved 2026-11-25)

The last of the three milestones G3.9's plan split out (§G3.9): 5.5's
Overlay Manager (`hierarchy`), a tree of the map's items by kind. It
also brings in the Route Manager list, which G3.10 left for it (§G3.10,
decision 2). Started 2026-11-25, done 2026-11-26 (#262, #264).

### What 5.5 does (read at the pin)

- **The tree** is `MapOverlayManager`'s overlays.
  - The top-level parents are Alerts, Markers (`markerroot`), Shapes,
    File Overlays and Other Overlays.
  - `filters/overlays_hier.xml` builds the `FilterMapOverlay`s under
    them. Each map item goes to the first overlay whose filter matches.
    A filter is a CoT type prefix, or an item value (`atakRoleType`,
    `team`). A `litmusFilter` on a parent rules out whole type
    families.
  - The XML's overlays:
    - the team (friendly contacts by role, then by team colour);
    - Markers: Hostile (`a-h`, `a-j`, `a-k`), Friendly (Troops, Ground
      Vehicles, Air Platforms, Ships, Structures, Other), Neutral and
      Unknown;
    - Spot Map (`b-m-p-s-m`) and Vehicles;
    - Navigation: Routes (`b-m-r`), Waypoints and Track History.
  - Code adds the rest. Range & Bearing is a Shapes overlay
    (`RangeAndBearingMapComponent`). Routes use `RouteListModel`, the
    Route Manager's list.
  - Empty lists are hidden (`EmptyListFilter`, the adapter's default).
- **A row** shows its icon, title and count. Through its actions
  (`hierarchy/action`) it can be shown or hidden (`Visibility`, for an
  item or a whole overlay), gone to (`GoTo`), deleted, sent and
  searched. Clicking an item focuses the map on it and opens its
  details.
- **The pane's bar:**
  - search over the titles;
  - sort alphabetically or by distance from you (`SortAlphabet`,
    `SortDistanceFrom`; only the TAK server channel lists add Z–A,
    `SortAlphabetDesc`: corrected in G3.11a, owner 2026-11-26);
  - the filters: Show All (off is the field-of-view filter, `fov_filter`),
    Self-Authored (`AuthorFilter`, the item's `parent_uid` is this
    device) and Auto Send;
  - multi-select, which offers Export, plugin handlers and Delete.
- **Visibility is kept across launches.** `StateSaverListener` writes
  each archived item's `visible` into `cotevents`, and
  `StateSaverPublisher` gives it back when the item loads.

### The PRs

| PR | Branch | What | Gate |
|---|---|---|---|
| **a** (#262) | `g3/overlay-model` | the tree as a model: `overlays_hier.xml`'s overlays and rules, plus Range & Bearing and Routes, over the contacts, CoT markers, R&B lines and routes; counts, empty lists hidden; search; the two sorts; Self-Authored and the field-of-view filter | model tests against 5.5's rules (each XML overlay's filters, first match, litmus, the sorts and filters) |
| **b** (#264) | `g3/overlay-ui` | the Overlays section in the sidebar: the tree, search, sort and filters; a row's actions (show or hide, Go To, Details, Send, Delete); multi-select Delete; the Routes list with its route actions. Hidden items leave the map, and an item's visibility is kept across launches in the store's `visible` column. The sidebar's Range & Bearing section folds into the tree (Shapes › Range & Bearing) | a CI render step: a hidden item's pixels are gone and come back when shown; a hidden point stays hidden after a relaunch (test); hand check (owner) |

Then a docs PR, as after each milestone.

Not in G3.11: the overlays macTAK has no items for yet (Alerts, Shapes
other than R&B, File Overlays, Vehicles, Waypoints, Track History, the
Other Overlays such as grid lines), multi-select Export (it waits for
the import/export milestone, which owns the file formats), plugin
select handlers, and the Auto Send filter (macTAK has no auto send).

### Decided with the plan (owner, 2026-11-25)

1. The Overlay Manager is a section in the map's sidebar, a collapsible
   tree, as 5.5's pane sits beside the map. The sidebar's Range & Bearing
   list folds into it.
2. Multi-select deletes only. Send stays on each row, and Export waits
   for the import/export milestone.
3. Two PRs: the model, then the UI with visibility (its render gate and
   the hand check together).

### G3.11a — the Overlay Manager as a model (2026-11-25, branch `g3/overlay-model`)

#### What 5.5 does, beyond the plan's reading

- **A role list doesn't claim its items.** The XML's team role overlays
  are `exclusive='false'`. One that takes an item lets the overlays after
  it try too, so a Team Lead on the Cyan team is under both Team Lead
  and Cyan Team. A Medic with no team is under Medic and, because nothing
  exclusive claimed it, under Markers › Friendly Markers › Troops as well.
- **An item with a user icon set is in no filter overlay**
  (`preAccept`). An `iconsetpath` that is well formed and isn't the
  2525C or Spot Map mapping leaves the item to the Icons overlay, which
  isn't in G3.11.
- **Markers is always shown.** `UserMapComponent` makes the
  `markerroot` parent always visible, so it shows with nothing in it.
  Every other list hides when it is empty, so a list that holds only
  empty lists hides too.
- **Counts count lists as rows.** A list's row says "N Items", its rows
  after the empty-list filter. When there are more, it adds "(M including
  sub-items)": its rows plus every row of every list below it
  (`getDescendantCount`).
- **The lists offer two sorts, not three.** `getDefaultSortModes` gives
  alphabetical, plus distance when a row has a place. Only the TAK
  server channel lists add Z–A (`SortAlphabetDesc`). A filter overlay
  forces any other sort back to alphabetical. The plan's "three sorts"
  is read as these two; Z–A waits until a list that offers it comes in.
- **Alphabetical is `MENU_ITEM_COMP`:** lists by order, then titles
  compared with Java's `compareToIgnoreCase`, then uids. By distance,
  rows with a place come first, nearest first, and the rest
  alphabetically. A line is measured from its centre (`Shape.getCenter`).
  A filter overlay keeps its child lists first, by order, under either
  sort.
- **Search is each list's own `find`.** The root asks each top-level
  list, and finds the list itself when its lowered title holds the term
  as typed (`rootSearchEngine`), so "Markers" with a capital doesn't find
  Markers there. Each list lowers the term, and then:
  - a filter overlay (`ListModelImpl`) finds a row whose title holds it,
    else searches into a child overlay. A list that matches isn't
    searched into;
  - Routes (`RouteListModel`) finds a route by its title or a waypoint's
    callsign;
  - a parent (`MapOverlayParent`: Markers, Shapes) asks its lists' finds
    and never matches their titles, so the Markers list under Markers
    isn't found by "markers";
  - the Range & Bearing group (`MapGroupHierarchyListItem`) finds an item
    whose lowered title matches `*term*` (`deepFindItems` with
    `WildCard`), so a `*` in the term is a wildcard.

  There is one result per uid, sorted as the lists are.
- **The filters drop items, never lists.** Field of view and
  Self-Authored pass every list (`FOVFilter`'s default, `MapItemFilter`
  for a list), and the empty-list filter then hides what they emptied.
  The view is `MapState` built from the screen's corners and centre. A
  point is in view inside its bounds and its turned quadrilateral. A line
  is in view if one of its points is inside the bounds; otherwise, when
  the line's bounds meet the view's, if a point is inside the
  quadrilateral or a segment crosses an edge (`segmentArraysIntersect`:
  parallel segments never meet). With continuous scroll on
  (`atakContinuousScrollEnabled`, 5.5's default), a view over the
  antimeridian is two boxes and its corners are unwrapped into the
  centre's hemisphere. A line's bounds wrap over it
  (`GeoBounds.createFromPoints`), and its points are unwrapped onto the
  view's side (`GLAntiMeridianHelper.getUnwrap`). The kernel's
  `MutableGeoBounds.set` loop is kept as it is, `else if` included. The
  UI passes the engine's scroll setting.
- **Range & Bearing lists each fixed end too.** An end on the ground
  is a marker of its own in the R&B group (`RangeAndBearingEndpoint`,
  type `u-r-b-endpoint`), titled "R&B n Endpoint" by the line's
  `setTitle`. The group lists anything with `addToObjList` on, so each
  fixed end is a row with no author. An end tied to a marker is that
  marker's own row. When the marker goes, `removePoint` makes the end a
  new endpoint, which is listed too. The group's search matches
  `callsign`, `title` and `shapeName`. A received line's callsign is its
  title (`RangeAndBearingImporter`), so the title covers it.
- **A marker's author** (`parent_uid`) comes from its `<link>`
  (`LinkDetailHandler`, any relation but a url link) and its
  `<creator>` (`CreatorDetailHandler`). The later detail wins. A route's
  and an R&B line's author is their `<creator>`. A contact's SA names
  none.

#### Not as 5.5

- **Routes have no navigation cues to search.** `RouteListModel.find`
  searches them, but G3.10 has none.

#### What it is

`OverlayConfig` (MacTAKCot) is `overlays_hier.xml` as data, with its ids,
orders, icons, colours and the civilian titles. `place` puts an item
the way `FilterMapOverlay.addItem` does. `OverlayTree.build` makes the
top-level lists over the items, with the filters and the sort, and
`OverlayTree.search` searches them. `FieldOfView` is `FOVFilter` over a
`MapState`'s corners. `OverlayItem` (MacTAKComms, `OverlayItems.swift`)
reads a contact, a CoT marker, an R&B line (its ends from
`RangeBearingLines.ends`, so an end whose marker has gone stays where
it was last seen, as `removePoint` leaves it) and a route. Nothing is
drawn yet: the sidebar section is G3.11b.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `OverlayTreeTests` (27, new) | each XML overlay's types; types no overlay names; a team member under the team, not the type; roles not exclusive; the litmus rules out a family; user icon sets left out (2525C and Spot Map paths aren't user icons; `split` drops a trailing empty part); the top level by order with empty lists hidden but Markers; counts with sub-lists; a Team Lead in two lists with unique ids; alphabetical ignoring case then uid; by distance with lists first and unplaced rows last; a line from its centre; `compareToIgnoreCase`; field of view for points, crossing lines and a turned view; Self-Authored; the author from link and creator; a view over the antimeridian as two boxes, with and without continuous scroll; a line across it; search for rows, for a matching list not searched into, a parent searching its lists not their titles, the top level against the term as typed, the R&B group's wildcard, a route by its waypoints, one per uid |
| `OverlayItemsTests` (5, new) | a contact's team and role (its team name normalised); a marker's author and user icon set; an R&B line's ends from `RangeBearingLines.ends`, staying where a gone marker was last seen; a fixed end as an endpoint row, found by search; a route's waypoint names and type |
| `make test-app` | MacTAKCotTests 137, MacTAKCoreTests 14, MacTAKCommsTests 263 pass (1 skipped, Apple's geocoder, network) |
| A/B | the role lists made exclusive, the litmus ignored, Markers hidden when empty, no antimeridian split, the top level lowering the term, a parent matching its lists' titles: each fails its tests |
| `make lint` | passes |

### G3.11b — the Overlay Manager in the sidebar, with visibility (2026-11-26, branch `g3/overlay-ui`)

#### What 5.5 does, beyond the plan's reading

- **A row shows more than its title.** `HierarchyListAdapter.getView`
  gives a list its count. An item gets its position in the coordinate
  format, and under it its range, bearing and altitude from you, or
  from the map's centre without a fix (`adaptLocationItem`,
  `getCurrentLocation`). A route shows its first point instead
  (`RouteListModel.getDescription`). An empty title reads
  "[Untitled Item]", and this device's uid reads as its callsign. The
  selected item's row is green (`0x8000AF4F`).
- **The eye has three states.** A list is shown when all its rows are,
  partly shown when some are, and hidden when none are or it has none
  (`AbstractHierarchyListItem2.getVisibility`). Clicking a shown or
  partly shown list hides all of it, and clicking a hidden one shows it.
- **An item changes only when it would.** `MapItemHierarchyListItem.setVisible`
  does nothing when the item is already that way. A route that changes
  shows or hides its points with it, including the markers it runs
  through (`EditablePolyline.onVisibleChanged`). Hiding a route that is
  already hidden leaves its points alone.
- **A click goes to the item.** Clicking an item fits it in the view
  (`MapTouchController.goTo`, `ATAKUtilities.scaleToFit`) and selects
  it. A Marker fits into 1/18th of the view and a shape into all of it.
  A point item is then focused (FOCUS with `useTightZoom`: zoomed to at
  least 1:197,219). A hidden item is shown. Clicking the selected item
  again unselects it. Selecting opens what the radial and the details do
  for that item; here that is a CoT marker's inspector.
- **A route's click is its own** (`RouteListItem.onClick`). It opens the
  route's actions under its row (Details, Send, Edit, Delete), shows the
  route, and goes to it without selecting it.
- **Send is not on every row.** A map item's row in 5.5 has no Send;
  Send comes from its radial menu, and only a route's actions carry it.
  The plan's "Send per row" is read that way. Here a row's right-click
  menu is the item's radial: a marker's Details, Send, Range & Bearing,
  Move and Delete; a route's; and an R&B line's Send and Delete, which
  the sidebar's old R&B section had.
- **Delete is 5.5's `HierarchyListUserDelete`.** It asks "Are you sure?"
  with `delete_items_confirmation`, then runs each checked row's Delete,
  and a list's for each of its rows (`GroupDelete`). A contact or a CoT
  marker leaves the map here (`removeFromGroup`), and an R&B line or a
  route is deleted. An R&B endpoint leaves the list while its line keeps
  the end where it was, because an endpoint has no remove listener in
  `RangeAndBearingMapItem`.
- **Visibility is kept the way each importer takes it.** `StateSaverListener`
  writes `visible` with every persist, so hiding or showing an item
  rewrites it. At launch, `StateSaverPublisher` passes it as an extra.
  `MarkerImporter` always applies it. `DrawingImporter` applies it to a
  route, whose points follow. `RangeAndBearingImporter` applies it when
  the line is first added, which a kept line is.
- **An update keeps the item's visibility, and a new item is shown.** A
  CoT for a hidden marker leaves it hidden, because the importers default
  the extra to the item's own visibility. An item that leaves the map
  takes its visibility with it, so the same uid coming back is shown.
- **Show All is the `fov_filter` setting.** Off keeps only what is on
  screen. The view is `MapState`'s: the scene's inverse at the corners
  and the centre, not a ray cast, so a corner off the world is an
  invalid point and nothing is in view. The rows follow the map as it
  moves (`onMapMoved`).

#### Corrected from G3.11a

- **Two icons named assets that 5.5 doesn't have.** Shapes and Range &
  Bearing use Android drawables (`R.drawable.shape` in
  `MapOverlayManager.addShapesOverlay`, `R.drawable.ruler` in
  `RangeAndBearingMapComponent`), not `icons/shape.png` and
  `icons/rangebearing.png`. The model now names them as 5.5 does
  (`android.resource://…/shape`, `…/ruler`; `OverlayTree.drawable`).
  Every other icon in the model was checked against the 5.5 tree. The
  XML's own `icons/roles/k9.png` is missing from 5.5's assets too.

#### Not as 5.5

- **Android drawables aren't shipped.** The engine serves 5.5's assets,
  but not its `res/drawable` images. Where 5.5 uses a drawable, an SF
  Symbol stands in: Shapes (`shape`), Range & Bearing (`ruler`), a
  route (`ic_route`) and an R&B line (`pairing_line_white`). Each is
  tinted with the item's colour, as 5.5 tints them.
- **A list expands in place.** 5.5 pushes a list onto the pane; the
  sidebar's tree opens it under its row instead (decision 1).
- **The focus doesn't follow a moving marker.** 5.5's FOCUS keeps the
  camera on the marker as it moves and can lock to it. That is the map's
  focus, which macTAK hasn't built anywhere, so GoTo focuses once.
- **A route's actions leave out Navigate and Reverse.** macTAK has no
  route navigation or reversal yet (G3.10).
- **Range and bearing use the R&B label's format.** The row's range and
  bearing use the same `RangeBearing` label as the map's R&B lines and
  the Units settings. 5.5 formats them with `SpanUtilities` and
  `NorthReference.format`, which macTAK hasn't ported.

#### What it is

- **`MapVisibility` (MacTAKComms)** holds the hidden uids.
  `ServerConnections` owns it, writes it with each archived item
  (`ArchivedItem.visible`, `MapItemArchive`), and gives it back to
  `importKept` as each 5.5 importer takes it.
- **`OverlayManager` (MacTAKComms)** provides the listed items, the
  three-state visibility, `setVisible` with a route's points, `delete`
  per kind, GoTo's point (`location(of:)`: an Arrow's point 2, a route's
  centre, a point) and the pruning of what left.
- **The engine side.** `MapMarkerSync` sends a hidden item nothing, so
  the engine takes it off the map and it can't be clicked; a line tied
  to it still follows it. The render path gains three calls:
  - `EngineBridge.viewState`, `MapState`'s corners, centre and
    continuous scroll;
  - `EngineBridge.asset`, the icons;
  - `EngineBridge.goTo`, `mactak.render.GoTo`: `scaleToFit` and the
    focus, ported line by line, with MapView's parts read off the
    renderer.
- **`OverlayManagerView`** is the sidebar section, its bar and rows. It
  replaces the sidebar's Range & Bearing section, which is now Shapes ›
  Range & Bearing.
- **5.5's list icons** are copied from the pin into the engine's assets
  (`dev/g2/render/resources/assets/icons`: `affiliations`, `aircraft`,
  `friendly`, `neutral`, `routes`, `target`, `track`, `unknown`; 32 KB),
  as G3.7c and G3.10b copied theirs. The XML's 2525C symbols
  (`asset://mil-std-2525c/…`) aren't among 5.5's assets: a symbol
  package supplies them, so those lists show no icon, as 5.5-civ does
  without one. A test checks that every other list icon ships.
- **The render gate.** `RenderSmoke` gains `--hide UID` and
  `--expect-hidden-run`, which take an item off the marker layer, check,
  put it back, and check again. `dev/g2/render/test/visibility.sh` runs
  them, and it is a step of its own in CI.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `visibility.sh` (render, new CI step) | in one session the marker's and the route line's pixels go (0%) while the orange line stays (100%), then come back (100%); with nothing hidden the hidden checks fail; with nothing drawn every check fails |
| `OverlayManagerTests` (8, new) | a list shown, partly shown, hidden, and hidden with no rows; hiding a list hides each row and showing shows them; a route takes its points, the marker it runs through too, only when it changes; an update keeps an item hidden, and one that left comes back shown; Delete per kind, a list's every row, an endpoint leaving the list while its line keeps the end; GoTo's point; **a hidden point stays hidden after a relaunch**, shown again is written; a hidden route (its points with it) and R&B line stay hidden after a relaunch |
| `MarkerIconsTests.testEveryOverlayIconShips` (new) | every list icon the model names ships, but the 2525C symbols |
| `make test-app` | MacTAKCotTests 137, MacTAKCoreTests 14, MacTAKCommsTests 272 pass (1 skipped, Apple's geocoder, network). Three mesh and chat tests time out while a copy of the app holds the mesh ports, and pass with it closed |
| A/B | a route not taking its points; `visible` not written; the restore ignoring `visible`: each fails its tests |
| The app | builds and runs; the section lists four CoT markers sent to it, with counts and icons |
| `make lint` | passes |
| Hand check (owner, 2026-11-26, after the merge) | passes: the tree and its counts, search, the sorts, Show All and Self-Authored; the eye for an item, a list and a route with its points; click to go to and select, a marker's inspector, a route's actions; right-click actions; Multi-Select Delete; hidden items still hidden after a relaunch |

## The G3 exit (plan approved 2026-11-26)

Planned in #267; done 2026-11-26 (#268, #269, #271). G3 closed on it.

The gate from §The plan, narrowed (decision 4): `make g3-exit` runs two
app instances over TLS, with client certificates from the Keychain,
against OpenTAKServer. Each instance sees the other's contact, its
marker on screen, and its chat.

### Decided with the plan (owner, 2026-11-26)

1. **The server runs in VMPal's container engine on the dev Mac**, set
   up and pinned by files in the repo. (The plan first said G1's
   arrangement; the owner corrected it the same day.)
2. **The run is fully scripted**, as G2's `make exit-run` is. The script
   launches the two instances, each in its own settings suite. A
   test-only launch flag has each one enroll, connect, drop a marker and
   send a chat, then write what it saw. The script checks those reports
   and the marker's pixels in a capture of each window, and prints PASS
   or FAIL.
3. **Each instance enrolls** by username and password (G3.2c's path,
   `/Marti/api/tls/signClient/v2` on 8446) into the login Keychain, so
   the run covers enrollment too.
4. **FreeTAKServer is dropped from the exit** (owner, 2026-11-26). It
   has no certificate enrollment: at its newest release, 2.2.1 (May
   2024), `signClient` and `signClient/v2` are unimplemented
   code-generator stubs that return "do some magic!"
   (`swagger_server/controllers/cert_manager_api_controller.py`), and its
   default branch, last pushed October 2024, has no enrollment code.
   OpenTAKServer is the stricter of the two anyway: it doesn't echo a
   client's own events back (`dev/g1/NOTES.md` §Round-trip contract).

### What the run checks

- **TLS with a Keychain identity.** Each instance enrolls, then connects
  on 8089 with the identity it got, and the server's status shows
  connected.
- **The contact.** Each instance lists the other as a contact, by its
  callsign and uid.
- **The marker, on screen.** Each instance drops a point at a known
  place. The other receives it as a CoT marker, and the capture of its
  window has the marker's pixels where the point should be.
- **The chat.** Each instance sends a message to All Chat Rooms and a
  one-to-one message to the other. Both arrive, and the one-to-one gets
  its delivered and read receipts back.

OpenTAKServer doesn't echo a client's own events back (G1), so a pass
can't come from the echo.

### The PRs

| PR | Branch | What | Gate |
|---|---|---|---|
| **a** (#268) | `g3/exit-servers` | the server side: OpenTAKServer as a compose project in VMPal's engine (pinned images; SSL CoT on 8089, enrollment on 8446, the API on 8443, on the Mac's localhost), its exit users, and a preflight (running, the ports answer, a test enrollment signs, versions recorded) | the preflight passes |
| **b** (#269) | `g3/exit-hook` | the app's test-only flag `--exit-script FILE`: steps read from a file (enroll, connect, wait for a contact, drop a point, send chats, wait for what the other sent) and a report of what the instance saw. Without the flag nothing changes | unit tests; a CI comms leg runs two instances' steps against the fake servers (`fake-enroll-server.py`, the fake TLS server) |
| **c** (#271) | `g3/exit-run` | `make g3-exit` (`dev/g3/test/exit-run.sh`): both instances against OpenTAKServer; the reports checked; each window captured and the other's marker found in it; a log in `dev/g3/build/g3-exit.txt` | the run passes on the dev Mac, recorded in NOTES; the owner watches a run |

Then a docs PR that closes G3.

### Rules for the run

- **Passwords stay out of the repo.** The exit users' password is
  made once and kept in the login Keychain (generic password
  `mactak-exit`), read from there by the scripts, and never printed.
- **The instances' settings are their own.** The suites are
  `mactak-exit-a` and `mactak-exit-b`, so the owner's own settings and
  map items are untouched. The suite suffix also gives each instance its
  own device uid (§G3.4b), fixed across runs, so OpenTAKServer doesn't
  gain a queue per run (`dev/g1/NOTES.md` trap 17).
- **The run cleans up after itself.** The identities and truststores the
  run enrolled are deleted from the login Keychain at the end, by the
  fingerprints in the reports.

### Risks to settle in PR a

- **Keychain prompts.** The ad-hoc-signed bundle exports its identity
  from the login keychain each time commo needs it (§G3.2b). A prompt
  would stop a scripted run, so PR b checks a fresh enrollment's export
  needs none.
- **The server must be up.** The preflight checks each service is
  running and answering, says plainly which isn't, and the run doesn't
  start.
- **OpenTAKServer is several containers.** Its own Docker setup
  (OpenTAKServer-Docker) runs the app, the CoT parser, the SSL CoT
  handler, nginx for enrollment, RabbitMQ and PostGIS as one compose
  project; PR a cuts it down to what the exit needs.

### Not in the exit

- A real ATAK-CIV client (§Not adopted (yet)).
- Routes, R&B lines and the Overlay Manager. They have their own CI legs
  and hand checks; the exit holds to the plan's contact, marker and chat.
- The clean-code items left from the audit and the dead-code recheck.
  They wait for the end of the G3 gate, and start only when the owner
  asks.

### PR a — the exit's server (2026-11-26, branch `g3/exit-servers`, #268)

#### What it is

- **OpenTAKServer as a compose project** (`dev/g3/exit/ots/compose.yml`,
  project `mactak-exit-ots`) in VMPal's container engine. It is
  OpenTAKServer-Docker's own setup (at `30aa20b`) cut down to what the
  exit needs:
  - OpenTAKServer itself, its CoT parser and its SSL CoT handler, at
    1.8.3;
  - nginx in front of it for enrollment (8446) and the Marti API (8443),
    with OpenTAKServer-Docker's two templates for those ports;
  - RabbitMQ 4.2.9 and PostGIS 18-3.6.

  Left out: the TCP CoT port 8088, MediaMTX, the web UI and certbot.
  Every image is pinned by tag and digest. The project's three OpenTAKServer
  images are amd64 only and run through Rosetta. The ports are published
  on the Mac's localhost only: 8089, 8443, 8446.
- **`dev/g3/exit/servers.sh`** (`make g3-exit-servers` runs `up`):
  - `up` starts the project, moves the administrator off OpenTAKServer's
    default password, makes the exit users `exit_a` and `exit_b`, and
    runs the preflight. Run again, it changes nothing.
  - `preflight` checks every service runs; enrolls as `exit_a` on 8446
    and checks the certificate it gets is signed by the server's CA;
    checks 8089, 8443 and 8446 answer with a certificate under that CA;
    and opens a TLS session on 8089 with the enrolled certificate. It
    writes the versions to `dev/g3/build/exit-servers.txt`.
  - `stop` keeps the data; `reset` removes it, CA and users included.
- **The engine is reached through VMPal's own socket**
  (`~/.vmpal/docker.sock`, or `MACTAK_EXIT_DOCKER_HOST`), so the user's
  docker context is never changed.
- **The password** for the administrator and both exit users is made
  once and kept in the login Keychain (generic password `mactak-exit`).
  It reaches the container in its environment and is never printed.

#### Found on the way

- **The named volume starts out root's.** OpenTAKServer runs as `ots`
  (uid 1000, gid 1024) and makes its CA, config and uploads in
  `/app/ots`, which its image doesn't have, so it died on
  `PermissionError: '/app/ots/uploads'`. A one-shot service,
  `ots-data-owner`, gives the volume to `ots` first. OpenTAKServer-Docker
  mounts a host folder instead.
- **The CA is made on first start**, not baked into the image, so each
  `reset` gives a new CA.
- **OpenTAKServer's CLI won't make the exit users.** `flask users create`
  insists on a deliverable email address. `servers.sh` uses the admin API
  instead (`/api/login`, then `/api/user/add`), from inside the
  container on OpenTAKServer's loopback port.
- **Enrollment ignores a deactivated user.** A wrong or missing password
  gets 401 on 8446, but a user deactivated with `flask users deactivate`
  still enrolls. The preflight's failure case changes the user's
  password instead.
- **The 1.8.3 images say 1.8.2.** The package inside reports version
  1.8.2 (`pip show opentakserver`); the image is built from the 1.8.3 tag.
  The report records both.

#### Results (dev Mac, M5 Max, macOS 27.2.1, VMPal Containers on)

| Gate | Result |
|---|---|
| `servers.sh up` from nothing (`reset` first) | PASS in 26 s: administrator password changed, both users made, every preflight check passes |
| `servers.sh up` again | PASS; the users are there, nothing changes |
| A/B: the SSL CoT handler stopped | FAIL: `mactak-exit-ots-eud-ssl is exited` |
| A/B: `exit_a`'s password changed on the server | FAIL: `enrollment as exit_a on 8446 was refused` |
| `make lint` | passes (shellcheck covers `servers.sh`) |

### PR b — the instances' part, `--exit-script` (2026-11-26, branch `g3/exit-hook`, #269)

#### What it is

- **`ExitScript` and `ExitReport` (MacTAKComms/Exit)**: the script one
  instance carries out, read from JSON, and what it reports. The script
  names the server (host, SSL port, enrollment port, the CA as PKCS#12,
  the user, and the environment variable that holds the password: never
  the password itself), the callsign, a placed position, the reporting
  rate, the peer's callsign, the Spot Map point it drops and its colour,
  the two chats, a timeout, and where the report goes. `cleanupOnly`
  makes it a tidy-up instead.
- **`ExitRun`** carries the script out on a `ServerConnections`, as a
  user would by hand:
  1. the callsign, the placed position and the reporting rate, before it
     connects;
  2. any earlier server of the script's name leaves the list; the CA is
     imported as the truststore, the server added with enrollment, and
     enrolled (G3.2c), which connects it;
  3. the peer, waited for as a contact by callsign, with whether it was
     heard through the server or the mesh;
  4. a Spot Map point dropped with the Point Dropper and sent, then sent
     again every 2 s while the run waits;
  5. a chat to All Chat Rooms;
  6. the peer's point, then the one-to-one;
  7. the peer's two chats; its one-to-one marked seen (the read receipt
     goes back); the delivered and read receipts of this instance's own
     one-to-one.

  Each step is timed into the report, which is written however the run
  ends. Only what arrives after the run starts counts, as an instance
  keeps its chats and map items across launches.
- **The app** (`--exit-script FILE`): the copy turns its mesh off, so it
  can hear the other copy only through the server, and runs the script
  after commo starts. When the run passes, it fits the map to the two
  points for PR c's capture. A cleanup-only script runs without starting
  commo and quits when done. A script that can't be read stops the app
  with exit code 2. Without the flag nothing changes.
- **`ServerConnections.removeWithCertificates`** removes a server and its
  client certificate and truststore from the IdentityStore (the cleanup).

#### Found on the way

- **ATAK's default reporting rate leaves the peer waiting.** On the
  first live run, B heard A at once, but A never heard B within 90 s.
  OpenTAKServer had both registered, but B's first self-SA reached it
  0.5 s before A was registered, and OpenTAKServer forwards only to the
  clients it has then. Dynamic, ATAK's default, reports a still client to
  the server every 180 s, so A would have heard B only then. The two
  copies left open did see each other after that (owner). The script now
  sets ATAK's Constant strategy (`reportEvery`, 3 s), a real preference
  (`SelfDetails.reporting`), not a test hook.
- **A one-to-one sent too early gets no delivered receipt.** 5.5's
  `ChatService.message` sends a delivered receipt only to a sender it
  knows as a contact, and a peer that starts later may not have heard
  this instance yet. The run sends its one-to-one only once the peer's
  point has arrived: the peer sends that only after hearing this
  instance.
- **Two copies importing the same CA raced** (a product bug, fixed).
  `IdentityStore.importTruststore` deleted the stored copy, then added
  the new one; the second copy's add failed with "already exists"
  (-25299). It now updates the stored copy in place and adds it only
  when it isn't there, so it is never missing, and an add that finds it
  there updates it.
- **A quit from inside a `Task` hangs** (G3 trap 19 again):
  `NSApp.terminate` runs AppKit's quit loop in place, and
  `applicationShouldTerminate`'s own `Task` needs the main queue. The
  cleanup's quit is a zero-delay timer instead: a block queued with
  `RunLoop.main.perform` waited for something to wake the loop, and one
  cleanup hung until it was killed.
- **commo crashed when a connecting server was removed and the app
  quit** (SIGSEGV in
  `StreamingSocketManagement::connectionThreadProcess`). The first
  cleanups started commo, which connected the saved exit server; the
  cleanup removed it mid-connect and quit a second later. Cleanup no
  longer starts commo. A user removing a server while it connects and
  quitting at once could hit the same crash; it is left for its own
  issue.
- **No Keychain prompt.** A fresh enrollment's identity exports from the
  login keychain with no prompt for the ad-hoc-signed bundle, as the
  plan's risk asked.

#### Results (dev Mac, M5 Max, macOS 27.2.1)

| Gate | Result |
|---|---|
| `ExitRunTests` (7, new; the CI leg, in `make test-app`) | two instances against the fake enrollment and TLS servers: enrolled, each other's contact through the server and not the mesh, the point (author, name, place), both chats, both receipts, every step; a peer that starts 5 s later still hears the first; a second run counts only its own chats and point; cleanup removes the server, the identity and the truststore; no password fails and still reports; a missing peer times out; the script reads from JSON |
| A/B | no read receipt sent; the point never sent; a slow reporting rate (600 s) with a late peer; the run-start filters taken out: each fails its test |
| Live, the app against PR a's OpenTAKServer | both copies pass in 2.8 s, through the server, both receipts back; quit in 2 s; each cleanup in 1 s removes its identity (and the truststore), nothing left in the login Keychain; two rounds |
| Live, first tries | B heard A, A never heard B (the reporting rate); then the CA race; then the cleanup hang and the commo crash: all above |
| `make test-app` | MacTAKCommsTests 279 pass (1 skipped, Apple's geocoder, network); Cot and Core unchanged |
| `make lint` | passes |

### PR c — the run, `make g3-exit` (2026-11-26, branch `g3/exit-run`, #271)

#### What it is

- **`dev/g3/test/exit-run.sh`** (`make g3-exit`, which builds the app
  first):
  1. **Preflight:** `servers.sh preflight` (PR a).
  2. **A clean start:**
     - the server's CA and its password are taken from the container;
     - each copy's earlier exit server and certificates are removed (a
       cleanup-only script);
     - both settings suites, their chat histories and kept map items are
       deleted.

     An instance keeps its points and chats across launches, so without
     this an earlier run's dot or message could pass for this one's.
  3. **Both copies at once**, each with its `--exit-script` (PR b): A
     drops a red Spot Map point, B a blue one.
  4. **The reports:** each copy passed; heard the other through the
     server, not the mesh; has the other's point, from the other, where
     it was dropped and named "R 1" or "B 1"; both chats; the delivered
     and read receipts of its own one-to-one.
  5. **On screen:** each copy fitted its map to both points (PR b). Its
     window is captured, and must show the other copy's dot as one small
     solid patch of its colour (20–400 pixels, at most 30 px across),
     with no pixels of a Spot Map colour nobody dropped (green).
  6. **Tidy-up:** both copies quit; the cleanup removes the identities
     and truststore the run enrolled, and the run checks every
     fingerprint it made is gone.

  A run that fails stops the copies and removes what it enrolled too.
  The log is `dev/g3/build/g3-exit.txt`; the scripts, reports, app logs
  and window captures are in `dev/g3/build/exit-run/`.
- **`dev/g3/test/exit-capture.swift`**, compiled by the run: a copy's
  window by its process id (`CGWindowListCopyWindowInfo`), captured with
  `screencapture -l`, and the pixels near a colour, with how far they
  spread. The Mac has no Python imaging, so it is Swift.

#### Found on the way

- **Old points stack on the new ones.** A capture before the clean start
  showed two labels on each dot ("R 1" over "R 3"): points kept from
  earlier runs, drawn in the same place. Hence step 2, and the report
  check on the point's name.
- **Cyan is on every map.** Both copies are on the Cyan team, so their
  contact markers are cyan: an A/B that looked for a cyan dot found 552
  pixels. The colour nobody dropped is green, and the A/B break uses
  magenta.
- **The Mac's bash is 3.2**: no associative arrays or negative indexes.

#### Results (dev Mac, M5 Max, macOS 27.2.1, OpenTAKServer 1.8.3 in VMPal)

| Gate | Result |
|---|---|
| `make g3-exit` | PASS: both reports after 3 s; each copy enrolled, heard the other through the server in about 2.4 s, its point "R 1" / "B 1", 2 chats, both receipts; each window shows the other's dot (78–79 pixels, 10×10) and no green; the cleanup removed all 3 Keychain items. Twice |
| A/B: the other's dot looked for in magenta | FAIL: `copy a's window has 0 pixels of the other copy's colour` |
| A/B: no clean start | FAIL: `the point is named B 2, not B 1 (left from an earlier run?)` |
| A/B: a failed run's tidy-up | the 3 Keychain items it made are removed; no copy left running |
| `make lint` | passes |
| The owner watches a run (2026-11-26) | PASS: `make g3-exit` launched for the owner, who watched it; both copies reported in 3 s (2.4 s and 2.5 s), each window showed the other's dot (79 and 78 pixels, 10×10), the cleanup removed all 3 Keychain items |

## The WMM coefficient readers check the file (2026-12-09, branch `app/wmm-parser-bounds`, issue #352)

`CMagnetic` reads the bundled `wmm_cof` with NOAA's
`MAG_robustReadMagModels`, vendored from the engine. The readers trusted
the file:

- **Plain format** (`MAG_readMagneticModel`): `n` and `m` became an index
  unchecked, so a negative order wrote before the arrays. The degree scan
  that sizes them stopped at the first line that wasn't a number, so a
  later, higher degree wrote past them. The model name went through `%s`
  into `ModelName[32]`, over the coefficient pointers after it. Without
  its `9999` line the loop never ended: `fgets`'s result wasn't checked,
  so the last line was read again forever. An empty file did the same.
- **SHDF** (`MAG_readMagneticModel_SHDF`, for a file starting with `%`):
  `IntStaticDeg` sized the arrays with no cap and no check of the
  allocation; coefficients were written at any degree; `ModelName` was
  `strcpy`d; short coefficient lines kept the last line's values; a file
  with fewer models than asked dereferenced a null; failures leaked the
  line buffer and the open file; and the entry point ignored the result.

The fix is `dev/g3/wmm-patches/parser-bounds.patch`, on the vendored
`GeomagnetismLibrary.cpp` and `GeomagnetismHeader.h`. Every failure makes
`MAG_robustReadMagModels` return 0 with nothing left allocated, so
`mactak_wmm_open` returns null and `MagneticModel(contentsOf:)` throws:

- a degree is 1 to `MAG_MAX_DEGREE` (200; WMMHR-2025 is 133), and
  `CALCULATE_NUMTERMS` has its argument in brackets;
- each coefficient line has all its fields, and `0 ≤ m ≤ n ≤` the degree
  the arrays were sized for (`m > n` is still skipped, as before);
- SHDF's `IntStaticDeg` (`nMax`) can't pass the degree that sized the
  arrays, nor `IntSecVarDeg` pass `nMax`;
- names are cut to 31 characters (`%31s`, `snprintf`);
- `fgets` at end of file and failed allocations stop the read.

A valid file reads as before: `RangeBearingTests` (5.5's declinations
from the engine) passes unchanged, and so does the engine leg.
`MAG_readMagneticModel_Large` (two-file, high-degree models) isn't patched:
nothing in macTAK calls it.

`make test-rab-golden` used to require the vendored files to be
byte-identical to the engine's. It now applies `dev/g3/wmm-patches/*.patch`
to a copy of the engine's two files and compares that. A patch that no
longer applies, or any other change to the vendored files, still fails:

```text
[rab-golden] FATAL: app/Sources/CMagnetic/formats/wmm/GeomagnetismLibrary.cpp differs from the engine's src/takkernel/engine/src/main/cpp/formats/wmm/GeomagnetismLibrary.cpp (with dev/g3/wmm-patches)
[rab-golden] FATAL: dev/g3/wmm-patches/parser-bounds.patch no longer applies to the engine's WMM library
```

### Tests

`app/Tests/MacTAKCotTests/MagneticModelFileTests.swift` (`make test-app`)
writes small coefficient files and opens them: a degree-one plain file
and SHDF file read, a long name in either is cut, and nine malformed files
are refused. A/B, each test alone under AddressSanitizer
(`swift test --sanitize=address`), with a 60 s timeout:

| Test | A: vendored parser | B: patched |
|---|---|---|
| degree-one plain file, SHDF file reads | pass | pass |
| long plain model name | `AddressSanitizer: SEGV GeomagnetismLibrary.cpp:2227 in MAG_readMagneticModel` | pass |
| long SHDF model name | `heap-buffer-overflow GeomagnetismLibrary.cpp:1787 in MAG_AssignHeaderValues` | pass |
| empty file | hangs (timeout) | pass |
| no `9999` line | hangs (timeout) | pass |
| a line that isn't six numbers, then degree 50 | `heap-buffer-overflow GeomagnetismLibrary.cpp:2227 in MAG_readMagneticModel` | pass |
| order −2 | `heap-buffer-overflow GeomagnetismLibrary.cpp:2227 in MAG_readMagneticModel` | pass |
| SHDF degree 50 in a degree-1 model | `heap-buffer-overflow GeomagnetismLibrary.cpp:2462 in MAG_readMagneticModel_SHDF` | pass |
| degree 201; SHDF `IntStaticDeg` 100000; `IntSecVarDeg` past `IntStaticDeg`; a short SHDF line | read (`did not throw`) | pass |

B, all of `MagneticModelFileTests` and `RangeBearingTests` under
AddressSanitizer: 19 tests, 0 failures, no reports.

## G5: the mesh encryption key, a: commo's keys, the Keychain, rekey (2026-12-09, branch `app/mesh-crypto-keys`, part of issue #310)

The G3.3 mesh always sent in the clear. A 5.5 device with a mesh key set
drops plain traffic, so it never saw macTAK. 5.5 at the pin
(`CommsMapComponent.java`):

- The `networkMeshKey` preference's listener saves a value of length 64
  and saves any other length as `""`. It saves to the auth database
  (`AtakAuthenticationDatabase.saveCredentials(TYPE_APK_DOWNLOADER,
  "com.atakmap.app.meshkey", "atakuser", key)`), removes the preference
  and runs `rekey()`.
- `rekey()` runs at startup and on every change. A key of length 64 is
  split into `substring(0, 32)` and `substring(32, 64)`, each half
  `getBytes(UTF_8)`, then `commo.setCryptoKeys(auth, crypto)`. Without
  one it calls `setCryptoKeys(null, null)`. A `CommoException` is only
  logged ("error during setkey with key").
- commo's `setCryptoKeys` covers all non-streaming traffic, UDP and the
  direct TCP alike, and it is symmetric: once keys are set, plain
  inbound traffic is dropped. commo's Java binding refuses one null key,
  a key that isn't exactly 32 bytes, and native failure, which is two
  equal keys ("Failed to set keys - keys must be unique!").

What this PR adds:

- **Shim**: `mactak_commo_set_crypto_keys`, with the Java binding's
  checks and messages. **`CommoClient`**: `setCryptoKeys(_:)`, plus a
  `meshKeys:` parameter on `init`. The keys are set before anything can
  start the mesh, so the first SA isn't sent in the clear.
- **`MeshKey`**: the rule in Java's terms. Length is counted in UTF-16
  units, and each half is converted to UTF-8 the way `String.getBytes`
  does it. That includes `?` for a surrogate pair cut at character 32.
  A non-ASCII key therefore splits into halves longer than 32 bytes, and
  commo refuses them, as it would on 5.5.
- **Keychain**: `IdentityStore.meshKey()` / `saveMeshKey(_:)`, a generic
  password with 5.5's service and account names. 5.5 saves `""` for no
  key. Here `""` deletes the item instead, because a file keychain kept
  the old data when an update had empty data (the first run of
  `testTheKeyIsKeptInTheKeychainAndReplaced` read the old key back after
  saving `""`). No item reads as no key.
- **`ServerConnections`**: `start()` creates its client with the saved
  key. `setMeshKey(_:)` is the preference listener: it saves
  `MeshKey.saved(value)` and rekeys the running client. Failures are
  NSLog'd and the keys stay as they were, as in 5.5. `hasMeshKey` is for
  PR b's settings.

PR b adds 5.5's Generate/Load/Forget Key in the Mesh settings, the key
from imported `.pref` files (the full `PreferenceControl` port, with
`ImportPrefResolver`'s scrub) and from data packages. It also removes
the caveat from `docs/atak-feature-coverage.md`.

### Tests

`MeshTests` (on lo0, as the G3.3 legs) adds five legs:

- two clients with one key see each other's SA and a direct TCP send;
- a keyed client and a plain one hear nothing of each other, either way;
- two clients with different keys hear nothing of each other;
- a key set on a running mesh takes over, and `nil` puts the mesh back
  in the clear;
- keys commo refuses (equal halves, 31 or 33 bytes) throw and change
  nothing.

`MeshKeyTests` covers:

- the split rule: 64 characters, other lengths, a generated key, and
  Java's UTF-16 length and UTF-8 bytes;
- the Keychain round trip, in a throwaway keychain;
- `ServerConnections`: a bad length forgets the key, and the saved key
  encrypts the app's mesh from `start()` and follows `setMeshKey`.

A/B: A is `setCryptoKeys` stubbed out to return at once (no keys
reach commo), B is this PR.

| Leg | A | B |
|---|---|---|
| keyed and plain hear nothing | `the keyed client gets plain SA happened` | pass |
| different keys hear nothing | `A gets SA under another key happened` | pass |
| refused keys change nothing | `keys of 32 and 32 bytes were accepted` (and 31/32, 32/33) | pass |
| rekeying a running mesh | `A gets B's SA before B has the key happened` | pass |
| the app's mesh from `start()`, rekeyed | `the peer, still on the old key, gets the app's marker happened` | pass |
| one key sees each other | pass (all in the clear) | pass |

The full `make test-app` run at B: `Executed 504 tests, with 1 test
skipped and 0 failures`.

The plain client logs `parser error : Start tag expected` from libxml for
each encrypted datagram it can't read. This is benign: it is commo
handing ciphertext to the CoT parser, as on 5.5.

## G5: the mesh encryption key, b: the settings and 5.5's preference import (2026-12-09, branch `app/mesh-key-settings`, closes issue #310)

Part a gave the mesh its key; nothing yet set one. 5.5 sets
`networkMeshKey` three ways, all through `PreferenceControl`, which this
PR ports (the owner chose the full port over a mesh-key-only one). 5.5 at
the pin:

- **`NetworkConnectionPreferenceFragment`**: "Configure AES-256 Mesh
  Encryption" opens "Mesh Encyryption" (5.5's typo) with Generate Key,
  Load Key and Forget Key. Generate takes 256 `SecureRandom` bytes,
  Base64 `URL_SAFE|NO_WRAP`, characters 12–76, and writes a one-entry
  `.pref` named by the user (trimmed, and refused when
  `sanitizeWithSpaces` changes it) into `atak/config/prefs`, then asks to
  load it. Load is `PreferenceControl.loadSettings(file)` directly, with
  no copy and no scrub, and checks that `networkMeshKey` was among the
  keys loaded. Forget sets the key to `""`.
- **`PreferenceControl.loadSettings(InputStream, type)`**: `cot_inputs`,
  `cot_outputs` and `cot_streams` are connections, by `count` and index;
  every other block is preferences. `com.atakmap.app_preferences`,
  `civ_` and `fvey_` are the default group. Keys and String values are
  decoded. String, Boolean, Integer, Float, Long and Set classes are
  stored; any other class is skipped. `exclusiveConnection` is
  write-once. Entries are applied as they are read, so a bad number
  throws with the earlier ones already stored. `PREFERENCES_LOADED` is
  broadcast.
- **`ImportPrefResolver`**: a `.pref` whose first 8192 characters hold
  `<preferences` and `<preference key` or `<entry key` is copied to
  `atak/config/prefs`. `pref_import_pref_action` (Allow by default) says
  what happens next. Allow loads it. Prompt (or an `enterprise.pref`
  under any action but Allow) loads its connections at once and asks
  "Would you like to apply the configuration from …?" before the rest.
  Deny logs. `finalizeImport` then removes every entry whose key
  contains `clientPassword`, `caPassword`, `certificateLocation`,
  `caLocation` or `networkMeshKey` from the copy's
  `com.atakmap.app_preferences` and `cot_streams` blocks.

What this PR adds:

- **`PreferenceFile`** keeps each entry's class, untrimmed text and
  `<element>`s (`Item`), beside the entries map `DataPackage` reads.
- **`PreferenceControl`** (MacTAKComms/Preferences) is the loader above.
- **`ImportPrefResolver`** is listed in `kernelSorters` after the MVT
  `.mbtiles` resolver and before SHP, as in 5.5, when the app gives
  `ImportResolvers` a `PreferenceControl`.
- **`MeshKeyFile`** handles Generate's key and file, and Load's check.
- **`ServerConnections`**: `addStream` adds a `.pref`'s stream as a
  server, or updates the server at that address. Package imports and
  enrollment now load the package's `.pref` files' other preferences
  (`.other`); their servers still come in through `importServers`.
- **The app**: the dialogs in the mesh settings sheet
  (`MeshEncryptionView.swift`), Preference Management › Import
  Preferences Action in Settings, and the prompt as an `NSAlert`.
  `PREFERENCES_LOADED` makes `SelfDetails` re-read its keys, so a
  `.pref`'s callsign or team shows at once.

Not as 5.5, on purpose:

- Every preference is kept as a string in the settings store (a set as
  an array of strings); another group's keys are kept as `<group>/<key>`.
- `networkMeshKey` goes to the Keychain through `keyHandlers`, never the
  settings. `clientPassword` and `caPassword` are not stored, as macTAK
  keeps no password in UserDefaults.
- macTAK has no CoT inputs or outputs besides its mesh, so `cot_inputs`
  and `cot_outputs` connections are logged and dropped.
- A stream's certificates are read by file name from `atak/cert`, and
  only when a password comes with them. `ImportCertResolver` isn't ported
  yet, so that is where 5.5 would have put them.
- The scrub refuses a file with a DOCTYPE or entity declaration and never
  loads an external entity. 5.5's parser has no such guard.
- The Mesh Encyryption alert has a Cancel button, as a macOS alert needs
  a way out. 5.5's dialog is dismissed by tapping outside it.

Still to come: 5.5's JSON preferences (`ImportJSONPrefResolver`,
`TAKServerSerializer`, which also carry `networkMeshKey`), with the JSON
import port.

### Tests

`PreferenceControlTests`:

- the file's items;
- each class stored, decoded and skipped;
- other groups, and `civ_` as the default;
- the mesh key to its handler, with passwords unstored;
- the write-once key kept;
- a bad value stopping the load after the entries before it;
- connections by count and index, with the file's default certificates;
- load types;
- `PREFERENCES_LOADED`;
- Java's number and Boolean rules;
- the resolver's match (8192-character window), Allow, Deny, Prompt
  answered Yes and No, `enterprise.pref` under Deny, the scrub and its
  DOCTYPE refusal, and the resolver's place in `kernelSorters`;
- the key file: generated and loaded, bad names refused, a file with no
  key.

`PreferenceServerTests`:

- a stream adds a server, or updates the one at its address;
- its certificates come from `atak/cert` by name, and need a password;
- a data package's `.pref` puts its key in the Keychain and stores its
  other preferences.

A/B: A is this PR with three lines switched off: the scrub
(`finalizeImport` returns at once), the key handler (the mesh key goes to
the settings), and package preference loading. B is this PR.

| Test | A | B |
|---|---|---|
| Allow loads and scrubs | fails (key not handled, secrets left in the copy) | pass |
| Deny still scrubs | fails (`caPassword` left in the copy) | pass |
| Prompt, Yes | fails (no key handled) | pass |
| mesh key to its handler | fails | pass |
| a generated key file loads its key | fails | pass |
| a package's key reaches the Keychain | fails (`hasMeshKey` false) | pass |

The other 18 pass at A: they cover the loader and resolver paths those
three lines don't touch.

The full `make test-app` run at B: `Executed 528 tests, with 1 test
skipped and 0 failures`.

## JDK 21 is a user prerequisite (2026-12-14, branch `app/jdk21-prereq`, issue #388)

macTAK doesn't ship a Java runtime (#386). Before this change, a Mac
without JDK 21 showed a raw error string where the map should be, and the
error went nowhere else.

**Trap: `java_home -v` falls back.** `/usr/libexec/java_home -v 99`
prints the default JDK and exits 0, so `JavaBoot` could start a JDK that
wasn't 21 (on this Mac, Zulu 21 answered for every version asked).
Only `-F` makes a version that isn't there an error (exit 1). `-a arm64`
works; `-a aarch64` doesn't. `dev/jdk.sh` already guarded the same trap
(dev/spike/g55/NOTES.md, trap 5).

`mactak_java_home` (`app/Sources/CJavaBoot/jni_boot.c`) now picks the
JDK in two steps, and `mactak_find_libjli` finds libjli in it as before:

1. `$JAVA_HOME`, only if its `release` file says `JAVA_VERSION="21.`
   (or exactly `"21"`) and `OS_ARCH="aarch64"`;
2. otherwise `java_home -F -v 21 -a arm64`.

When neither finds one, it reports the JDK as missing, and
`JavaBoot.javaHome` throws `NoJDK`. `EngineHost` then shows
`JDKMissingView` ("macTAK needs Java 21", Temurin and Zulu links, Quit),
not the raw error. Every failed start, `NoJDK` or not, is now also
written to stderr as `macTAK: the map didn't start: …`.

The README's "Running macTAK" section lists the prerequisite, and the
docs site picks it up from there.

### Tests

`JavaBootTests` uses fake `$JAVA_HOME` directories for JDK "98", which
no machine has. A JDK 98 `$JAVA_HOME` is taken; an x86_64 one, a "980.1"
one, and one asked for as 21 are not; with no `$JAVA_HOME`, 98 is
`NoJDK`; a major of `21; true` is an error but not `NoJDK`; and with no
`$JAVA_HOME`, JDK 21 is the one `java_home -F -v 21 -a arm64` names
(skipped where there is none).

A/B: the local model's first draft compared the release line against
`JAVA_VERSION="` but over the length of `JAVA_VERSION="21`, so no
`release` file ever matched. With it back,
`testJavaHomeOfThatVersionIsTaken` and `testJDK21IsJavaHomesArm64One`
fail; with the fix, all 7 pass. The test the model wrote instead only
skipped under the bug.

By hand, with the debug build:

- `requiredMajor` set to "98" for one build: the window shows the panel,
  and stderr has `macTAK: the map didn't start: no arm64 JDK 98 found
  (JAVA_HOME, /usr/libexec/java_home -F -v 98 -a arm64)`.
- With "21": the map starts and renders as on main. The `GL error 0x0501`
  lines in the first frames appear on main's bundle too (9 there, 8 here,
  in 20 s).

A Mac with no JDK at all is checked in the clean VMPal VM, as part of
issue #152 and #386 PR g.

The full `swift test` run: `Executed 542 tests, with 2 tests skipped and
0 failures`.
