# Changelog

All notable changes to macTAK. Versions follow the roadmap gates
([docs/roadmap.md](docs/roadmap.md)): each completed gate bumps the minor
version — 0.1.0 G0, 0.2.0 G1, 0.3.0 G2, 0.4.0 G3 — and dates are the merge
dates.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added

- Data Package Map Select (G4.5c3): Map Select on "Select Items" starts
  5.5's map select. A click toggles a marker, a route (its line or a
  waypoint) or a range and bearing line. Self, SPI markers, and items
  with `atakRoleType`, `emergency` or `nevercot` are refused ("Cannot
  select this item."). Done adds the selection to the package, or goes
  on to New or Existing. Close, or Done with nothing selected, toasts
  "No map item selected".

- macTAK builds its own Java runtime (#388, first part): OpenJDK 21.0.13.1
  from the `jdk-21.0.13.1-ga` tag, pinned in `dev/deps/deps.lock` (so the
  CVE watch covers it) and built by `make jdk-runtime`
  (`dev/jdk/build-runtime.sh`), then trimmed with jlink to the 15 modules
  the engine needs: 84 MB, vendor "macTAK", linking only macOS, needing
  macOS 11.0. The script fails if the runtime isn't the pinned version,
  lacks a module, or links or needs anything outside that. CI builds it on
  a cache miss (`jdk-runtime` job) and checks a cached one the same way.
  Building it needs Homebrew's autoconf, now in the Brewfile, and Xcode's
  Metal Toolchain. The app ships it (next entry).

- MacTAK.app carries its own Java runtime (#388): `make app` stages the
  `make jdk-runtime` build in `Contents/runtime/Contents/Home`, and the
  app always starts it, so nothing needs installing. `MACTAK_JAVA_HOME`
  points the app at another JDK 21 for development; `JAVA_HOME` is
  ignored inside the app. A missing or damaged runtime shows the reason
  in place of the map. bundle.sh fails if the engine's jars need a Java
  module the runtime lacks (jdeps), check-bundle.py checks the runtime's
  Mach-O files like the rest, and `make test-app-bundle` requires the
  app's JVM to load from Contents/runtime. The clean-VM check now runs
  with no JDK in the VM.
- A dependency watch for the libraries macTAK builds from upstream
  source (#389): each `dev/deps/deps.lock` pin names its NVD product, its
  release-monitoring.org project and a search word. A pull request that
  adds or changes a pin fails when NVD has a CVE for the new version,
  unless `dev/deps/cve-waivers.txt` waives it until a review date. Every
  Monday a job writes each pin's CVEs, the untagged CVEs that need a
  reading, and newer upstream releases into one GitHub issue.
- The mesh encryption key, part b (G5, #310), with ATAK 5.5's preference
  import:
  - **Mesh settings**: 5.5's "Configure AES-256 Mesh Encryption" dialog
    with its strings. Generate Key writes a key file to
    `atak/config/prefs` and offers to load it, Load Key loads a `.pref`,
    and Forget Key clears the key.
  - **`PreferenceControl`**: 5.5's `loadSettings`, in full. It reads every
    preference block and class, decodes keys and values, keeps
    `exclusiveConnection` write-once, and adds `cot_streams` connections
    as servers. A `networkMeshKey` goes to the Keychain; passwords are
    not stored.
  - **`ImportPrefResolver`**: a `.pref` imported through the Import
    Manager is copied to `atak/config/prefs` and loaded as the new
    Preference Management › Import Preferences Action says
    (Allow/Prompt/Deny, as 5.5). Its passwords, certificate locations
    and mesh key are scrubbed from the copy afterwards.
  - **Data packages**: a server package's `.pref` files now load their
    other preferences too, the mesh key among them.

  `PreferenceControlTests` covers the loader, the resolver, the scrub and
  the key file. `PreferenceServerTests` covers a stream becoming a server
  and a package's key reaching the Keychain.
- The mesh encryption key, part a (G5, #310). The mesh is encrypted with
  ATAK 5.5's `networkMeshKey`, through commo's `setCryptoKeys`. Keys are
  set when the app starts and again whenever the key changes. 5.5's rule
  is kept: a key of 64 characters is split into two 32-character halves
  as UTF-8, and any other length means no key. The key is kept in the
  Keychain under 5.5's service and account names. Settings, `.pref` and
  data-package import of the key come in part b. `MeshTests` checks that
  peers with the same key see each other, and that a plain peer or one
  with a different key hears nothing.
- The G4 plan in `docs/roadmap.md`: import parity with ATAK 5.5, as
  milestones G4.0–G4.8 and an exit run. It replaces the first G4 plan
  (#284, #285), whose Swift↔C++ JNI bridge, Swift copy of the feature
  model and Swift-side SpatiaLite didn't match how macTAK is built. Swift
  reaches the engine through `mactak.engine.EngineBridge`, the engine
  parses and stores the files, and the app ports 5.5's import resolvers
  and Import Manager to Swift. No G4 code yet.
- The G4 plan, `dev/g4/NOTES.md` (G4.0): 5.5's import flow read at the
  pin, macTAK's starting point, and the milestones' PRs and gates. G4
  follows ATAK (owner, 2026-11-29): all four Import Manager sources,
  every resolver in 5.5's list, 5.5's exporters, and an exit compared
  with ATAK 5.5 running in an Android emulator. Reading 5.5 showed that its live import
  API is takkernel `shared`'s `gov.tak.api.importfiles` resolvers; the
  app's `Import*Sort` classes are deprecated. The roadmap now names the
  resolvers.
- The file overlays' store (G4.1a), as ATAK 5.5's `WktMapComponent` keeps
  it. The engine opens one feature store at `Databases/spatial2.sqlite`
  under the app's ATAK directory (`Application Support/macTAK`), with its
  "Spatial Database" layer, and registers FalconView and OGR as 5.5 does.
  `EngineBridge` can add, remove and list its files, and adds parse off
  the render thread. At launch the app drops stored files that are gone
  and scans `overlays/` with Swift ports of 5.5's eight content sources
  (KML/KMZ, SHP, GPX, GML, GeoJSON, LPT, DRW, MVT). A CI render gate
  (`dev/g4/test/overlay-store.sh`) adds a KML while the map runs, then
  relaunches, removes it, and relaunches again.
- 5.5's import resolvers (G4.1b): Swift ports of the kernel's
  `ImportResolver` (copy, move or in place, with 5.5's precedence and
  destination rules), `ImportKMLResolver`, the callback registry, the
  importer manager, `GetKernelSorters`' order, and the one-file
  (`ImportFileTask`) and directory (`ImportFilesTask`) imports. Each file
  overlay content source registers its importers as 5.5's does, so a
  sorted KML reaches the overlay store. At start-up the app imports what
  is waiting in its `atakdata` directory, as 5.5 does.
- 5.5's Import Manager (G4.1c), at File › Import…: "Select Import Type"
  offers Local File (5.5's Local SD, renamed for a Mac), an open panel for
  files and folders with 5.5's import
  extensions, and Choose App…, an open panel for any one file, which is
  moved in without a strategy prompt, as 5.5's is. After Local File,
  "Suggested Import Strategy" asks Copy, Move or Use In Place every time; 5.5 never shows its "remember this choice" box, so
  neither does macTAK. The pick and overwrite prompts are 5.5's, and
  failures show "Import Cancelled" with their reason. Imports post 5.5's
  notices as macOS notifications ("Starting Import", "Finished Import",
  which goes to the file when clicked, "Failed Import", "Error processing
  file") and zoom to the file. A file imported again keeps its
  visibility.
- The Overlay Manager's File Overlays (G4.1c): a list per file type and a
  row per imported file (per root folder), with 5.5's counts. A row shows
  or hides its file, which stays so across launches, and its button goes
  to the file. Multi-Select Delete removes a file from the map and the
  disk, as 5.5 does. Show All off keeps the rows with a feature in view;
  Self-Authored hides them. The CI overlay gate also hides a file, checks
  it stays hidden after a relaunch, then shows it again.
- 5.5's KML Link and HTTP URL (G4.1d). The Import Manager's two remote
  sources open 5.5's add dialog: a name, a URL with its history, auto
  refresh (at least 10 s) and "remove local content upon shutdown". An
  HTTP URL downloads the file and imports it as any import does. A KML
  network link downloads with every link inside it, imports them where
  they land, and refreshes on its interval, its inner links too. A
  `.kml` of network links or an `.xml` of resources imports as links.
  Sites that ask for a login get 5.5's "Login to" prompt, and the login is
  kept in the Keychain. A TAK server's own https:8443 URLs use its client
  certificate. Resources are kept in 5.5's `import_links.xml` format.
- The Overlay Manager's Network Resources (G4.1d): each resource with its
  status, type and inner links, an eye for its overlays, and 5.5's
  Download/Stream, Edit and Delete (local content only, or the resource
  too). A resource shared as CoT `b-i-r-r` is added with a notice.
- GPX, shapefiles, GeoJSON, GML and KMZ import (G4.2a), with ATAK 5.5's
  resolvers and checks. That includes zipped shapefiles and zipped GML,
  which 5.5's zipped readers parse inside the zip. A KMZ must hold
  vectors and open in OGR as KML. A KML Link to a KMZ now imports it too,
  so GhostMaps' KMZ links work as in ATAK. As in 5.5:
  - a zipped GeoJSON is copied into `overlays/` but not drawn;
  - a GPX import shows "Importing GPX Route: <name>" and makes no route,
    because 5.5's callback never reads the file.
- GeoPackage import (G4.2b), as ATAK 5.5's `GeoPackageImporter` does it.
  Each file gets its own layer under File Overlays › Geopackage, and the
  imports are remembered across launches. GeoPackages in `overlays/` open
  at launch. Importing a file that hasn't changed says "Skipped Duplicate
  Import". The engine's GeoPackage check wanted SpatiaLite 4.2 or later
  but compared only the minor number, so it rejected the bundled 5.1; a
  patch compares the whole version. As in 5.5:
  - a layer shows only when zoomed in past a level worked out from its
    extent;
  - a table whose name needs quoting in SQL (`my-table`) fails to import;
  - a table row under a GeoPackage has no Go To, and deleting it does
    nothing; delete the file's row instead.
- The Data Packages list (G4.5c, part 2), as ATAK 5.5 has it, in the
  Overlay Manager, opened by the Data Package tool (toolbar, or File ›
  Data Package). Each package saved or imported here is a row, with
  who made it, its size (yellow from a third of the 20 MB limit, red
  from two thirds) and its map items and files. + creates a package:
  pick files, or rows in the Overlay Manager, then New (named
  "DP-<callsign>") or an Existing package. A package's menu edits its
  name and remarks, adds items, saves it, or deletes some of its
  contents. Delete asks whether to leave the package's contents or
  remove them from the map and the device. A content row extracts an
  item the device no longer has, opens a file, shows a file's details
  with its MD5, or removes the item from the package, the map, or
  both. Quitting with unsaved packages asks whether to discard them.
  Adding items by clicking on the map comes next (G4.5c, part 3);
  sending, server download, the transfer log and lasso come with G5.
- Data package building (G4.5c, part 1), as ATAK 5.5 does it: a package
  of map items (markers, routes, range and bearing lines) and files is
  written as a zip ATAK reads, kept in `tools/datapackage` and recorded
  as saved here, without being unpacked again. A package built here and
  imported on another map gives back the same items and files. The Data
  Packages list that builds them comes next (G4.5c, part 2); sending a
  package, downloading one from a server, the transfer log and lasso
  selection come with G5.
- Data package import (G4.5b), as ATAK 5.5 does it. A data package
  (`.zip` or `.dpk` with a manifest), or a zip that is nothing else, is
  copied into `tools/datapackage` and unpacked: its overlays, markers and
  other files go where ATAK puts them, and its CoT goes onto the map. A
  package dropped into `tools/datapackage` by hand is unpacked too, and a
  relaunch doesn't unpack it again. As in 5.5, a package's shapefile shows
  only after the next launch. The Data Packages list comes with export
  (G4.5c), and the server settings and certificates inside a package with
  the preference and certificate import (G4.7).
- CoT file import (G4.5a), as ATAK 5.5 does it. A `.cot` file is imported
  as if the network had brought it: its marker, route, line, contact or
  chat message appears, and the file itself isn't copied anywhere. A
  `.cot` file left in the app's atakdata folder is imported at start-up
  and then deleted, so it isn't imported twice.
- The MVT import resolvers (G4.4b), as ATAK 5.5 has them: `.mvt` and
  `.mbtiles` files go to the "Mapbox Vector Tiles" overlays only when the
  engine reads them as MVT feature content. ATAK 5.5 registers no such
  reader, so neither resolver ever matches there, and neither does here.
  ATAK shows a vector `.mbtiles` as imagery instead, which comes with the
  imagery import (G4.7). The plan to build GDAL's MVT driver is dropped:
  nothing 5.5 uses needs it. The Overlay Manager's Mapbox Vector Tiles
  list takes 5.5's icon.
- DTED imports (G4.4a), as ATAK 5.5 takes it. A DTED cell (`.dt0`–`.dt3`)
  is moved into the app's `DTED/` folder under the name its header gives
  (`w123/n37.dt1`), and zipped DTED (`.zip`, `.dpk`) is unpacked there
  under 5.5's names, with "Importing DTED" and "DTED Import Completed"
  notices. The map now serves `DTED/` as 5.5 does: heights over a new cell
  answer at once, and the terrain is rebuilt over it within about 10 s,
  without a relaunch. As in 5.5, the Import Manager offers zipped DTED but
  not single cells, and an imported cell is moved, not copied.
- FalconView drawing (`.drw`) and local points (`.lpt`) files import
  (G4.3), as ATAK 5.5's `ImportDRWResolver` and `ImportLPTResolver` take
  them: an Access database whose `Main` or `Points` table has a row is
  sorted into `overlays/` and drawn by the engine's FalconView reader.
  Lines, shapes and fills keep FalconView's colours, and local points use
  5.5's FalconView icons (`lpticons`, "blue local" when a point names
  none). Their Overlay Manager lists take 5.5's DRW and LPT icons. As in
  5.5, the LPT resolver is named "GPX File", a name the Import Manager
  shows only when it asks which of several matching resolvers to use.
- A file overlay's features can be restyled (G4.2c3) with ATAK 5.5's
  style editor: colour, line thickness, fill opacity and a point's image
  (5.5's Markers, Mission and Spot Map icons). It opens from the details'
  edit button, from a folder's or a feature's edit button in the Overlay
  Manager (up to 500 features), and from Multi-Select's new Edit Features,
  which edits every checked list, folder and feature. Each change goes to
  every feature at once, the map redraws them, and they are kept across a
  relaunch. As in 5.5:
  - the details' edit button always looks in the file overlays' store, so
    for a GeoPackage's feature it changes nothing (or a file overlay's
    feature with the same id);
  - a folder with features of its own edits only those, not its
    sub-folders';
  - a Spot Map icon draws as a plain dot, with no icon in its row.
- A click on a file overlay's or a GeoPackage's feature opens its details
  (G4.2c2), as ATAK 5.5's feature drop-down does: a Metadata tab with the
  feature's HTML (or a table of its fields) and a Details tab with its name,
  location and remarks. A right-click opens 5.5's feature menu: Details,
  Range & Bearing from Here, Hide, and Labels for a line or a shape. A
  feature's row in the Overlay Manager opens its details too.
- File Overlays rows open (G4.2c1), as ATAK 5.5's Overlay Manager opens
  them: a row lists the folders below it, then its features by name (or
  by distance, under 2,000 of them), each with its style's icon in its
  colour (a KMZ's own icons and icons over the web included, with 5.5's
  icon cache and its seeded Google Earth icons), its position, and its range and
  bearing from you. A click on a
  feature goes to it: a point as a marker, a line or shape fitted to the
  view. A feature's eye hides it alone, and Multi-Select deletes it from
  the store, not the file; both last a relaunch. A GeoPackage's features
  have neither, as in 5.5. The search finds features by name (a single
  letter matches the start), up to 250 per list, in view when Show All is
  off. As in 5.5, a KML's nested folders each show as a row of their own
  at the top, because the KML driver names a layer by its folder alone.

- Chat Preferences › History Preferences › Clear History, as 5.5 has it
  (`ChatPrefsFragment`). A new Chat Preferences tab in Settings asks
  "Are you sure you want to clear chat history?" (Yes / No), then removes
  the whole chat history and every user group, as 5.5's
  `GeoChatService.clearMessageDB` does, and shows "Chat History deleted"
  for 2 seconds, as 5.5's short toast does. 5.5 deletes the chat file
  securely; macTAK overwrites the cleared rows and empties the write-ahead
  log, so nothing cleared stays on disk. The chat's "data not saved"
  message names this setting.

- `tak://` links (G3.2f), as 5.5 takes them: a TAK Portal's enroll and
  preference links, or a QR code's, open in macTAK (`Info.plist` registers
  the `tak` scheme, as 5.5's manifest does). Each is asked about over the
  map in 5.5's words before anything happens, one at a time.
  `tak://com.atakmap.app/enroll?host=…&username=…&token=…` asks "Would you
  like to perform quick enrollment as … with the server …?"; Yes is a Quick
  Connect (G3.2e) with the token as the password, as 5.5's
  `CotMapComponent` calls `onEnrollmentOk`, and a failure is shown and
  keeps no server.
  `tak://com.atakmap.app/preference?key1=…&type1=…&value1=…` asks "Would
  you like to apply the configuration from an external source?" and lists
  what it sets; Yes sets them, read as 5.5's `PreferenceControl` reads
  them (`string`, `boolean`, `integer`, `long`; no type is a string).
  Unlike 5.5, which writes any key a link names, macTAK sets only the
  preferences it keeps (the self details: callsign, team, role, custom
  role, unit type, remarks and the reporting rates) and names the rest as
  unused; a link can't reach the app's other settings. A link macTAK can't
  use is refused with its reason, where 5.5 drops it silently, and nothing
  prints the token, which 5.5 logs. 5.5's third link,
  `com.atakmap.app/import`, isn't handled yet. A failed enrollment shows a
  system error by its localized text, not its raw dump (`TakLinkTests`,
  `TakLinksTests`, `ErrorTextTests`).

### Changed

- ngtcp2, static in commo, moves from 1.27.0 to 1.27.1, Homebrew's
  current `libngtcp2` release (`dev/g1/fetch-ngtcp2.sh`; `dev/g1/NOTES.md`
  §G1.50). 1.27.1 copies a validated path's DCID flags before it starts
  path validation; the release names no CVE. The tarball's checksum
  matches Homebrew's formula. QUIC, the TLS floor, commo HTTPS and the
  app tests pass on 1.27.1.

- `Brewfile.lock.json` follows Homebrew to gdal 3.13.4_2 (the network
  tests' control `ogrinfo` and `gdal_translate` only), which failed CI's
  lock freshness check. Both GDAL network canaries pass on 3.13.4_2
  (`dev/g1/NOTES.md` §G1.50).

- Every library the app ships moves off Homebrew, to macTAK's own builds
  from pinned upstream source (#386), part a:
  - **Built in `dev/deps`:** minizip (zlib 1.4's `contrib/minizip`),
    uriparser, freexl, libKML and assimp, plus Boost's headers for
    libKML. Same versions as the Homebrew pins they replace. assimp
    builds only the OBJ, COLLADA and PLY importers, the formats ATAK
    5.5's model providers open, and no exporters.
  - **`build-deps.sh` splits into recipes:** `dev/deps/lib.sh` holds
    the fetch-and-verify helpers, `dev/deps/recipes/` one file per
    library. `deps.lock` gains a `verify` column: `upstream` when the
    sha256 is the project's own, `self` when the project publishes none
    and it was computed here.
  - **Three bundle checks:** `check-provenance.py` fails on a library
    from outside macTAK's own builds, on a Homebrew package not in
    `dev/deps/homebrew-allowlist.txt` (shrinks each PR of #386), and on
    Electron's prebuilt ANGLE; `check-closure.py` fails when one library
    loads from both Homebrew and our builds; `check-bundle.py` warns
    (doesn't fail) on a Mach-O file, jars included, built for a macOS
    newer than 27.0. Each has an A/B test in `dev/deps/test-*.sh`, run
    in CI.
  - **On a dev Mac:** `app/bundle.sh` now needs ANGLE built from
    source (`make angle-from-source`, about 14 GB once); a pair copied
    from an Electron app fails the provenance check.
- Part b of #386: the compression and image libraries leave Homebrew.
  - **Built in `dev/deps`:** zstd, liblzma (xz), libjpeg-turbo, libwebp,
    libtiff and OpenJPEG, at the Homebrew pins they replace. libtiff keeps
    every codec Homebrew's has (JPEG, WebP, zstd, LZMA, zlib), now on
    these builds; PROJ reads its grids through it and GDAL's JPEG 2000
    driver links this OpenJPEG. Only libraries ship: no command-line
    tools (so none of xz's GPL tools), and zstd without its pre-0.8
    legacy formats.
  - **Signed tarballs:** `deps.lock`'s `verify` column gains `gpg`, for
    projects that sign their releases instead of publishing a sha256
    (xz, libjpeg-turbo, libwebp, libtiff). Their keys are in
    `dev/deps/keys/`, their signatures in `dev/deps/sigs/`, and
    `dev/deps/verify-signatures.sh` checks each against its own key
    alone; the deps-watch workflow runs it on every pull request that
    touches them.
  - **Homebrew allowlist:** 17 packages down to 11.
- Part c of #386: sqlite, GEOS and librttopo leave Homebrew, so `dev/deps`
  now takes no library from Homebrew, only its build tools.
  - **Built in `dev/deps`:** sqlite 3.55.0, GEOS 3.15.1 and librttopo
    1.1.0, at the Homebrew pins they replace. The engine, GDAL, PROJ and
    libspatialite link these; the engine still pins sqlite by full path,
    so the process keeps one sqlite.
  - **sqlite has only what macTAK uses:** R-tree and column metadata.
    Full-text search, Geopoly, sessions, JSON, math functions and
    extension loading are left out; a received database that uses them
    opens, but those tables or functions don't work.
  - **SHA3-256 pins:** `deps.lock`'s `verify` column gains `sha3`, for
    sqlite.org's published SHA3-256; `verify-signatures.sh` checks it.
  - **Homebrew allowlist:** 11 packages down to 8.
- Part d of #386: the engine's Access reader and its glib stack leave
  Homebrew.
  - **Built in `dev/deps`:** gettext 1.0's libintl, PCRE2 10.49, glib
    2.90.2 and MDB Tools 1.0.1's libmdb, at the Homebrew pins they
    replace (the licence inventory's glib row, still at 2.90.1, is
    corrected). The engine finds glib in `dev/deps/dist` instead of
    Homebrew.
  - **Trimmed builds:** PCRE2 is 8-bit only with no JIT; glib has no
    translations or introspection data; only libintl is built from
    gettext and only libmdb from MDB Tools.
  - **Build tool:** meson joins cmake, ninja and pkgconf in the Brewfile,
    for glib's build.
  - **Homebrew allowlist:** 8 packages down to 4: abseil, libxml2,
    OpenSSL and protobuf.
- Part e of #386: commo's libraries leave Homebrew, so the app ships no
  Homebrew library at all.
  - **Built in `dev/deps`:** OpenSSL 3.5.10 (with its legacy provider),
    libxml2 2.15.4, abseil 20260817.0 and protobuf 37.0, at the Homebrew
    pins they replace (the licence inventory's protobuf row, still at
    36.2, is corrected). commo, its static curl and ngtcp2 build against
    them, and `dev/deps`' own protoc generates commo's C++.
  - **OpenSSL reads no config from the build machine:** its built-in
    config, provider and engine folders point at a folder under
    `/var/empty`, which only root can write, instead of Homebrew's or the
    build folder. The app keeps pointing it at the bundled legacy
    provider; `atak-headless` and `make test-app`, which run commo
    outside the app, now point `OPENSSL_MODULES` at `dev/deps`' copy.
  - **Fewer abseil libraries:** commo links with `-dead_strip_dylibs`, so
    the app ships only the abseil libraries commo and protobuf-lite load:
    79, down from 96. protobuf-lite alone links 79.
  - **nlohmann-json** (the JSON header the engine's glTF loader compiles
    in) comes from its signed release instead of Homebrew, and gains the
    licence inventory row it was missing.
  - **Homebrew allowlist:** empty. Homebrew still provides the build
    tools, and openssl@3's command-line tool for the TLS tests'
    throwaway certificates.
  - **CI's `dev/deps` cache is keyed on the SDK version**, and so is
    `build-deps.sh`'s stamp: a macOS 26 job had restored a glib built on
    the macOS 27 SDK, which calls `pipe2`, missing on macOS 26.
  - **gettext's download** comes from GNU's main server: the mirror
    redirector sent it to a mirror with a broken certificate.
- Part f of #386, the close-out: the Homebrew allowlist is gone, and the
  Maven jars are pinned.
  - **No Homebrew library ships, by rule:** `check-provenance.py` fails a
    bundle that ships any Homebrew library; `homebrew-allowlist.txt` and
    its `MACTAK_HOMEBREW_ALLOWLIST` override are deleted. The licence
    check and the bundle's source offer read `dev/deps/deps.lock` instead
    of the Brewfile.
  - **Every Maven jar and pom is pinned by sha256:** Gradle's dependency
    verification (`dev/g1/kernel/gradle/verification-metadata.xml`, 178
    components) covers the kernel build and every later Gradle run (the
    kernel tests and the Java oracles), and the Gradle 8.13 download is
    checked against Gradle's published sha256. android-port, built from
    source, is trusted by name, and resolves only from the build's private
    Maven repo, which serves nothing else.
  - **JOGL's and gluegen's natives jars no longer ship** (12 jars, every
    platform's): macTAK renders through its GLES shim on ANGLE, so
    nothing loads them. The class jars stay.
  - **The OSV scan now reads the jar pins.** Seven shipped jars, at ATAK
    5.5's versions, have advisories: Bouncy Castle 1.78.1, commons-text
    1.9, commons-lang3 3.11, guava 30.0, org.json 20220924 and okio
    3.2.0. They stay for parity, waived in
    `dev/g1/kernel/gradle/osv-scanner.toml` until 2027-06-16; #399
    tracks them. Build- and test-only jars are waived per package and
    version as not shipped; `dev/deps/check-osv-waivers.py` (CI and
    `make lint`) fails if any of them is in `licenses/engine-jars.txt`.
- Part g of #386: the bundle is checked on a clean Mac.
  `make clean-vm-launch` (`dev/clean-vm/launch-test.sh`) reverts a VMPal
  macOS VM that has never built macTAK to its snapshot (no JDK, no
  Homebrew), copies the bundle in and checks it. The first run passed on
  macOS 27.2.1 (#152) with a pinned Temurin 21 installed in the VM; since
  the app carries its own runtime (#388), the VM stays without a JDK.
  It checks:
  - the bundled imagery is on screen;
  - every library dyld loads comes from the app's own files (Frameworks,
    its binary, its Java runtime) or the system, and libjvm from the
    app's runtime;
  - `--check-comms-runtime` and `--check-symbols` pass;
  - the VM's copy and a copy on the dev Mac meet through OpenTAKServer,
    whose ports a relay container publishes on the VM-only network.
- abseil and protobuf-lite are static, inside commo (#401): the bundle
  ships no abseil or protobuf dylib: `Contents/Frameworks` drops from
  117 files to 36. Abseil keeps process-wide state (logging,
  synchronisation), so two copies of it in one process are unsafe, and
  `libcommoncommo.dylib`, abseil's one user, is the only dylib that gets
  one: it calls abseil's logging directly, from protobuf's inline
  CHECKs, and uses protobuf-lite. The JNI library names
  `-lprotobuf-lite` on its link line but resolves no symbol from it, so
  it gets no copy. The two recipes build static, position-independent
  archives and `dev/g1/build-commo.sh` links them into libcommoncommo
  and checks the result: it fails if either commo dylib loads a shared
  protobuf, abseil or utf8_range, if libcommoncommo lacks protobuf or
  abseil symbols, or if the JNI library defines any protobuf or abseil
  symbol of its own. The Abseil and Protocol Buffers rows in
  `licenses/inventory.csv` and `THIRD-PARTY-NOTICES.md` now read
  "static inside `libcommoncommo.dylib`", as curl and ngtcp2 already do;
  their notices still ship.
- `AppDelegate.init`, the app's wiring, is split into named steps (audit
  S1, #381): the stores and the file-import setup become static factories
  in `AppDelegateSetup.swift`, the Data Packages list a factory too, and
  the closures that only link built objects move after `super.init()`
  into `linkDataPackageEvents`, `linkPreferencesAndImports`,
  `linkOverlayManager`, `routeMapInput` and `followMapChanges`. No
  behaviour change.
- The Overlay Manager's model moves into MacTAKComms (audit S5), behind
  `OverlayManagerHost`, the app's side (the map's view, goTo, the point
  and route editors, the Data Packages dialogs), and gains tests: a
  row's title, a click's select and go-to, Multi-Select's Delete, and
  the distance sort's reference point. No behaviour change.

- Clean-code audit leftovers: the unused `ChatStoreError` alias is gone,
  `MeshConfig` takes the chat group from `ChatRoom.meshAddress` and
  `meshPort` instead of repeating them, and `MetalView` names its 72
  points per inch once. A garbled sentence in the entry on timing-free
  comms tests is fixed. No behaviour change.

- Java-millisecond conversions go through `Cot` (audit S6, S7, N9).
  `Cot.millisRoundedDown` and `Cot.date(millis:)` join `Cot.millis`,
  replacing hand-written conversions in the chat, map item, file info and
  remote resource stores and ChatStore's private copies; each keeps its
  rounding. Data Packages and Remote Resources share one
  TIME_FORMAT_FULL formatter (`TimeFormats.full`), and the range and
  bearing line's one-day stale is named `staleSeconds`, as routes' and
  chat's now are. No behaviour change.

- The G4 plan gains the rest of ATAK 5.5's elevation (`docs/roadmap.md`,
  `dev/g4/NOTES.md`). G4.4c is DTED streaming: missing level 0 cells
  under the view downloaded from the elevation server, 5.5's two
  settings and its Elevation Downloader. G4.4d is tiled terrain:
  streaming-tiles configs and terrain tile containers imported as
  elevation sources, 5.5's Elevation Manager and DTED coverage outlines.
  G4.4e is elevation use: Force DTED Elevation, and Pull Elevation Mode
  with the coordinate entry dialog it needs. G4.4f is the elevation
  overlays: terrain slope, heat map, the nadir toggle, viewshed and
  contour lines, with 5.5's three-tab viewshed tool. G4.4g is the route
  elevation profile: the chart, seeker, totals, self on the route, and
  viewshed and line of sight from the seeker.
- The G4 plan also gains G4.9–G4.13 and more of G4.8 from ATAK 5.5:
  Map Layers with the whole Map Controls group (G4.9); 3D models and
  WFS (G4.10); route tools, including route navigation (G4.11);
  rubbersheeting (G4.12); track history (G4.13); and Tile Capture with
  the media and video exporters (G4.8).
- The G4 plan also gains marker attachments with the image viewer they
  need (G4.14), the TAK.gov link for synced map sources (G4.15),
  hashtags (G4.16), vehicle shapes (G4.12), and Image Capture and FTP
  upload (G4.8).
- The G4 plan also gains drawing shapes: shapes received by CoT
  (G4.5d), KML imported as shapes (G4.2d), the drawing tools (G4.17);
  and 5.5's GRG overlay (G4.7a).
- The G4 plan also gains 5.5's grid lines (G4.9d, from #347).
- The G4 plan gains a build order, with shapes first among the new
  work and a checkpoint run halfway; the data package lasso moves back
  from G5 as G4.5e.
- The graphics canary's descriptor check (`GraphicsSelfTest`, issue
  131) runs one open-decode-recycle round before counting. On some Macs
  the first decode starts the AWT toolkit, whose Metal pipeline keeps the
  JBR's `shaders.metallib` open for the life of the process: one file
  held once, not a leak, which turned the check red (66 → 67) on the
  contributor's machine. The warm-up decodes its own file and shares one
  `decodeOnce` helper with the 20 measured rounds; a real per-round leak
  still fails (67 → 87 with `recycle()` removed), and so does a leak on a
  file's first open. An unreadable `/dev/fd` now fails the check instead
  of passing it. From Benjamin Hodgens's #305, which this replaces.
- Multi-Select in the Overlay Manager first asks for the action, as ATAK
  5.5's "Choose Multi-Select Action" does: Edit Features (G4.2c3) or
  Delete.
- Feature clicks, the Metadata tab and web icons now behave as in ATAK
  5.5 (G4.2c1, G4.2c2), where they had differed:
  - A click's hit test runs 5.5's order. The file overlays and the
    GeoPackages are tried in an order fixed for a launch (5.5's
    `IdentityHashMap`), every GeoPackage is asked, and the hits sort by
    z-order, then the newest map item. Before, the GeoPackage drawn on top
    always won.
  - The Metadata tab answers a request from the feature's file as
    text/html, read whole (there was a 4 MB cap). A plain KML, or a
    missing entry, falls back to the app's own asset at that path, as
    Android's WebView loads `file:///android_asset/`.
  - A KMZ's icons are read whole too (the same 4 MB cap is gone).
  - A web icon keeps only its status. Once loaded, it's loaded again
    through the bitmap loader on each draw, and its row isn't redrawn
    when it arrives.
- The app's map no longer opens on a bundled vector layer (G4.1a): its
  overlays are the files in its ATAK directory's `overlays/` and store,
  as in 5.5. `app/bundle.sh` drops `--layer` and the San Francisco
  landmarks fixture, and `launch.json` drops `layers`. The G2 harness
  keeps `--layer`.
- The altitude checks and the stale time are 5.5's, once each (G3
  clean-code audit, item d). Seven places checked an altitude or an
  error against CoT's unknown value (`9999999`) themselves. Now the CoT side uses
  `CotPoint.isInvalid`, the kernel's own test, and the map, the reports
  and the Overlay Manager use `CotPoint.validAltitude`, 5.5's
  `GeoPoint.isAltitudeValid` (the existing `Altitude.isValid`). The
  contacts and the CoT markers each worked out 5.5's `autoStaleDuration`;
  both now use `CotEvent.autoStaleDuration`, a port of `MarkerImporter`'s
  arithmetic. `Cot.millis` gives a time as Java's milliseconds.
- One delete task importer, as 5.5 has (G3 clean-code re-audit, N2).
  The CoT markers, the R&B lines and the routes each read a delete task
  (`t-x-d-d`) themselves, three copies of 5.5's `CotDeleteImporter`
  checks. Now `CotDelete` (in `MacTAKCot`) reads the task as the
  importer does, and `MapItems.importDelete` acts on it once, for every
  kind of item: a force delete removes the item the task names, and a
  plain one makes a marker or contact stale. The routes, the R&B lines
  and the archive also had their own copy of 5.5's `ImportResult`; they
  share one now, with 5.5's names (`success`, `deferred`, `failure`).
  `MapItems` parses each heard event once and hands it to every store.
  Before, each store parsed the XML again.
- The team default and the chat's repeats, named once (G3 clean-code
  audit, item d). The default team, `"Cyan"`, was typed in three places;
  it is now `GroupDetail.defaultTeam`, named after 5.5's `locationTeam`
  preference default. In `ChatService`, the delivered and read receipts
  are sent by one `sendReceipt`, and the three "everyone but me" filters
  are one `others`. The chat's store errors are handled in `ChatStore`
  itself, as 5.5's `ChatDatabase` handles its own: no store call throws
  any more (only opening the file does), so `ChatService` has no
  error handling of its own, and `createGroup` and `deleteGroup` no
  longer throw. Before, the thirteen calls dropped their errors (`try?`)
  in `ChatService`. "Unread" is now written once, in the store:
  `markSeen` marks a room's unseen incoming lines and returns them for
  the read receipts.
- The map's items in one place, `MapItems` (G3 clean-code re-audit,
  N1). The contacts, CoT markers, R&B lines, routes, which of them are
  hidden, and `MapLocator` now live in one type in `MacTAKComms`, and
  everything that follows them asks it. Before, about eight places listed
  the stores one by one: `ServerConnections` (handing heard CoT to each
  store, the archive's change list, what is kept and how it comes back),
  `OverlayManager`, the Overlay Manager's model, `MapMarkerSync` and
  `MacTAKApp`. A new kind of item, as G4's imports will add, now joins in
  `MapItems` alone. `MapItems.changed` fires once after any item changes,
  this client included, coalesced to one per turn of the main queue and
  after the change has landed. Before, each follower deferred its own work
  that way. Two followers now hear more than before: the map also redraws
  at once when a contact or this client changes, not at the next
  one-second tick, and the Overlay Manager also prunes when visibility
  changes. `ServerConnections` keeps its `contacts`, `markers`,
  `rangeBearing`, `routes`, `visibility` and `mapLocator` properties as
  forwards to `items`, so callers are unchanged; moving them over is the
  re-audit's N7.
- `CommoClient` and the shell harness, tidied (G3 clean-code audit, items
  b and c). `CommoClient`'s three shim-call helpers share one text buffer
  with a named size instead of four copies of `512`, and `connect()` goes
  through the same `endpoint` helper the mesh uses. commo's interface
  error codes are now worded in the shim, by commo's own enum names,
  instead of by position in a Swift array (`describeInterfaceError`,
  tested at both ends of the table). In `mactak-shell`, `tick()` compares
  `EngineBridge.Phase` values instead of the integers 1 and 2, and its
  timer intervals and teardown limits have names. Every log line stays
  the same.
- Three comms tests no longer depend on timing (G3 clean-code audit,
  fragility check). Each sent once after a fixed 0.5 s sleep, or waited
  on a peer's first interface up, which is often its TCP listener and
  not its mesh receiver; on a slow runner the one send went nowhere
  (`SelfReportingTests.testADetailChangeReachesAPeerAtOnce` failed on
  PR #275's CI that way). Now the sending client resends until the peer
  has it (`resend(_:_:until:_:)`, for a `Recorder`), and
  the SA test, where A's reporter sends once on attach and then not for
  30 s, waits until B listens on the mesh SA port first
  (`TwoClients.isListening(onPort:)`).
- One owner for the map tools, `MapTools` (G3 clean-code audit,
  rigidity check). Starting a tool ends the one running, as 5.5's
  `ToolManagerBroadcastReceiver` does, and a click on the map goes to the
  running tool. Before, `MacTAKApp` had one subscription per tool that
  ended each of the others by name (12 calls for 4 tools) and a click
  chain that checked each tool in turn; a new tool had to touch all of
  them. Now a tool is one case in `MapTools`. `MapToolsTests` covers
  every start-while-another-runs pair, each tool's click, a route's
  point as the ground, and the click with no tool running. Behaviour is
  unchanged.
- 5.5's mesh encryption key (`networkMeshKey` → commo's `setCryptoKeys`)
  is a G5 item in `docs/roadmap.md`, to be in place before the product
  ships (owner, 2026-12-03; #310). Until then mesh traffic is sent in the
  clear, and `docs/atak-feature-coverage.md`'s Mesh row says so (#311).
- The gdal pin moves to 3.13.3_8 (`Brewfile.lock.json`, #313), Homebrew's
  rebuild of the same 3.13.3. It had turned the supply-chain
  workflow's freshness check red on every PR. Homebrew's GDAL is only the
  network canaries' control and the fixture scripts' tool; both canaries
  (`make test-gdal-network`, `dev/g2/render/test/gdal-network.sh`) pass
  on it.
- The xz pin moves to 5.8.5 (`Brewfile.lock.json`, #325), Homebrew's new
  release. It had failed the freshness check and stopped every engine
  build at the pin check (first seen on #324). The app ships xz's
  liblzma, which the engine loads through Homebrew's libtiff under
  macTAK's own GDAL. The GDAL/PROJ dist and the engine were rebuilt on
  5.8.5, and `make check-deps`, `make test-render` and
  `make test-app-bundle` pass. `licenses/inventory.csv` and
  `THIRD-PARTY-NOTICES.md` name 5.8.5.
- The notices take their ids as ATAK 5.5 hands them out (smell audit
  2026-12-07, S3). Before, the file overlays, the GeoPackage importer and
  Network Resources each kept their own counter, and DTED used a random
  one. Now there is one `NotificationUtil.reserveNotifyId` for the file
  overlays' and GeoPackage imports and DTED, and 5.5's
  `NotificationIdRecycler` gives the overlays' and remote downloads'
  error notices `SpatialDbContentSource`'s four ids in turn. The Data
  Package notices take 5.5's five ids (62222–62226) in turn, where they
  had cycled through 100; `DataPackages.notify` now reserves the id and
  hands it to the app's `postNotice` hook, where the cycle had been in
  `MacTAKApp`. `NotificationIdsTests` and a new `DataPackagesTests`
  check cover it; the Data Package check fails on the old cycle.
- `MacTAKApp`'s four hand-written "run on the main thread and wait" blocks
  (the callsign, and the engine's OGR, Access and MVT checks for the
  import resolvers) now call its `onMain` helper, as the data-package
  hooks already did (S2). Behaviour is unchanged.
- The sqlite pin moves to 3.55.0 (`Brewfile.lock.json`), Homebrew's new
  release. CI's runners picked it up, and every engine build stopped at
  the pin check (first seen on #344). The app ships Homebrew's
  libsqlite3, the one SQLite for the engine, GDAL and PROJ. The GDAL/PROJ
  dist, the engine with ANGLE, commo and gdal-java were rebuilt on
  3.55.0, and `make check-deps`, `make test-render` and
  `make test-app-bundle` pass. `licenses/inventory.csv` and
  `THIRD-PARTY-NOTICES.md` name 3.55.0.

### Fixed

- The app no longer starts a JDK other than 21 (#388).
  `/usr/libexec/java_home -v 21` answers a version it can't match with
  the default JDK and exit 0 (the trap `dev/jdk.sh` already guards), so
  a Mac with only JDK 17 or 25 got that one. The app now asks
  `java_home -F -v 21 -a arm64` and checks `JAVA_VERSION` and `OS_ARCH`
  in the JDK's `release` file, for `$JAVA_HOME` too.

- The engine's CMake configure no longer warns. The wrapper
  CMakeLists that `dev/g1/build-native.sh` generates asks for CMake
  3.10 or later instead of 3.5, which CMake 4 deprecates, and sets
  policy CMP0177 for ATAK's `install()` rules, which macTAK doesn't use.

- The engine, commo, curl, ngtcp2, microhttpd and GDAL's Java bridge
  are built for macOS 27.0, the supported floor, not for the build
  machine's macOS: their scripts export `MACOSX_DEPLOYMENT_TARGET`, as
  `dev/deps/build-deps.sh` does. The app link no longer warns that
  libcommoncommo was built for 27.2. The engine's link line drops
  duplicate libraries, and `fetch-angle.sh` removes ANGLE's vendor
  signature before rewriting its install name, so neither warns.

- Two Swift concurrency warnings in the app build are gone. The
  password field's Show toggle (`NetworkResourcesUI.swift`) is main-actor
  isolated, as the AppKit controls it flips are, and `AppleGeocoder`
  awaits MapKit's `mapItems` in its own isolation instead of through an
  `@autoclosure`, which Swift 6 would reject. Behaviour is unchanged.

- The "Failed to load system typefaces" error at every launch is gone.
  The engine's `MapTextFormat` reads Android's `Typeface.sSystemFontMap`
  by reflection; macTAK's `Typeface` stand-in now has that table, with the
  three generic families it supports (sans-serif, serif, monospace), so
  the lookup succeeds instead of logging a stack trace. `graphics.sh`
  checks the table and that the engine loads it.

- A data package's 128 MiB size cap now measures the file that is read
  (#361). `DataPackage.open` took the size of a symlink itself, a few
  bytes, so a link to a larger file passed the cap; it now resolves the
  link first and checks the bytes read as well. `ImportParsingTests`
  opens a sparse file over the cap directly and through a link.

- Concurrent remote downloads from one host no longer race on its login
  flags (#362). `RemoteHTTP.Domain`'s `requiresAuthorization` and
  `authorizationFailed` were read and written by parallel `get` calls
  with no lock; they now sit behind a `Mutex`. Behaviour is unchanged.
  `NetworkResourcesTests` downloads from one host 16 times at once.
- A data package's `.pref` files are read one at a time (#359, part b).
  `DataPackage` held every `.pref` entry in memory at once, up to
  16 MiB each with no total, and read a PKCS#12 file again for every
  server that named it, so a small zip whose entries share their data
  could make it hold gigabytes. It now parses the `.pref` files in turn
  and hands them to PreferenceControl one at a time
  (`forEachPreferenceFile`), reads each PKCS#12 file once, and maps the
  package file instead of copying it. `ImportParsingTests` covers both.
- Zip archives are read from disk and their entries inflated into files
  a chunk at a time (#359, part a). `ZipArchive` copied a whole archive
  into memory, undoing the callers' mapped read, and a DTED or mission
  package entry was inflated whole (up to 1 GiB) before it was written;
  5.5's ZipFile reads from disk and streams each entry to its file. The
  reader's header comment no longer claims it refuses overlapping
  entries: it doesn't, and neither does ZipFile. `ImportParsingTests`
  covers the new `extract`.
- A remote import download goes to a file instead of memory (#360).
  `RemoteHTTP` read the whole reply into memory before writing it, so a
  large or endless reply from a remote resource or a KML network link
  grew memory until the app was killed; 5.5 streams it to its file.
  The reply now downloads to a temporary file that the downloader moves
  into place. A connected TAK server's reply was already capped at
  64 MiB by commo. `NetworkResourcesTests` covers it.
- A CoT point's numbers are read as ATAK 5.5's `CotContentHandler` reads
  them, with Java's `Double.parseDouble` (#365). `" 1.5 "` and `"1.5d"`
  are now numbers, and `"nan"` and `"inf"` aren't. A `hae`, `ce` or `le`
  Java can't parse is still unknown.
- A CoT event now shows as it does to an ATAK user (#368). CDATA text is
  kept; `type`, `how` and `version` are trimmed, and an empty `how` is
  `m-g-g`, so the event shows; a leaf's text is trimmed as Java trims it,
  keeping a no-break space. A `lat` or `lon` that can't be parsed gives the
  event at 0,0 with no detail, where it was refused; a missing `time`,
  `start` or `stale` is refused, where it was imported as now.
- A remote import whose URL redirected to another host that asked for a
  login could never log in (#366). macTAK prompted with and retried the
  original URL, and the login header was dropped again on the redirect.
  As ATAK 5.5 does with `conn.getURL()`, the prompt and the retries now
  go to where the first try ended; the login is still saved for the
  original host, as in 5.5.
- Terrain hit tests and the terrain mesh's height lookups could stay one
  terrain update behind (#340). After each update the engine's GL globe
  pointed the list they read at the previous tiles, so when the update
  that brought new heights was the last one (the map at rest after DTED
  loaded), a ray cast went on reading the old, flat tiles: 0 m where the
  ground was at 517 m. It failed CI's DTED and elevation render checks
  now and then and blocked unrelated PRs. A new engine patch,
  `glglobe-raycast-newest-terrain-list.patch`, points that list at the
  tiles just taken from the terrain service.
- A contact on a team ATAK 5.5 doesn't list ("DarkGrey", "lightgrey",
  or a colour code such as "#FF123456") drew white; 5.5 reads it with
  Android's `Color.parseColor`, as macTAK now does. The marker colours
  and the Overlay Manager's icon tints share one port of `parseColor`
  (`AndroidColor`, in MacTAKCot), where each had its own and the
  marker's knew only 12 of Android's 23 names and no codes (smell audit
  S4).
- An option-drag held upward tilted the camera past the horizon, and the
  map's imagery disappeared and did not come back on tilting down (#336).
  The drag now stops at ATAK 5.5's tilt limits (`MapView`'s 0 and 75
  degrees, or 89 with the perspective camera), and a tilt toward the
  horizon stops at a camera collision, as 5.5's `MapTouchController` does.
  `input-bridge.sh` checks that a drag past the horizon stops at the limit
  and that dragging back down brings the ground back.
- With the bundle's 3DEP terrain and DTED in the ATAK directory's `DTED/`
  both loaded, the map drew walls and wedges of imagery along the square's
  edges and patches of coarser imagery, depending on the view (#334). The
  engine's default terrain mixed the two by level of detail, 3DEP near and
  DTED far, and the height steps between the tiles showed. The terrain
  now takes its elevation as ATAK 5.5's `ElevationSourcesHandler` sets it:
  every source in 5.5's default order, joined in one cascade where the first
  source with data wins. That order puts DTED before a GeoTIFF, so where
  DTED has data the terrain is DTED's, as in 5.5 with no Elevation Manager
  order saved; height queries still take the finest data. `dted.sh` checks
  the terrain at two zooms with both loaded.
- CI's `feature-details` render check failed now and then (main at
  bdb28c4, #330's first run): on a slow runner its clicks ran before the
  map's feature layers had settled, so a store not drawn yet found
  nothing and a GeoPackage line answered clicks it wasn't under. The
  render smoke now waits, before `--hit-feature` clicks, until every
  store's hits at those points stop changing, and fails if they never do.
- Unchecking a row under a checked list in the Overlay Manager's
  Multi-Select left the whole list checked, so Delete took all of it; the
  list now unchecks and its other rows stay checked, as in ATAK 5.5.
- The engine's SQLite errors are now `android.database.sqlite.SQLiteException`
  on the desktop, as on Android (#295). `DatabaseImpl` wraps every failed
  native call in one, and the android-port transplant's copy threw
  `RuntimeException("Stub!")` from its constructor, so the engine's
  `catch (SQLiteException e)` and `catch (SQLException e)` blocks
  (`DefaultIOProvider`'s corrupt-database recovery, `Databases`'
  table-info skip, `GeoPackage`, the mosaic databases) never matched. Real
  `SQLException` and `SQLiteException` stand-ins join the others under
  `dev/g2/render/src/android/`. The engine constructs no other Android
  exception class. A canary (`sqlite-exception.sh`, in `make test-render`
  and CI's render job) drives a SQL error through `DatabaseImpl` and
  failed before the fix.
- Drag-resizing the app's window could stop the map ("the map stopped
  (code 1)"). Mid-drag, the window's layer can move on to its next size
  while the engine rebuilds its surface for the last one. The rebuilt
  surface then took the newer size, and the engine treated that as fatal
  ("rebuilt surface did not take the new size"). It now adopts the size
  the surface took, which the next resize asks for anyway. A render check
  (`--resize-race`) reproduces the race in CI and failed before the fix.
- An altitude outside −14,000…76,000 m is now no altitude on the map
  side, as in 5.5 (found porting the checks, item d). Before, only CoT's
  unknown value counted as none, so such an altitude reached the map's
  markers, Go To, the self report's altitude-change check and the
  placed position's altitude source. CoT itself still keeps the value as
  it came, as the kernel does. Every event made here now writes such an
  altitude as unknown, as 5.5's `CotPoint(GeoPoint)` does: the self
  report, a chat message's point, a placed or moved point, and an R&B
  line's start.
- A marker's or contact's stale time is now 5.5's to the millisecond
  (item d). 5.5 works out 1.5 × (stale − start) in whole milliseconds,
  rounding down; macTAK worked in fractions of a second.
- A delete task now reaches every kind of map item, as in 5.5 (found
  porting `CotDeleteImporter` once, N2). A force delete naming a contact
  now removes it, and a plain one makes the contact stale; before,
  contacts ignored delete tasks. A plain delete task no longer makes a
  Spot Map point stale: 5.5's refresher skips a marker it doesn't time
  out, as it already skipped an archived one here.
- A chat message, receipt or group that can't be saved now says so in
  the chat window with 5.5's own words ("Chat issue - data not saved.
  Clear your chat if this continues after a restart under Chat
  Preferences."), as 5.5's `addChat` and `addGroup` do (item d). Before,
  a received one vanished without a trace, a message being sent wasn't
  sent at all (only a log line said so), and a new group failed
  silently. Now a message is sent even when it can't be kept, as 5.5's
  `persistMessage` sends it. The store errors
  are logged with 5.5's log text too, including `removeGroup`'s own.
- Quitting while a server's TLS handshake is still in flight no longer
  crashes the app (#270). commo's `ContactManager` never unregistered
  from the streaming layer, which could tell it a stream was up after it
  was freed; commo patch 0010 unregisters it (dev/g3/NOTES.md, trap 23).

### Security

- The bundle no longer carries the build Mac's folders. Ten of its
  libraries contained `/Users/` paths: GDAL, PROJ, glib, libintl and
  libxml2 compiled in default folders under the build machine's
  `dev/deps/dist`, and the engine, commo, GDAL's Java bindings, libtiff and
  the app binary carried source and object paths in `__FILE__` strings and
  debug symbols. The defaults were unused — the app points GDAL and PROJ at
  the bundle's own data — but they named the build user, and on a Mac where
  one of those folders existed a library could read files from outside the
  bundle. GDAL, glib, libintl and libxml2 now default to
  `/var/empty/mactak-<library>`, as OpenSSL's already did: root's, empty and
  read-only on every Mac, so nothing is found there. PROJ compiles no data
  folder in, every build maps its build folder away with
  `-ffile-prefix-map`, staged libraries and the app binary are stripped, and
  two guards fail the builds if a dist library or bundle file names the
  build folder or home folder. No file in `MacTAK.app` contains `/Users/`
  now; the app is 306 MB (310 MB before) (#408; `dev/g1/NOTES.md` §G1.49).

- curl, static in commo, moves from 8.23.0 to 8.24.0, Homebrew's
  current release (`dev/g1/fetch-curl.sh`; `dev/g1/NOTES.md` §G1.38).
  Of the 19 CVEs it fixes, none reaches macTAK's curl: it is built on
  OpenSSL without HTTP/2, HTTP/3 or SSH, and commo sets no redirects,
  cookies, proxies, pinning, OCSP stapling, early data or OpenSSL
  providers. The tarball's checksum matches Homebrew's formula and its
  signature is Daniel Stenberg's.

- `Brewfile.lock.json` follows Homebrew to protobuf 37.0 (commo's) and
  gdal 3.13.4 (the network tests' control `ogrinfo` only), which failed
  CI's lock freshness check and commo's pin check; commo rebuilt and its
  suites pass on 37.0 (`dev/g1/NOTES.md` §G1.38).

- A CoT event's detail is kept at most 256 elements deep (#364).
  Writing an event back out, comparing two and freeing one each
  recurse once per level, so a received event nested a few thousand
  levels deep (a few tens of KB, which a server stream or an imported
  package can carry) crashed the app; ATAK 5.5 fails on it too.
  Elements deeper than that are dropped with their subtree and
  logged; the rest of the event is kept. No TAK client nests anywhere
  near that deep. `CotModelTests` covers it.
- A mission package can no longer write a shapefile outside its own
  directory (#363). The shapefile handler joined the package's zipEntry
  and each part's name parameter to the unzip directory unchecked, so a
  name like `../../x.dbf` wrote anywhere the user can write; 5.5 does
  the same. A shapefile or part whose path leaves the package's
  directory is now refused and logged, and the rest of the package
  imports. `MissionPackageTests` covers both.
- The magnetic model's coefficient readers refuse a malformed file
  (#352). The NOAA library vendored from the engine wrote past its arrays
  on an out-of-range degree or order, copied a long model name over the
  pointers after it, and looped forever on a file without its end line.
  Only the bundled `wmm_cof` is read, so nothing reached this; the change
  is `dev/g3/wmm-patches/parser-bounds.patch`, `make test-rab-golden`
  checks the vendored files are the engine's with it applied, and
  `MagneticModelFileTests` covers each case.
- GitHub Actions must be pinned to a full commit SHA. The repo's Actions
  settings now require it, and fork PRs from every outside contributor
  wait for approval before their workflows run (2026-12-09).
  `dev/check-pinned-actions.sh` (`make lint`, CI's lint job on every PR)
  names each `uses:` under `.github/` that points at a tag or branch;
  local actions and Docker images pinned by digest pass.
- Remote import checks HTTPS certificates (G4.1d). ATAK 5.5 accepts any
  certificate for KML Link and HTTP URL downloads, then sends the saved
  password; macTAK refuses a certificate the Mac doesn't trust, or, for a
  connected TAK server, one that doesn't chain to its truststore (owner's
  decision, 2026-11-30).
- The app allows plain `http://` to any host, as ATAK 5.5 does, for KML
  Link and HTTP URL (`NSAllowsArbitraryLoads`). HTTPS certificates are
  still checked.
- GML opens again (#168), with ATAK 5.5's formats: the bundled GDAL builds
  and allows the GML driver, and the engine opens GML with schema
  downloads, xlink resolution and `.gfs` writing turned off. FlatGeobuf,
  which 5.5 doesn't import, is no longer built or allowed (#156).
  `make test-gdal-network` checks that a hostile GML, plain and zipped,
  opens without a network request.
- ADR 0001, macTAK's crypto floor (`docs/adr/0001-crypto-floor.md`, #314):
  the owner's decision of 2026-12-03 to raise the floor above 5.5's commo
  defaults while staying interoperable with ATAK 5.5 and current TAK
  servers ("accept old, send new"). Tier A covers a TLS 1.2 minimum;
  forward-secret AEAD-only TLS 1.2 suites with a per-server legacy TLS
  compatibility switch; pinned TLS 1.3 groups with X25519MLKEM768 first;
  PKCS#12 written with AES-256, PBKDF2 and SHA-256 while legacy files are
  still read; and prompt OpenSSL security releases. It lands in #315–#318,
  checked by #319. The mesh keeps 5.5's format, and post-quantum signatures
  wait for TAK Server and ATAK. `GLOSSARY.md` starts with the ADR's terms.
  No code yet.
- Crypto floor a (ADR 0001, #315; G1.34): one TLS floor for every TLS
  context commo makes (streaming, QUIC, the HTTPS proxy, and curl's
  mission-package, file and enrollment requests), in
  `patches/commo/0011-crypto-floor-tls.patch`. It sets an explicit TLS 1.2
  minimum and pins the TLS 1.3 groups: the hybrid post-quantum
  X25519MLKEM768 and X25519 as key shares, then P-256, P-384,
  SecP384r1MLKEM1024 and FFDHE. ATAK 5.5 and Java TAK Servers, which have
  no ML-KEM, keep negotiating X25519. `make test-tls-floor` (CI's CoT
  round-trip job) refuses a TLS 1.1-only server and reaches a TLS 1.3
  server offering any single group; its SecP384r1MLKEM1024 leg failed
  before the patch. Traps in `dev/g1/NOTES.md` §G1.34.
- Crypto floor b1 (ADR 0001, part of #316; G1.35): commo's TLS 1.2 suites
  are forward-secret AEAD only (ECDHE with AES-GCM or ChaCha20-Poly1305,
  DHE-RSA with AES-GCM) on every TLS context, in
  `patches/commo/0012-crypto-floor-suites-legacy-tls.patch`. This replaces
  5.5's OpenSSL `DEFAULT` on the streaming connection and enrollment, and
  its `DEFAULT:!ECDH` on mission-package transfers. A server that only
  offers static RSA or CBC suites is refused, and commo's log names its
  legacy TLS compatibility switch. That switch is a new overload of
  commo's `addStreamingInterface` and `enrollmentInit` (C++ and Java)
  ending in `legacyTls`; the old signatures are kept, so code built
  against 5.5's header still links. It brings back 5.5's lists for that
  server's TLS 1.2 connections and transfers only, and commo logs each
  connection that uses it. TLS 1.3 is unchanged either way. `atak-headless
  --legacy-tls` sets it. `make test-tls-floor` gains eight legs and `make
  test-commo-https` three. The static RSA and CBC-SHA1 servers they refuse
  connected before the patch. The app's setting comes in b2.
- Crypto floor b2 (ADR 0001, closes #316; G1.36): each TLS server in the
  app has a **Legacy TLS compatibility** setting. It is shown on the
  server's row in the servers pane and set from its context menu or when
  adding the server. It reaches the server's streaming connection, its
  enrollment and device profile, and remote import's HTTPS from it. A
  server saved before this change loads with the setting on, so nothing
  already set up stops connecting (owner, 2026-12-05). New servers,
  including those from data packages and quick connect, start with it
  off. The shim's own HTTPS GET (the device profile, remote import) now
  takes the floor too: TLS 1.2 minimum, the pinned groups and the AEAD-only
  suites. Before this it set no TLS options. The GET logs each request
  made with the setting on. `patches/commo/0013-crypto-floor-public-tlsfloor-header.patch`
  moves the floor's strings into a public `tlsfloor.h`, and the shim
  compiles against commo's patched headers, which `build-commo.sh` now
  stages in `native-dist/include/commo`. `LegacyTlsTests` (`make
  test-app`) cover all four paths, and each test failed before its change.
- Crypto floor d (ADR 0001, closes #318; G1.37): the pinned OpenSSL,
  3.5.10, is the newest 3.5.x and fixes every 3.5-line issue in the
  10 November, 17 November, 24 November and 1 December advisories; the
  1 December batch's Moderate issues (ECH, the ASN.1 re-encode) are
  OpenSSL 4.x's and don't reach 3.5. None of the thirteen fixes touches
  code macTAK runs, so the pin stays. CONTRIBUTING's "Moving a Homebrew
  pin" gains the **security fast path**: a security release of OpenSSL,
  curl or ngtcp2 moves its pin in its own PR as soon as the suites pass.
  curl and ngtcp2, pinned by `VERSION` and `SHA256` in
  `dev/g1/fetch-curl.sh` and `fetch-ngtcp2.sh`, had no trigger when
  Homebrew moved: `brew-pins.py --formula` now compares a pin with
  Homebrew's formula (version, URL and checksum), and both scripts run it
  before they start, so a Homebrew release of either fails the comms
  build until the pin moves, as `openssl@3`'s already did. A stale
  `VERSION` built silently before.
- The supply-chain workflow's OSV scan runs the released osv-scanner
  action, v2.7.1. Its pin said `# v2.7.0` but named a later commit on
  the action's `main` branch, never released (found by a GitHub Actions
  audit, 2026-12-09). The audit's other checks were clean: no
  `pull_request_target` or comment triggers, every workflow reads the
  token only, and every other action is pinned to its tag's commit.
- `.c-review-results/`, the output of the c-review C/C++ security audit
  (issues #351, #352), is ignored by git.
- The GLES shim checks every Buffer argument as Android does (#351):
  `IllegalArgumentException` ("remaining() < needed") when a Buffer has
  less room from its position than the call reads or writes, so GL can
  no longer read or write past it. Image sizes follow the pixel store
  rules; index sizes follow the index type. A call whose argument throws
  no longer reaches GL. Also fixed: the String forms of
  `glGetActiveAttrib`/`glGetActiveUniform` check their `size`/`type`
  arrays (a null one crashed the JVM), `glGetUniform*v` make room for the
  uniform's whole value, `CharBuffer`/`DoubleBuffer` backing arrays are
  read with their own JNI type, and `glGetTransformFeedbackVarying`'s
  byte overload throws `UnsupportedOperationException`. Gate:
  `render/test/gles-shim.sh`, 20 new checks (dev/g2/NOTES.md, "The GLES
  shim checks Buffer arguments").

## [0.4.0] - 2026-11-26 — G3: the core client, and G2's gate closed

G3 is closed: two copies of the app enroll with OpenTAKServer into the
login Keychain, connect over TLS and see each other's contact, point on
screen and chats (`make g3-exit`, watched by the owner). G2's gate
closed on 2026-11-19 without a release of its own, so this release
carries it too. In it:

- G2's closure on the on-screen gate (trap 77), with ANGLE built from
  source.
- G3.4–G3.11: SA and contacts, GeoChat, coordinates and addresses,
  markers with 2525 symbols, range and bearing, points, routes, and the
  Overlay Manager, each held to ATAK 5.5's behaviour.
- G3.2e, Quick Connect.
- The G3 exit run, with OpenTAKServer in VMPal's container engine.

### Added

- The G3 exit run, `make g3-exit` (`dev/g3/NOTES.md` §The G3 exit):
  - OpenTAKServer 1.8.3 for the run, as a compose project in VMPal's
    container engine with pinned images, its exit users, and a
    preflight that enrolls and connects (`make g3-exit-servers`,
    `dev/g3/exit/servers.sh`).
  - The app's test-only `--exit-script FILE`. A copy turns its mesh
    off, enrolls, connects, waits for the other copy, drops and sends a
    Spot Map point, chats to All Chat Rooms and one-to-one, and reports
    what arrived. `ExitRunTests` run two instances against the fake
    servers in CI.
  - The run itself (`dev/g3/test/exit-run.sh`): two copies from a clean
    start, their reports checked, the other's dot found in each window
    capture, and the Keychain items the run made removed.

- G3.11b, the Overlay Manager in the sidebar, which completes G3.11, the
  Overlay Manager (`dev/g3/NOTES.md` §G3.11b):
  - The sidebar's Overlays section shows G3.11a's tree with search, the
    two sorts, Show All, Self-Authored and Multi-Select Delete (5.5's
    "Are you sure?"). It replaces the Range & Bearing section, now
    Shapes › Range & Bearing.
  - Each row has 5.5's three-state eye, its icon in the item's colour,
    and a count or the item's position with range, bearing and altitude
    from you. A click goes to the item as 5.5's `scaleToFit` and focus
    do and selects it; a route's click opens its actions; a right-click
    gives the item's radial actions.
  - Hidden items leave the map, and a route hides its points. Visibility
    is kept across launches as 5.5's StateSaver and importers keep it.
    A CI render step checks a hidden item's pixels go and come back.

- G3.11a, the Overlay Manager as a model (`dev/g3/NOTES.md` §G3.11a):
  5.5's `overlays_hier.xml` overlays and rules, with Range & Bearing and
  Routes, over the contacts, CoT markers, R&B lines and routes; counts,
  empty lists hidden, search, the alphabetical and distance sorts, and
  the Show All and Self-Authored filters, held to 5.5's rules in tests.

- G3.10c, making and editing routes, which completes G3.10, routes
  (`dev/g3/NOTES.md` §G3.10c):
  - The Route button draws a new route: a click adds a control point
    (the first a checkpoint), ⌥-click a checkpoint, a click on a marker
    a checkpoint at its point. Done names the ends as 5.5 does; Undo
    takes back a change, a drag at a time.
  - While a route is edited its points drag, and right-click menus make
    a checkpoint a control point and back, delete a point, or insert one
    into the line.
  - An inspector shows 5.5's route details: name, method, direction,
    type, order, colour, line style, weight, the checkpoints with each
    leg's distance and climb, the totals, remarks, Send… and Delete….

- G3.10b, routes on the map (`dev/g3/NOTES.md` §G3.10b): one line per
  route in its colour, weight and 5.5's basic line style (solid, dashed,
  dotted, outlined), its waypoints in 5.5's waypoint icon in the route's
  colour with their names, control points hidden. A CI render step
  checks their pixels.

- G3.10a, routes as ATAK 5.5's CoT (`dev/g3/NOTES.md` §G3.10a): `b-m-r`
  routes written field by field as `Route.toCot` writes them and read as
  `RouteImporter` reads them, named as 5.5 names them, kept across
  launches and removed by a force delete. The kernel's golden test holds
  the CoT, and a CI leg sends a route between two clients.

- G3.9's gate audit (`dev/g3/NOTES.md` §G3.9's gate audit): where a
  click is (`MapLocator`) is now one type with its own tests; the
  restore count is right; NOTES says what the point golden's kernel leg
  does and doesn't check.

- G3.9d, points as ATAK 5.5's CoT, which completes G3.9, points
  (`dev/g3/NOTES.md` §G3.9d):
  - A dropped point is sent as 5.5 sends it, field by field: where its
    altitude came from, who placed it, its remarks and its address.
  - Look Up in a point's inspector finds its address with the chosen
    geocoder.
  - Others' points update as 5.5's `MarkerImporter` updates them: what an
    update leaves out is kept.
  - The kernel's golden test holds the point's CoT, and a CI leg sends a
    point between two clients.

- G3.9c, editing points (`dev/g3/NOTES.md` §G3.9c): a right-click menu on
  a CoT marker stands in for 5.5's radial (Details, Send…, Range &
  Bearing from Here, Move, Delete…), and a click opens an inspector
  beside the map to change its name, affiliation, colour and remarks. A
  point drags to move. Edits are kept across launches.

- G3.9b, the Point Dropper (`dev/g3/NOTES.md` §G3.9b): drop 2525C's four
  affiliations and Spot Map's eleven colours with a click, named as 5.5's
  `genCallsign` and `getCount` name them.

- G3.9a, map items kept across launches (`dev/g3/NOTES.md` §G3.9a): as
  5.5's StateSaver, archived items are kept as CoT in SQLite and taken
  back at launch: R&B lines, dropped points, and received markers that
  came with `<archive/>`.

- G3.8d, sharing range and bearing lines, which completes G3.8, range
  and bearing (`dev/g3/NOTES.md` §G3.8d):
  Send… sends a line as ATAK 5.5's `u-rb-a` CoT to chosen contacts or
  everyone, and lines others send are drawn in their colour, tied to the
  markers they name when this Mac has them, as 5.5 imports them. A force
  delete removes a line.

- G3.8c, the range and bearing tool (`dev/g3/NOTES.md` §G3.8c): the R&B
  Line button measures from one click to another, a marker or a place,
  and leaves a red line with 5.5's label that follows the markers it
  joins. The sidebar lists the lines and deletes them.

- G3.8b, lines on the map and clicks (`dev/g3/NOTES.md` §G3.8b): the
  map draws lines with an arrow head and a label, and a click can be
  turned into a place on the ground or the marker under it. The range
  and bearing tool builds on these.

- G3.8a, range and bearing's numbers (`dev/g3/NOTES.md` §G3.8a):
  - Range, bearing, slant range and grid convergence, computed as the
    engine does.
  - Magnetic north from 5.5's own World Magnetic Model (WMMHR-2025).
  - Bearings and ranges written as 5.5 writes them, held to the
    kernel's answers by a golden test (`make test-rab-golden`).
  - Settings › Units has a Range & Bearing section with 5.5's
    preferences.
  - A contact's details show range and bearing from you.

- G3.6c, ADDR (`dev/g3/NOTES.md` §G3.6c): addresses as ATAK 5.5 has
  them.
  - My Details can place you at an address you type, and looks up the
    address of where you are placed.
  - Lookups go to Apple Maps, or to a Nominatim server imported from an
    ATAK geocoder file (Settings › Address Lookup).
  - Units offers ADDR, shown as DD as in 5.5.
  - Addresses received on contacts and markers (`<__address>`) are
    kept, and a contact's shows in its details.

- G3.2e, Quick Connect (`dev/g3/NOTES.md` §G3.2e): ATAK's TAK Server
  Quick Connect, from the Servers menu. It takes an address, a username
  and a password, and enrolls for a client certificate trusting the
  system's public CAs, with the server's name checked. The CA the server
  sends becomes its truststore. A server with Enroll with Preconfigured
  Trust turned off, a new toggle in Add Server, enrolls the same way.

- G3.4a, the CoT model (`dev/g3/NOTES.md` §G3.4a):
  - `MacTAKCot`, a pure-Swift port of the kernel's CoT event, point and
    detail classes, and of ATAK 5.5's self-SA (`SelfEvent`, with 5.5's
    extended roles and `precisionlocation`). It replaces G3.1's
    `Presence`.
  - A golden test with the kernel as the oracle: the Swift port (`make
    test-app`) and takkernel's own `CotEvent` (`make test-cot-golden`,
    CI's `jvm-tests` job) are held to the same expected events in
    `dev/g3/test/cot-golden`.
- G3.4b, SA pacing and the self details (`dev/g3/NOTES.md` §G3.4b):
  - The self-SA goes out at ATAK 5.5's pace (`ReportingRate`, Dynamic by
    default), reliable to servers and unreliable to the mesh.
  - A change of callsign, team, role or remarks goes out at once.
  - The self details persist under ATAK's preference keys, with 5.5's
    custom roles.
  - The position comes from CoreLocation, from a placed position, or
    both.
  - The battery is reported.

- G3.4c, contacts and My Details, which completes G3.4, SA
  (`dev/g3/NOTES.md` §G3.4c):
  - The sidebar lists every TAK user heard on a server or the mesh, with
    team, role, position and how it was heard. Stale contacts are greyed
    and removed on ATAK's timing.
  - A My Details sheet sets the callsign, team, role and custom role,
    unit type, remarks, location source and a placed position, and the
    reporting rate.

- G3.5a, the GeoChat events (`dev/g3/NOTES.md` §G3.5a): messages for
  All Chat Rooms, one-to-one, team, role and user-made rooms, and
  delivered and read receipts, built and read as ATAK 5.5 does. Eleven
  ATAK-shaped chat fixtures join the golden test, and the kernel
  round-trips them too.
- G3.5b, GeoChat's rooms, receipts and history (`dev/g3/NOTES.md`
  §G3.5b):
  - Rooms come from the contacts: All Chat Rooms, team and role rooms,
    user-made groups, and one-to-one. Only your own team's and role's
    rooms take messages.
  - One-to-one messages get delivered and read receipts, as in ATAK 5.5.
  - History and user groups persist in SQLite, one file per settings
    suite.
- G3.5c, the Chat window, which completes G3.5, GeoChat
  (`dev/g3/NOTES.md` §G3.5c): a Messages-style
  window with every GeoChat room, unread counts in the sidebar, receipts
  on your own one-to-one messages, and a New Group sheet.
- G3.6a, coordinates (`dev/g3/NOTES.md` §G3.6a):
  - MGRS, UTM, DD, DM and DMS, written and read as ATAK 5.5 writes and
    reads them, and altitude in MSL or HAE, in feet or metres.
  - MSL uses the engine's own EGM96 geoid grid, committed as
    `app/Resources/egm96-15.grid`.
  - A golden test with 5.5's own formatter and the engine's geoid code
    as the oracles (`make test-coord-golden`, CI's `jvm-tests` job),
    and the Swift port held to the same files (`make test-app`).
- G3.6b, coordinates in the app, which completes G3.6, coordinates
  (`dev/g3/NOTES.md` §G3.6b):
  - A Units pane in Settings (⌘,): the coordinate format, the altitude
    reference and units, speed units, and what a click on the self
    readout does. The choices are saved under ATAK's own preference keys.
  - Contacts and My Details show positions and altitudes as set. My
    Details takes a typed position in any of the five formats, read
    exactly as ATAK 5.5 reads it.
  - A self readout in the map's lower right, laid out as ATAK's. A click
    pans the map to you, or changes the format.
- G3.7a, MIL-STD-2525 symbols (`dev/g3/NOTES.md` §G3.7a):
  - missioncommand's public 2525 renderers ship in the app's JVM:
    2525C, which ATAK 5.5's markers use, and 2525D/E. They are
    Apache-2.0, at takkernel's own pinned versions.
  - A CoT type maps to its 2525C code as ATAK 5.5 maps it, falling back
    to a parent type that draws.
  - A golden test holds the mapping and every symbol to the kernel's
    own, pixel for pixel (`make test-symbol-golden`, CI's `jvm-tests`
    job).
  - Spike #171 found that takkernel's desktop 2525 code builds from
    public sources once android-port stops shadowing the renderer
    (G1.15 corrected).
- G3.7b, markers on the map (`dev/g3/NOTES.md` §G3.7b):
  - The map draws every contact and the self position as markers, as
    ATAK 5.5 draws them:
    - Team members get their role icon in their team colour. Others get
      their 2525 symbol, or else 5.5's unknown-type icon.
    - Stale contacts turn grey.
    - The self marker is 5.5's blue arrow, turned by your course.
  - A CI render gate checks that each marker's pixel is its colour,
    where it should be.
- G3.7c, CoT markers on the map, which completes G3.7, markers with
  2525 symbols (`dev/g3/NOTES.md` §G3.7c):
  - Markers other TAK users drop or send (CoT atoms that aren't contacts)
    now draw on the map with 5.5's icon for them:
    - a 2525C symbol, or 5.5's own icon for types its filter table
      lists
    - the "damaged" icon when not ready
    - a tint from the marker's colour
    - Spot Map dots
    - 5.5's unknown-type icon when nothing else fits
  - They go grey when stale and are removed 5 minutes later. A delete
    from the sender greys or removes them.

- ANGLE built from source at a pinned commit (#139): `make
  angle-from-source` (`dev/g2/build-angle.sh`) builds `chromium/8078`
  (Chrome 156, Extended Stable), Metal only, for macOS 27, with symbols,
  and applies macTAK's patches in `dev/g2/angle-patches/`. Electron 44+
  no longer ships the standalone pair, so Electron 43 is the last bundle.
- `dev/g2/smoke/metal-baseline.sh`, a bare `CAMetalLayer` window that
  counts on-screen misses, to tell the display's own from ours (trap #77).

### Changed

- `ServerConnections` tidied before routes (G3 clean-code audit,
  finding e):
  - Sharing and archiving an R&B line build its event in one place.
  - Sending a point or a line goes through one helper, which logs a
    send commo refuses instead of dropping the error silently.
  - When the archived map items are written (the coalesced sync, and
    suspending it at stop) moved into its own type, `MapItemSync`.
  - `MapItemArchiveTests` now also checks that clearing the map at stop
    is never written to the store. No test caught that before.

  Behaviour is unchanged.
- The comms tests share one bounded wait, `waitFor`, and one
  resend-until-it-arrives, `resend`, in
  `app/Tests/MacTAKCommsTests/Support/Waiting.swift`. Before, seven
  test files each had their own copy, and routes' comms leg would have
  added another (G3 clean-code audit, finding h).
- G3 is closed (2026-11-26) on its exit run. Two copies of the app
  enroll with OpenTAKServer into the login Keychain, connect over TLS
  with the mesh off, and see each other's contact, point on screen and
  chats, with both receipts. The owner watched it pass. FreeTAKServer
  was dropped from the exit: it has no certificate enrollment
  (`dev/g3/NOTES.md` §The G3 exit).
- G2 is closed (2026-11-19). The exit run's gate now counts on-screen
  misses, two shown frames more than 1.5 refreshes apart, from each
  drawable's `presentedTime` through an ANGLE patch. It used to count
  the render thread's present-to-present gaps, and trap #77's Metal
  System Trace showed such a gap (25.8 ms) still shown on time. On the
  new gate the exit run passes 21 of 21. It needs the source-built ANGLE
  (`dev/g2/NOTES.md` §The 60 fps gate, trap #77).
- The device uid is now `MACTAK-<hardware UUID>`, kept outside the
  settings (G3.4b). Each install's uid changes once, from G3.2d's random
  one.
- The roadmap drops G6 rung 8, a native engine with no JVM (added
  2026-11-12). The JVM stays in the shipped app; hot Java renderers can
  still move to C++ where measurements point to them.

### Fixed

- Two copies of the app importing the same server CA at once no longer
  fail with "already exists": `IdentityStore.importTruststore` updates
  the stored truststore in place instead of deleting and re-adding it.

- Sending CoT to chosen contacts (a chat message, a shared line or
  point) no longer leaks their uids if commo throws partway: the commo shim's `mactak_commo_send` now owns
  them with `std::unique_ptr` (G3 clean-code audit, finding a).
- In a point's inspector, a Look Up still running when you switch points
  no longer leaves the new point's button on "Looking Up…" or shows the
  old lookup's failure under it (G3.9's gate audit).
- The map no longer fails to start (exit 3) when its window is wider
  or taller than 2048 points on a Retina display: EGL started on a
  pbuffer the window's size, and ANGLE caps pbuffers at 4096 pixels
  (#213).

## [0.3.3] - 2026-11-17 — G3: commo from Swift, servers and identity, mesh networking + the license audit and bundled natives

G2's gate stays open on trap 77 (#125), and G3 isn't complete either, so
this is a patch release, not 0.4.0. In it:

- G3.1–G3.3: the app talks to TAK servers over TCP, TLS and QUIC with
  Keychain certificates and enrollment, and to peers on the local network
  with no server.
- The full license audit.
- The bundle carrying its own natives.
- Wave 7's hardening.

### Added

- The full license audit (docs/license-audit.md, findings F1–F8):
  `licenses/inventory.csv` records every third-party component the app
  bundle carries — the 22 runtime Homebrew formulas, macTAK's own
  GDAL/PROJ/SpatiaLite builds, commo's statically linked curl/ngtcp2/
  libmicrohttpd, ANGLE from Electron, and all 50 engine jars — each with
  SPDX terms, origin and license text under `licenses/texts/`.
  `dev/deps/stage-licenses.py` (called from `app/bundle.sh`) ships the
  notices, every text and a GPL-3.0 §6 source offer into
  `Contents/Resources/licenses/` and regenerates the committed
  `THIRD-PARTY-NOTICES.md`; `dev/deps/check-licenses.py` gates the set in
  `supply-chain.yml` (repo-declared dependencies vs the inventory) and
  inside every app build against the actual bundle contents. Notable
  corrections and open items: mdbtools and librttopo are GPL-2.0-or-later
  (not LGPL) and ride under GPL-3.0 via their or-later clause; the
  org.json jar carries the JSON License, which is not GPL-compatible —
  documented as F2 with a remediation path.

- G3.3b, the Mesh section, which completes G3.3, mesh networking
  (`dev/g3/NOTES.md` §G3.3b): the app joins
  the local network's TAK mesh by default, as ATAK does. The sidebar's
  Mesh section switches it on or off, shows each network interface and
  direct messages' port with their status, and edits the ports, groups
  and TTL. `MeshNetwork` follows interfaces as they come and go
  (`InterfaceWatcher`, on SystemConfiguration). The app asks for Local
  Network access, and `--settings-suite NAME` runs a second copy as a
  second client.

- G3.3a, the mesh transport (`dev/g3/NOTES.md` §G3.3a): with no
  server, `CommoClient.startMesh` puts a client on the local network as
  ATAK 5.5 does, with SA on multicast 239.2.3.1:6969, chat on
  224.10.10.1:17012 and direct TCP on port 4242, on each interface it is
  given. `CCommoShim` opens commo's inbound, broadcast and TCP interfaces
  by interface name, and reports each one's status by id. Two clients on
  one Mac see each other over `lo0` with no server (`MeshTests`, in
  `make test-app`).

- G3.2d, the servers pane, which completes G3.2, servers and identity
  (`dev/g3/NOTES.md` §G3.2d). The app's sidebar lists its TAK servers
  with their status: add one, import an ATAK data package, enroll for a
  certificate, switch each on or off. `ServerConnections` runs one commo
  client for them all and keeps the list; certificates stay in the login
  keychain. The bundle carries OpenSSL's legacy provider, which PKCS#12
  files from TAK servers and the Keychain need, and `make test-app-bundle`
  checks that commo loads it from the bundle.

- G3.2c, certificate enrollment and the device profile
  (`dev/g3/NOTES.md` §G3.2c). A client enrolls for its certificate by
  username and password through commo, as ATAK 5.5 does, keeps it in the
  Keychain, and fetches its device profile through the curl and OpenSSL 3
  commo carries (`mactak_commo_https_get`), never Apple's TLS. Two
  enrolled clients see each other over mutual TLS against a fake
  enrollment server (`dev/g3/test/fake-enroll-server.py`, `make test-app`).

- G3.2b, identities in the Keychain and data-package import
  (`dev/g3/NOTES.md` §G3.2b). `DataPackage` reads an ATAK data
  package's server connections and certificates the way ATAK 5.5 does
  (`cot_streams`' `connectString`, `caLocation`, `certificateLocation`
  and passwords), through a hardened zip reader of its own.
  `IdentityStore` keeps client identities in a file-based keychain and
  hands commo in-memory PKCS#12 exports of them; `ServerConfig` is what
  the app keeps per server. Two clients that each imported a data package
  see each other over mutual TLS with identities from the keychain
  (`make test-app`).

- G3.2a, commo in every build, with TLS and QUIC (`dev/g3/NOTES.md`
  §G3.2a). The Swift package always links commo; CI's shell job builds it
  against the comms job's commo. `CommoClient` connects over QUIC as well
  as TCP and TLS, with the client identity and CA as in-memory
  `TLSCredentials`. `make test-app` runs the two-client round trip over
  mutual TLS (`fake-cot-server.py --client-ca`) and QUIC
  (`fake-quic-server.py` now relays between clients), and checks that a
  client whose certificate comes from another CA is refused.

- G3.1, commo from Swift (`dev/g3/NOTES.md`): the `CommoClient` actor
  connects to TAK servers over TCP or TLS, beacons self-SA, broadcasts
  and sends CoT, and reports CoT, contacts, interface changes and commo's
  log as one `AsyncStream`. It reaches commo's C++ API through
  `CCommoShim`, which forwards commo's listener classes to C callbacks
  behind a plain C API. `make test-app-comms` runs two clients through
  `fake-cot-server.py` (A sees B as a contact and gets B's marker, B gets
  A's presence), in CI's comms job. The package builds without commo
  unless `MACTAK_COMMO_LIB` names `app/stage-commo.sh`'s copy.

### Changed

- The exit gate judges dropped frames by each run's own cadence
  (issue #125; G2 trap #77; `dev/g2/NOTES.md` §The 60 fps gate). A
  dropped frame was a present interval past a fixed 25 ms — 1.5 × the
  60 Hz refresh the gate always meant — so a run whose display paced
  120 fps was judged at half the intent: the issue's second reproducer
  (a panel reporting 60.00 Hz while pacing 120.0–120.1 fps, mean
  interval 8.330 ms) held 4 intervals past the scale-equivalent 12.5 ms
  in 20 runs, worst 17.97 ms, and read as zero. `WindowApp` derives the
  threshold from the run's median present interval (25.0 ms at 60 Hz,
  12.5 at 120), and the frame log's `present_wall_ms` is now documented
  as the `eglSwapBuffers` enqueue alone: the wait for the next drawable,
  taken lazily at the first draw, lands in `render_wall_ms`, where those
  hitches sit (his log: 17.962 of 17.974 ms). The G2 smoke's fatal
  message no longer says `git submodule update --init src/khronos`: the
  repo has no submodules; `src/` is the sparse upstream clone of
  CONTRIBUTING's Setup.

- The Homebrew versions are pinned and checked (issue #151; G1.14 finding
  11; `dev/g1/NOTES.md` §G1.33; bundling plan PR D).
  `dev/deps/brew-pins.py` compares each formula's opt link with
  `Brewfile.lock.json`, and `build-deps.sh`, `build-native.sh`,
  `build-commo.sh` and `app/bundle.sh` stop on a mismatch before they
  start; `make check-deps` checks every Homebrew package the engine loads,
  and fails on one missing from the Brewfile. The Brewfile adds the seven
  packages the engine loaded unpinned (abseil, gettext, jpeg-turbo, pcre2,
  webp, xz, zstd) and drops four it no longer uses (rsync, laszip, and
  Homebrew's proj and libspatialite). CONTRIBUTING describes moving a pin.

- The app bundle carries its own natives (issue #152; `dev/g1/NOTES.md`
  §G1.32; bundling plan PR C). `app/bundle.sh` stages the engine, ANGLE,
  commo, GDAL's Java bindings and the 134 libraries they load into
  `Contents/Frameworks` with `@rpath` install names
  (`dev/deps/stage-runtime.py`), and GDAL's and PROJ's data into the
  bundle, which the app points `GDAL_DATA` and `PROJ_DATA` at through
  `launch.json`'s new `environment`. `dev/deps/check-bundle.py` fails the
  build when any Mach-O file in the bundle would load something from
  outside it; `make check-runtime` runs the same check in CI, and
  `make test-app-bundle` renders from the bundle alone with dyld watching.
  commo now has `@rpath` install names, which retires `app/stage-commo.sh`.

- The process now has one TLS stack, OpenSSL 3 (`dev/g1/NOTES.md` §G1.31;
  bundling plan PR B). commo's libmicrohttpd is built without HTTPS
  (`dev/g1/fetch-microhttpd.sh`), which drops GnuTLS and six packages it
  pulled in; commo's HTTPS port was always its own OpenSSL proxy. The
  engine's curl users link `fetch-curl.sh`'s static curl on OpenSSL 3
  instead of Apple's libcurl (LibreSSL), which also removes a latent #157:
  `HttpProtocolHandler` edits curl's `SSL_CTX` with OpenSSL calls. The
  closure guard rejects GnuTLS and Apple's libcurl, and a new test,
  `make test-mp-server`, checks that commo's mission-package web server
  answers on its plain and HTTPS ports. Homebrew packages loaded at
  runtime: 22.

- GDAL, PROJ and libspatialite are now macTAK's own builds, not Homebrew's
  (`dev/deps`, `dev/g1/NOTES.md` §G1.30; bundling plan PR A, toward #151
  and #152). Homebrew's GDAL links OpenSSL 4 and pulls in 86 packages
  (196 MB); `dev/deps/build-deps.sh` builds the same versions from the pins
  in `dev/deps/deps.lock` with no curl or TLS and only the 25 GDAL drivers
  macTAK allows (35 MB). The engine process now loads no OpenSSL 4, and 30
  Homebrew packages instead of 86. A GDAL bump is one line in `deps.lock`.
  New guards, `make check-deps`, run in CI: the GDAL's driver list, and the
  process closure (no OpenSSL 4, Homebrew curl or libpq, one GDAL and one
  PROJ). The Brewfile adds the libraries the build links: sqlite, libtiff,
  openjpeg, libkml, uriparser, freexl, librttopo and pkgconf.

- G3's plan is revised after a check against ATAK 5.5 (`dev/g3/NOTES.md`
  §Plan revision). Eight gaps are adopted: certificate enrollment, QUIC,
  mesh networking, ATAK's SA reporting rates, the self details, GeoChat's
  team, role and group rooms with receipts, the full set of coordinate
  formats with MSL altitude, and 2525 marker symbols from the kernel. The
  milestones are re-sequenced as G3.2–G3.8. G4's import list now covers
  ATAK 5.5's formats.
- The app-level code ATAK 5.5 moved into takkernel's `shared` module is
  ported to Swift, not called on the JVM (`dev/g3/NOTES.md` §Decided);
  the kernel's CoT serializer is the oracle for golden tests. The 2525
  symbol renderer for G3.7 waits on a spike (#171), because the
  kernel's desktop 2525 code doesn't build from public sources.
- Layer import formats are decided: ATAK 5.5's set only
  (`dev/g1/NOTES.md` §G1.19, issue #156). FlatGeobuf is to be dropped,
  GML brought back safely (#168), and nothing outside ATAK's set added.
  The probe behind the decision found that GeoJSON, which the allowlist
  admits, fetches the URL in a legacy `crs` link (#167, since fixed;
  see Security).
- G2's notes and `BasemapLayers` no longer say `DatasetRasterLayer2` is
  deprecated for removal at 5.5. It isn't. What 5.5 deprecates is its old
  GL renderer, `GLDatasetRasterLayer2`, which the engine creates itself.
  So the non-deprecated `NativeImageryRasterLayer2` path that drew nothing
  isn't needed (issue #135, closed).
- The app's supported floor is macOS 27, not the macOS 14 that G3.0 set
  without a decision (`Package.swift`, `Info.plist`; G3 trap 3). CI's
  `shell compile` and `comms stack` jobs, which run the Swift package, move
  to GitHub's macOS 27 image (`xcode-27`, a preview).

### Fixed

- The feature renderer no longer draws a batch while its buffers are
  still mapped (#228, G3 trap 20, engine patch
  `featurerenderer-unmap-under-monitor.patch`). A batch arriving from the
  worker between the unmap and the draw was drawn mapped, a GL error
  that failed CI's basemap smoke now and then, and a bad frame in the
  app.

- An enrollment server that indents its signing reply, or sends an empty
  certificate element, no longer crashes the app (G3 trap 8, commo patch
  0009). commo read the whitespace between the reply's elements as a
  certificate and passed a NULL pointer to `std::string`. It now reads
  only elements, and fails the signing step on an empty one.

- commo's address reuse works on macOS (G3 trap 10, commo patch 0007).
  `socketSetAddrReuse` had no macOS branch, so with reuse on, every UDP
  listen socket failed. It now sets `SO_REUSEPORT` with `SO_REUSEADDR`.
- Removing commo's last mesh interface on a network interface no longer
  reads freed memory (G3 trap 11, commo patch 0008). It had crashed with
  SIGSEGV.

- A Swift process using commo no longer dies of SIGPIPE when a server
  closes a connection commo writes to (G3 trap 4, `dev/g3/NOTES.md`).
  commo's socket writes don't suppress the signal, and only the JVM
  ignored it; `CCommoShim` now ignores it for the whole process when it
  initializes commo's libraries.

- CI installs the same Homebrew versions in every job (`dev/g1/NOTES.md`
  §G1.33, Traps). Each runner installed what its image's Homebrew snapshot
  knew, and images roll out gradually, so on 2026-11-16 the CoT round-trip
  job got newer assimp and minizip bottles than the native job and the pin
  check failed it. Every install step now runs `brew update` first, and the
  pins moved to Homebrew's current versions (assimp 6.0.6, minizip 1.4,
  cmake 4.5.0, gdal 3.13.3_7) after the suites passed on them.
  `build-deps.sh` also rebuilds when a Homebrew pin moves.

- The `android.graphics` and GLES stand-ins now match Android in three
  places (G2 audit finding 7; issues #131, #132, #133; `dev/g2/NOTES.md`
  §Audit finding 7's rest). `BitmapRegionDecoder` closes the file it
  opened by path, on `recycle()` and on a failed open; it used to leak a
  descriptor per image. `Canvas.save`/`restore` cover the clip as well as
  the transform, `restoreToCount` is added, and the save count starts at
  1. The generated GLES shim throws `IllegalArgumentException`, as Android
  does, for a negative offset or an array too short for the call's count,
  instead of reading or writing past the array. New canary
  `dev/g2/render/test/graphics.sh` and new `gles-shim.sh` cases fail
  without the fixes.

- When the installed Java `IOProvider` fails an `isFile` or
  `isDirectory` query, the engine's filesystem proxy now fails too
  (issue #164; `dev/g1/NOTES.md` §G1.29). Before, a failed `isFile` left
  the path reading as a file: `getFileCount` counted it, `length`
  returned Java's length for it, and `listFiles` refused it as a file.
  `wave7-rest-ioprovider-query-errors.patch` checks all six queries.
  Six kernel-mode tests in `ioprovider_kernel_test.cpp` drive the proxy
  over a scripted `IOProvider` and fail without the patch.

- A JNI class init whose member lookup fails no longer leaves its
  `NoSuchMethodError` or `NoSuchFieldError` pending for the caller's next
  JNI calls (issue #161; `dev/g1/NOTES.md` §G1.28). All 65 guarded inits
  are cached in 69 `static bool` sites, and
  `wave7-sweep-class-init-clears-exception.patch` wraps each one in
  `ATAKMapEngineJNI_clearClassInitException`, which reports and clears
  whatever the init left. A new missing-member leg of
  `dev/g1/jni-tests/run.sh` puts a `Uri` without `parse` ahead of the
  kernel jars, and fails without the patch.

- commo's https paths (certificate enrollment, FTPS file transfers,
  mission packages) crashed the process or hung whenever they were given
  a CA, and with none accepted any certificate (issue #157;
  `dev/g1/NOTES.md` §G1.20). commo linked Apple's libcurl (LibreSSL), and
  its JNI library Homebrew's (openssl@4), so commo's OpenSSL 3 certificate
  store landed in another TLS library's `SSL_CTX`. `dev/g1/fetch-curl.sh`
  now builds curl 8.23.0 static on openssl@3, `libcommoncommo` carries it,
  the JNI library uses that copy, and `build-commo.sh`'s canary fails on
  any shared libcurl. Homebrew's curl left the build and the `Brewfile`.

- Wave 7, batch 1 (issue #142; `dev/g1/NOTES.md` §G1.21): the four
  Java-backed feature wrappers no longer crash when their class init
  fails. Their 5.5 inits had no guards at all (a failed `findClass` went
  into `GetMethodID` on a NULL class), `feature/Interop.cpp` ignored
  `checkInit`'s result in 16 marshals and skipped it in one, and every
  consumer called through the IDs regardless. Two upstream method-ID bugs
  in `ManagedFeatureDataStore2` are fixed as well: `setFeatureSetVisible`
  reached the plural Java method (a crash), and the unfiltered
  `queryFeaturesCount` returned the feature-set count. Pinned in `make
  test-jni` (`jni-tests/feature_guards_test.cpp`), guards and kernel mode;
  `dev/g1/tools/wave7/check_lookups.py` checks an init's lookups against
  the kernel jars before it is guarded.
- Wave 7, batch 2 (issue #142; `dev/g1/NOTES.md` §G1.22): the four
  Java-backed db wrappers (`ManagedDatabase2`, `ManagedDatabaseProvider`,
  `ManagedQuery`, `ManagedStatement`) no longer call through NULL method
  IDs when their class init fails: 23 consumers bail `TE_Err` and two
  destructors skip `close`. Two upstream bugs are fixed as well:
  `ManagedDatabaseProvider`'s init looked up a `DatabaseInformation`
  constructor 5.5 doesn't have, so `create` never worked on any JVM, and
  `RowIterator_isClosed` called `moveToNext`, advancing the cursor.
  Pinned in `make test-jni` (`jni-tests/db_guards_test.cpp`), guards and
  kernel mode; kernel mode now runs with G2's runtime `android.net.Uri`
  ahead of android-port's stub, as the app does.
- Wave 7, batch 3 (issue #142; `dev/g1/NOTES.md` §G1.23): the Java-backed
  elevation wrappers (`ManagedElevationChunk`, `ManagedElevationSource`
  and its chunk cursor) no longer call through NULL method IDs when their
  class init fails: both constructors return early, and the consumers
  bail with `TE_Err` or a neutral value. Two upstream bugs are fixed as
  well: the cursor's `getType` stored the type in the URI's member, so a
  later `getUri` overwrote it, and `query()` built its `QueryParameters`
  with `ElevationSource`'s constructor. Pinned in `make test-jni`
  (`jni-tests/elevation_guards_test.cpp`), guards and kernel mode.
- Wave 7, batch 4 (issues #142 and #141; `dev/g1/NOTES.md` §G1.24): the
  Java-backed core and renderer wrappers (`ManagedLayer`,
  `ManagedVisibilityListener`, `ManagedProjection`, `ManagedRenderSurface`,
  `ManagedMapRenderer3`, `ManagedGLLayer2`, `ManagedGLLayerSpi2`,
  `ManagedGLMapRenderable2`) no longer call through NULL method IDs when
  their class init fails. Upstream bugs fixed as well:
  `MapRenderer3_init` failed on every JVM (14 of its 19 lookups, F-1
  among them, named members 5.5 doesn't have); `getDisplayMode` and
  `getDisplayOrigin` inverted their success test and returned the
  default; `ManagedRenderSurface` kept one `isRenderSurface2` flag for
  every surface; and `ManagedMapRenderer2.h` reused `ManagedLayer.h`'s
  include guard. Pinned in `make test-jni`
  (`jni-tests/core_renderer_guards_test.cpp`), guards and kernel mode.
- Wave 7, batch 5 (issue #142; `dev/g1/NOTES.md` §G1.25), which
  completes wave 7: the quantized-mesh source layer, the geometry model,
  the bitmap loader's protocol handler, the `IOProviderFactory` proxy and
  the projection SPI no longer call through NULL method IDs when their
  class init fails. The bitmap loader's init, which checked nothing, gets
  the house guard. A Java `ProjectionSpi` that throws no longer leaves
  its exception pending through `ProjectionFactory3_create`. Pinned in
  `make test-jni` (`jni-tests/rest_guards_test.cpp`), guards and kernel
  mode.

### Security

- Importing a GeoJSON file can no longer make GDAL reach the network
  (issue #167; `dev/g1/NOTES.md` §G1.27). A legacy `crs` link made the
  engine fetch its `href`, through GDAL's own HTTP client
  (`CPLHTTPFetch`), which the #155 lockdown didn't cover. `keepOffline()`
  now also installs a fetch callback that refuses every request, so
  nothing in GDAL can use that client. The file still imports, in WGS 84.
  `make test-gdal-network` (CI) gains a GeoJSON leg that fails without
  the callback.

- Opening imagery or elevation can no longer make GDAL reach the network
  (issue #155; `dev/g1/NOTES.md` §G1.26). Through the engine's own
  imagery and elevation paths, a raster VRT fetched its `/vsicurl/`
  source, a `GDAL_WMS` file sent GetMap requests, and a valid GeoTIFF
  fetched through a hostile `.ovr` beside it. A driver list in each open
  can't stop the last one, because GDAL opens a raster's `.ovr` with every
  driver. So both GDAL inits now call `keepOffline()`
  (`dev/g1/jni-extra/mactak_gdal.cpp`; the Java init through
  `patches/gdal-offline-only.patch`). It puts every driver outside one
  allowlist into `GDAL_SKIP`, and sets `CPL_VSIL_CURL_ALLOWED_FILENAME` so
  that every curl file system refuses every path. The allowlist covers the
  engine's imagery and elevation formats (GTiff, NITF, DTED, SRTMHGT,
  JP2OpenJPEG), the images in KMZ overlays (PNG, JPEG, GIF), MEM, and the
  layer formats. `dev/g2/render/test/gdal-network.sh`, in
  `make test-render` (CI), fails without it. GeoJSON's `crs` link (#167)
  went through a different path; fixed separately (above).

- Opening a layer file can no longer make GDAL reach the network (G1.14
  finding 10, issue #147; `dev/g1/NOTES.md` §G1.19). The engine opened
  layers with every GDAL driver allowed, so a hostile OGR VRT fetched its
  `/vsicurl/` source and a GML file fetched its WFS schema, which also
  wrote a `.gfs` beside it. `patches/ogr-open-driver-allowlist.patch`
  limits the layer import to GeoJSON, GPKG, KML, LIBKML, Shapefile, GPX
  and FlatGeobuf. `make test-gdal-network` (CI) checks it against a
  loopback listener: stock `ogrinfo` fetches, the engine doesn't.

- commo's https paths are settled (G1.14 finding 4, issue #146;
  §G1.20): given a CA they verify the chain and the TLS-server purpose,
  and refuse a wrong host name where the caller asks for the check
  (enrollment's `verifyHost`). With no CA they accept anything, which is
  upstream's design, so every macTAK call must pass one. `make
  test-commo-https` (CI) proves each case against loopback servers.

- G1.14 finding 9 (issue #150) is closed: no script reads kernel jars
  from `~/.m2` any more. The 5.5 re-pin already builds them from `src/`
  into `dev/g1/kernel-dist` against a private Maven repo;
  `dev/g1/kernel/classpath.sh` now logs on stderr when
  `MACTAK_KERNEL_DIST` points somewhere else, so a run's log shows which
  jars ran, and `dev/check-transplants.sh` documents which jars it
  covers.

## [0.3.2] - 2026-11-13 — G2: the shell, gestures, imagery, terrain and the exit run (gate open on trap 77) + G3.0 app skeleton

G2's gate stays open: the exit run's zero-dropped-frames gate still fails
about one run in 10–20 on a window-server stall (trap 77, #125), so this
is a patch release, not 0.4.0. G3.0 ships here because G3 isn't complete
either.

### Added

- G3.0, the app skeleton (`dev/g3/NOTES.md`): a Swift package at `app/`
  with the SwiftUI app `MacTAK`, a window with a sidebar and the engine's
  live map. `make app` builds `build/MacTAK.app` (a development bundle for
  this Mac), and `make test-app` builds every product and runs the Swift
  tests in CI. The G2 harness `mactak-shell` is now a product of the same
  package, on the shared library `MacTAKCore`, with unchanged flags and
  gates.
- `mactak.engine.EngineBridge`, the Java facade Swift calls, with a
  `MapConfig` in place of `WindowApp.start`'s 22 positional arguments.
  Drift tests keep Swift's `MapConfig` and `Gesture` in step with Java.
- The G2 exit run, `make exit-run` (`dev/g2/NOTES.md` §The exit run;
  dev Mac): real NAIP 2024 imagery, the landmarks and real USGS 3DEP
  terrain in the shell's window under a 10 s gesture tour (`shell
  --tour`), gated on zero dropped frames, with fps, render CPU, GPU time,
  GC pauses, peak memory and cold start reported in
  `dev/g2/build/exit-run.txt`. `fixtures/fetch-exit-data.sh` fetches the
  4 km clip over anonymous HTTPS and pins it by pixel checksums. The live
  window gains `--elevation`, cold-start timing, GPU time per frame
  (`GL_EXT_disjoint_timer_query`) and a per-dropped-frame breakdown; the
  shell reports its peak memory. Result: 60.1 fps, p95 17.3 ms, GPU p95
  1.15 ms, longest GC pause 0.009 ms; G2 stays open because about one run
  in 10–20 still drops one frame in the window server (trap #77).
- G2.6, elevation (`dev/g2/NOTES.md` §G2.6): GeoTIFF DEMs and DTED attach
  to the engine's elevation manager (`ElevationSources`); heights read back
  right (DTED with the geoid) and the terrain renderer draws them on ANGLE.
  `RenderSmoke` gains `--elevation`, `--tilt` and `--expect-height`, and
  checks that ray casts hit the terrain mesh. New fixtures
  `fixtures/make-dem.sh` (a tilted plane of known heights, as a GeoTIFF DEM
  and a DTED cell) and gate `render/test/elevation.sh` (make test-render,
  CI): heights at known points, terrain under the rays; off-frame and
  misregistered elevation fail.
- G2.4 b.1, GeoTIFF imagery (`dev/g2/NOTES.md` §G2.4 b.1): GeoTIFFs (and
  other GDAL rasters) render through the engine's GDAL path in the render
  smoke and the live window. The render path draws GDAL datasets with
  `DatasetRasterLayer2` beside the tileset layer (`BasemapLayers`), and
  registers a reader that turns their `file://` URIs into the paths
  `GdalTileReader` takes (`GdalImagery`). New engine patch
  `gdaltilereader-stock-gdal-bindings.patch` (41 in the series):
  `GdalTileReader` called TAK-GDAL-fork-only APIs the stock bindings lack.
  New fixture `fixtures/make-imagery.sh` (synthetic, UTM 10N, tiled, with
  overviews), `RenderSmoke --expect LAT,LON,RRGGBB`, and gate
  `render/test/geotiff.sh` (make test-render, CI): the right colour over
  known ground points; off-frame and misregistered imagery fail. The exit
  run's real data is chosen: NAIP 2024 (60 cm) and USGS 3DEP 1/3″, a 4 km
  window over Golden Gate Park to Twin Peaks, pinned by pixel checksums.
- G2 M3.4, gestures (`dev/g2/NOTES.md` §M3.4): the map takes Apple
  Maps–style input. The shell's AppKit handlers send each event across JNI
  (`WindowApp.input`) to the new `InputBridge`, which applies it on the
  render thread through the engine's `CameraController.Interactive`: drag
  and trackpad scroll pan; wheel, pinch and double-click zoom about the
  pointer; the rotate gesture and ⌥-drag turn; ⌥-drag up tilts. New gates:
  `render/test/input-bridge.sh` (CI, `make test-render`) checks where each
  gesture lands on screen; `shell/test/gestures.sh` (`make test-shell`)
  posts real input events through AppKit and checks each moved the camera
  by the exact amount. R4 (AppKit/JVM threading) is retired: the
  in-process host holds.
- G2 M3.3, the live window (`dev/g2/NOTES.md` §M3.3): after the first
  frame `WindowApp` keeps rendering until the shell stops it, applies live
  resizes (the shell sets the layer's drawableSize; the render thread
  recreates the EGL surface), renders at the display's backing scale
  (dpi = 72 × scale), pauses while occluded, honours `requestRefresh` /
  `setFrameRate` / continuous rendering, and logs frame times (present
  interval and render CPU time). The shell's JVM runs generational ZGC.
  `make test-shell` gains `shell/test/live.sh`: a scripted pan with a
  resize halfway, gated on presents, GL errors, the resize, content at
  the new size and decodable PNGs. Dev Mac: 60.2 fps, 0 dropped frames,
  render CPU p95 2.5 ms.
- A docs site: the README, CONTRIBUTING, CHANGELOG, the program documents
  in `docs/` and the engineering notes under `dev/` as one browsable site
  on GitHub Pages, with a sidebar, search and a table of contents on
  every page (`dev/docs-site/`, `make docs-site`, `docs-site.yml`). The
  pages are the repo's own files, built in MkDocs strict mode, so a
  broken link or anchor between them fails the PR; links to scripts and
  source point at GitHub. MkDocs and Material install from a hash-pinned
  requirements file.
- The rest of G2 is planned (`dev/g2/NOTES.md` "The rest of G2 — decided
  2026-11-12", roadmap G2): M3.3 → M3.4 (the R4 verdict) → G2.4 b.1
  imagery → G2.6 elevation (kept in G2) → the exit run; synthetic
  fixtures in CI plus a public-domain real-data clip for the exit run; the
  60 fps exit as zero dropped frames (a present over 25 ms) on the dev
  Mac, p95 reported (restated after M3.3, trap #61); Apple Maps–style
  gestures, tested in CI and on the dev Mac; G2.5 #7's teardown fix folds
  into M3.3.
- ATAK's app layer will be rewritten in Swift, package by package with the
  Java as the specification (`docs/atak-feature-coverage.md` §The
  app-layer decision; roadmap "Open before G3"). The engine and commo stay
  as ported; the Android stand-ins stay scoped to the render path. Swift
  calls commo's C++ API directly, falling back to the existing JNI
  boundary if that proves challenging. Swift reaches the engine through a
  narrow JVM facade, with direct C++ calls only where C++ owns the data;
  Swift map items become engine features. G2's exit run also reports GC
  pauses, peak memory and cold start, and M3.3 runs generational ZGC.
- The roadmap's G6 parity ladder gains rung 8, a native engine with no
  Java: the JVM leaves the shipped app after the application stands up
  (G3–G5), as the engine's Java renderers and layer code move to C++ one
  at a time in the order measurements point to.
- `make test-quic` gains a `peer` leg (`QuicPeerTest`): two commo
  instances with no server; B finds A from A's SA multicast on `lo0` and
  delivers a marker to A's QUIC inbound (`dev/g1/NOTES.md` G1.18). The
  leg fails with `patches/commo/0005-udpsocket-connected-sendto-macos`
  taken out. The interface-scanner bug the 5.5 spike reported against
  peer QUIC (`lo0` read as `127.51.68.120`) does not reproduce: peer
  QUIC works on `lo0` and `en0`, in NAME and PHYS_ADDR modes.
- Spike 2, 5.5 commo (`dev/spike/g55/`, NOTES §Commo): 5.5's
  commoncommo builds on macOS with its now-mandatory QUIC on ngtcp2's
  `ossl` backend, OpenSSL 3.5's own QUIC TLS API, over the same
  Homebrew `openssl@3` the rest of commo uses. quictls is OpenSSL 3.0,
  past end of life since 2026-09-07, and Homebrew's ngtcp2 links
  `openssl@4`. `commo.sh` checks six things, all green:
  - ngtcp2 1.26.0 builds against `openssl@3` (sha256 cross-checked
    with Homebrew's formula);
  - 5.5 commo builds through `dev/g1/build-commo.sh`, which gains
    opt-in `MACTAK_COMMO_*` overrides;
  - one OpenSSL runtime is linked;
  - streaming QUIC against an aioquic `takstream` stand-in: the
    handshake completes and markers arrive, and a clientAuth-only
    impostor is refused with `CONN_SSL_PEER_CERT_NOT_TRUSTED`, so
    security fix #1 holds on QUIC;
  - `tls-purpose.sh`;
  - the two-client CoT round-trip.

  Five commo patches:
  - the two G1 patches, ported;
  - `0003-quic-ossl-backend`;
  - `0004-platform-socket-cloexec-macos` (`SOCK_CLOEXEC` is Linux-only);
  - `0005-udpsocket-connected-sendto-macos`: BSD's `sendto` returns
    `EISCONN` on a connected UDP socket, so no QUIC packet left.

  Also found: commo's interface scanner misreads `lo0` on macOS (same
  code in 4.6), which blocks peer-to-peer QUIC discovery; and 5.5
  deprecates the `addStreamingInterface` overload `HeadlessCLI` uses
  (`atak-headless` gains opt-in `MACTAK_HEADLESS_CLASSES` and
  `MACTAK_JAVAC_LINT`). `spike-55.yml` gains a commo job. Trap 8 in
  `dev/spike/g55/NOTES.md` (commo hides the cause of a QUIC failure)
  stays open, with the patch that would close it described there.

- Spike 1, render step (`dev/spike/g55/`, NOTES §Render gates): the G2
  render gates pass on the 5.5 build linked against ANGLE/Metal. These
  are the same nine steps as `ci.yml`'s `render-angle` job, from GDAL
  georeferencing to the CAMetalLayer window surface, each with
  `glErrors=0` and `KHR_debug` on. `render.sh` runs the existing gate
  scripts unchanged: `dev/g2/render/env.sh` gains a `MACTAK_RENDER_ENV`
  hook (inert when unset) that hands it to `render-env.sh` (JDK 21, the
  5.5 jars, engine shadows regenerated from the 5.5 patches).
  `build-engine.sh` gains `G55_GLES=angle` and stages a signed
  `build/dist`. New patch `antialiased-lines-pattern-uint`: 5.5's
  anti-aliased line shader declared `in int a_pattern` but is fed
  unsigned shorts, so Metal refused every line draw
  (`GL_INVALID_OPERATION`); the series is now 38 patches.
  `GdalProjectionSmoke` accepts exactly two pixel conventions for the
  image's SE corner, 4.6's `[0, w]` (SE `(w, h)`) and 5.5's addressable
  `[0, w-1]` (SE `(w-1, h-1)`), and requires the centre at exactly half
  of it, so 4.6 still reads exactly (32, 32). `GLBatchGeometryRenderer4` needs no attribute
  guards. The steps also showed that 5.5 deprecates the
  `FeatureDataStore` APIs `LayerStore` uses, and that JDK 21's javac
  adds a `this-escape` lint.

- Spike 1, JNI step (`dev/spike/g55/`, NOTES §JNI glue): the 5.5 JNI
  glue builds, loads in a JVM and passes G1's JNI tests. The G1 load
  canary returns 42 through Java → glue → C++ → sqlite on JDK 21, and
  `dev/g1/jni-tests` pass in both modes. `kernel/build-kernel-jars.sh`
  builds the takkernel 8.30.5 jars from public sources only (a 5.5
  version of G0's Gradle patch, JOGL from jogamp.org, an `android-port`
  substitute rebuilt with one more stub) and regenerates the 116
  `javac -h` headers the 5.5 glue includes, which are committed in
  `jni-include/` and checked for drift in CI. Three new patches bring
  the series to 37:
  - `jsceneinfofactory-las-optional`: LAS behind `LAS_ENABLED`.
  - `common-managedlogger-guards`: 5.5's `JNI_OnLoad` crashed the JVM
    when `coremap.log.Log` could not load.
  - `jni-class-inits-new-in-55`: guards for the `HeightmapStrategy`,
    `HeightmapParams` and `FeatureDefinition` lookups.

  `spike-55.yml` now runs the jar build, the canary and the tests. Traps
  in `dev/spike/g55/NOTES.md`: 5 (`java_home -v N` falls back to the
  default JDK), 6 (the android-port substitute shadows kernel classes)
  and 7 (a missing slf4j crashed `JNI_OnLoad`, guarded by
  `common-managedlogger-guards.patch`). The 5.5 desktop jars are Java 11
  bytecode, so macTAK moves to JDK 21 in its own PR before the re-pin.

- Spike 1 of the 5.5 rebase (`dev/spike/g55/`, record in its `NOTES.md`):
  the 5.5 engine (takkernel 8.30.5) compiles and links on macOS arm64
  without 3D Tiles, 471 of 471 build steps on `macos-26`. 5.5 also
  compiles the GLTF and ASSIMP readers on every platform and adds an MS
  Access reader and libcurl, so the build takes tinygltf and
  tinygltfloader from upstream's own tree and assimp, mdbtools, glib and
  curl from Homebrew. macTAK's 37 engine patches ported to `TAK-Product-Center/atak-civ`
  5.5.1.10 as a 34-patch series that applies at `--fuzz=0` (17
  unchanged, 1 refreshed, 16 hand-ported; `cpp17-legacy-headers`,
  `megatexture-sharetile-comma-operator` and `terraintile-ecef-ge`
  dropped as fixed upstream). `refresh-patches.py` sorts a series
  against a new tree and accepts a fuzzed hunk only when its context
  survives; `build-engine.sh` builds the 5.5 engine without 3D Tiles
  (`formats/c3dt`) under `ninja -k 0` and lists every failing source;
  `.github/workflows/spike-55.yml` runs it on `macos-26` (not a
  required check). The port found that 5.5's own fix for the
  `GLMegaTexture` use-after-free (G2 trap 10) hangs once a tile is
  shared, so the 5.5 series keeps macTAK's version.

- `docs/atak-feature-coverage.md`: ATAK-CIV's feature set at the 4.6 pin
  mapped to what macTAK supports today (working, in the engine but unwired,
  to build, or platform-bound), with the app-layer numbers behind the open
  reuse-or-rewrite decision (1,781 files, 70% importing Android APIs, 33%
  Android UI).
- `docs/rebase-study-5.5.md`: the measured cost of moving the upstream
  baseline from `889eee2` (4.6.0.5) to the public
  `TAK-Product-Center/atak-civ` 5.5.1.10. Engine 0.59.1 → 8.30.5; new
  native dependencies cesium-native and draco (not wired for macOS
  upstream) and ngtcp2/quictls in commo; of the 37 engine patches, 17
  apply cleanly, 9 with fuzz and 11 fail (2 because upstream fixed the
  same bug); the commo TLS server-purpose patch (G1 security #1) still
  applies and is still needed. Recommends rebasing in stages before G3.
  (Spike 1 corrected the patch counts: the fuzz-3 dry-runs misplaced
  hunks, and `glbatchshaders-dead-store` is not upstream.)
  The roadmap (G3, G6, risk R8), the pathway-c risk register (R7) and the
  CONTRIBUTING reading order point to both docs.

- Clean Code skills for contributors and agents (`.claude/skills/clean-code*`):
  an entry-point skill that sets scope (code macTAK owns; never `src/` or
  generated output; inside engine patches, only the added lines) and
  precedence (CONTRIBUTING wins), plus nine topic skills adapted from the
  *Clean Code* summary gist: design, understandability, naming, functions,
  comments, source structure, objects/data, tests, smells. The skills
  reconcile the gist with house style: comments keep the why at patch
  sites, tests keep the `check()` canary style as one behavior per
  check, and the boy-scout rule never widens a focused PR. Examples come
  from this repo.
- M3.2 shell (`dev/g2/shell/`): the Swift/AppKit host — `jni_boot.c` finds
  `libjli` and boots the JVM in-process (`JNI_CreateJavaVM`), `main.swift`
  opens an `NSWindow` over its own `CAMetalLayer` and upcalls
  `mactak.render.WindowApp.start`; the JVM's render thread draws the
  M2/M3.1 stack into the shell's layer (ANGLE on Metal), publishes
  frame-done, parks for the shell's `--linger`, and tears down on its own
  thread at `stop()` before the shell exits with its exit code. The frame
  write uses a hand-rolled AWT-free PNG encoder — AWT must not initialize
  inside a process that owns an `NSApplication` (`dev/g2/NOTES.md` #43).
- `make build-shell` (compile-only, CI) and `make test-shell` (the
  dev-Mac GUI gate: window opens, 5 frames present, readback PNG,
  linger → stop → EXITED → exit 0); `shell/run.sh` shares
  `render/env.sh` with the render smoke so both build the same classes.
- CI: `shell-compile` job (macos-26, Zulu 8 headers) compiles the shell;
  the run stays a dev-Mac gate like M3.0's smoke-window split.
- Wave 5/6 reference tooling (`dev/g1/tools/wave5/`, `dev/g1/tools/wave6/`;
  not a CI gate): the audit and patch-generation/verification scripts
  behind the two JNI hygiene waves, parameterized off their `/tmp` scratch
  paths (`G1_REPO`, `G1_STAGING`) so a fresh clone plus the pinned `src/`
  tree (CONTRIBUTING.md) reproduces them — the wave-5 roster audit
  (`audit_roster.py`, `residuals.py`), patch regeneration + replay
  verification (each wave's `gen_patches.py`), the wave-6 class-init audit
  (`class_init_audit.py`) and guard-sweep editors (`guard_inits.py`,
  `fix_inline.py`), and `stage_baseline.py`, which rebuilds both wave-6
  staging trees from the repo alone (pristine + gdal-drift + committed
  patches). Validated by byte-rebuild: both trees and every regenerated
  patch come back byte-identical (`dev/g1/tools/README.md`).
- G2.4 b.0 — the `org.gdal` Java bindings (trap 17): `make gdal-java`
  (`dev/g2/fetch-gdal-java.sh`) generates the GDAL SWIG Java bindings from
  the sha256-pinned OSGeo release tarball matching `gdal-config --version`
  and links `libgdalalljni.dylib` against the same Homebrew `libgdal` the
  engine dylib links (install names asserted equal — one GDAL instance in
  the process); `gdal.jar` via `javac -source 8`, adhoc-signed,
  `PROVENANCE.txt`. `smoke/GdalJavaSmoke` proves load + version match,
  GTiff create/write/reopen/read, and records the GDAL 3 axis-order
  verdict for the engine's `SpatialReference` construction (trap #48,
  `dev/g2/NOTES.md` §G2.4b): it flips — `GdalLibrary` needs
  `OAMS_TRADITIONAL_GIS_ORDER` (b.2). Runs in CI's `render-angle` job;
  Brewfile + lock gain `swig`.
- G2.4 b.2 — `make test-gdal-projection` (`dev/g2/render/run-gdal-projection.sh`,
  `GdalProjectionSmoke`): the engine's own `GdalLibrary.init()` +
  `GdalDatasetProjection2.getInstance` on a GeoTIFF, GDAL 3, with the
  axis-order patch in effect; pixel ↔ ground round-trips exactly. CI
  `render-angle` runs it after `gdal-java`. `make check-engine-shadows`
  now handles one patch spanning several shadows.
- G1.9 JNI guard/behavior canary (`dev/g1/jni-tests/`; canary 3/4 of
  `make build`, standalone via `make test-jni`): the wave-5/6 JNI
  hygiene guards run against a real desktop JVM instead of static
  verification. Guards mode boots a JVM in-process from `libjli` with
  an empty classpath — every class-init failure must bail neutrally
  (TE_Err / 0 / 0.f, pristine JNIEnv) and `JNI_OnLoad` must fail with
  `JNI_ERR`, not crash (7 pins). Kernel mode runs the Java-backed
  `IOProviderFactory` proxy under the `java` launcher over the takkernel
  jars — real files through the fixed proxy (6 pins). Skips (exit 0)
  without a JDK 8; CI's native job installs Zulu 8 and uploads
  `takengine-jni-guards.xml` + `takengine-jni-kernel.xml`.

### Changed

- The engine casts rays on the CPU, as on Android
  (`glmapview.surface-rendering-v2` = 0 in `EngineLibrary`). The desktop
  default picked terrain on the GPU and read it back for every gesture
  event, a GPU sync in the middle of a frame; runs of the exit run that
  dropped a frame fell from about 40% to about 10% (G2 trap #76).
- `make test-kernel` runs takkernel's `:shared` tests again, beside
  `:port` (`dev/g1/NOTES.md` G1.15; closes `dev/spike/g55/NOTES.md`
  trap 11): 26 + 220 tests, 0 failures. `dev/g1/kernel/kernel-tests.gradle`
  (was `port-tests.gradle`) leaves `:shared`'s desktop MIL-STD-2525 glue,
  which needs the TAK-artifactory renderer, out of the compile and its 67
  tests out of the run, and excludes `ToolbarItemTest` (`Bitmap` →
  `Stub!` on the compile-only android-port substitute).
- **The re-pin: macTAK's upstream baseline is ATAK-CIV 5.5.1.10**
  (`TAK-Product-Center/atak-civ` @ `9f6893d`, takkernel 8.30.5), replacing
  4.6.0.5 (`889eee2`); 3D Tiles stays out. `dev/spike/g55/NOTES.md` is the
  record (State: re-pin, traps 10–13).
  - Engine: `build-native.sh` builds 5.5 (tinygltf from upstream's LFS
    tarball, assimp/mdbtools/glib/curl, Ninja `-k 0` with
    `summarize-build.py`); `dev/g1/patches` is the 38-patch 5.5 series;
    `dev/g1/jni-include` the 116 `javac -h` headers (`gen-jni-headers.sh`
    goes). Two stale upstream tessellation tests are excluded by name
    (trap 10).
  - Kernel jars build from `src/` (`dev/g1/kernel/build-kernel-jars.sh`,
    `make kernel-jars`) into `dev/g1/kernel-dist`, ordered by
    `dev/g1/kernel/classpath.sh`; the 0.59.1 transplants and `slf4j-api`
    go. `make test-kernel` runs takkernel's `:port` tests; `:shared` does
    not compile from public sources at 5.5 and is open (trap 11).
  - Commo: the 5-patch 5.5 series, QUIC on ngtcp2's `ossl` backend
    (`dev/g1/fetch-ngtcp2.sh`), JNI headers from `javac -h`;
    `make test-quic` with aioquic `--require-hashes`.
  - Java: `LayerStore` on `PersistentDataSourceFeatureDataStore3`,
    `FeatureLayer3` over `FeatureDataStore4`, `HeadlessCLI` on the
    `StreamingTransport` overload; `-Xlint:all -Werror`, no relaxations.
    `atak-headless` recompiles when a jar changes (trap 12).
  - Render: `dev/g2/render/env.sh` regenerates the engine shadows from
    `src/`; `engine-shadows/` and `make check-engine-shadows` go.
  - JDK 21 only (`dev/jdk.sh`); CI checks out the 5.5 tree sparse, builds
    the kernel jars, and renames the JVM job "JVM tests (macOS arm64)";
    `spike-55.yml` goes. `.markdownlint-cli2.jsonc` honours `.gitignore`
    (trap 13).
- atak-headless's outgoing CoT carries `access='Undefined'` on both its
  events, presence and marker (`CotXml.java`). MIL-STD-6090 requires the
  attribute, and 5.5's `takproto/cotevent.proto` asks new clients to
  populate it on every outgoing message (`docs/rebase-study-5.5.md`,
  "Finding independent of the rebase"). `CotEventSelfTest` checks both
  events; the hermetic round-trip shows commo relays it.
- macTAK runs on JDK 21 (`dev/spike/g55/NOTES.md` §State, JDK 21; the
  #99 review's decision). Every JVM macTAK starts, and the `javac` for
  its own Java (`--release 21`), use JDK 21: the canaries,
  `atak-headless` and its tests, `jni-tests`, the render harness, the
  GDAL bindings and the Swift shell. JDK 8 stays a 4.6 build tool until
  the 5.5 re-pin, for upstream's Gradle 6.9.1 and `javah`. New
  `dev/jdk.sh` finds both by version (`MACTAK_JDK21_HOME`,
  `MACTAK_JDK8_HOME`); CI installs both where 4.6 tools run. javac 21's
  `this-escape` lint fixed in the `Matrix`, `Paint` and `Canvas`
  stand-ins. g55 trap 9: the shell booted an inherited JDK 8
  `JAVA_HOME`, now guarded in `shell/run.sh`.
- `CONTRIBUTING.md`'s rebase section allows a 5.5 run to reuse a G1/G2
  gate through an opt-in `MACTAK_*` override in the 4.6 script (unset, no
  change; documented in the script's header), rather than a copy under
  `dev/spike/g55/`, so both versions run one copy of each gate.
- The 5.5 rebase follows house style (docs only). `CONTRIBUTING.md` has a
  "Rebase work (4.6 → 5.5), until the re-pin" section that says where 5.5
  patches, harness changes and jars land, that a 4.6 patch fix lands in
  both series, that 5.5 shadows need a drift gate, and how branches, CI
  (`spike-55.yml`) and the g55 trap lineage work; its reading order and CI
  table add `dev/spike/g55/NOTES.md`, `spike-55.yml` and
  `ots-profile-drift.yml`. `dev/spike/g55/NOTES.md` opens with a dated
  State section. `docs/rebase-study-5.5.md`'s patch table now gives
  spike 1's measured port (17 unchanged, 1 refreshed, 7 hand-ported,
  9 reworked, 3 upstream) instead of the `--fuzz=3` dry-run (g55 traps
  1–2). The roadmap has spike 1's dated paragraph, `docs/ci-qa.md` an
  as-landed note for `spike-55.yml`, and the README lists both 2026-11-11
  docs.

### Fixed

- The engine deleted feature buffers whose unmap was still queued and then
  unmapped the deleted names (`GL_INVALID_OPERATION`, and a leaked buffer
  name each time on GL ES). New engine patch
  `featurerenderer-unmap-before-discard.patch` (42 in the series). The
  error showed only now and then because the engine clears GL errors
  itself; the exit run now checks through ANGLE's debug output (G2 trap
  #75).
- USGS 3DEP elevation read 32 m high: the GeoTIFF declares no vertical
  datum, so the engine took its heights as ellipsoid heights. The exit
  run's fetch stamps NAVD88 on the clip (G2 trap #74).
- `dev/g2/render/env.sh` rebuilt the render classes only when an input was
  newer than them, so deleting a patch left its patched class in place; it
  now also rebuilds when the set of sources and patches changes (G2 trap
  #70).
- The Swift shell's PNG artifacts never decoded since M3.2: the AWT-free
  writer left the zlib stream unframed (no `IDAT` chunk). Fixed, and the
  live leg now decodes its PNGs (`dev/g2/NOTES.md` trap #59).
- `WindowApp.teardown` destroys EGL whenever it was initialized, also when
  a run fails before the render context exists (G2.5 #7, its teardown
  part).
- `ManagedFeatureDefinition`'s consumers no longer call through the NULL
  method IDs a failed class init leaves (`dev/g1/NOTES.md` G1.17). New
  `managedfeaturedefinition-consumer-guards.patch`: they return `TE_Err`
  or upstream's default encoding. `make test-jni` pins it and the two 5.5
  JNI guard patches: 4 guards-mode tests on a Java-backed definition, and
  a new noslf4j leg (the kernel jars without `slf4j-api`) for
  `common-managedlogger-guards`. Each pin fails with its patch taken out.
- Point icons draw on the map (`dev/g2/NOTES.md` §Asset icons). The render
  path's Android context now serves `asset:` URIs from the classpath,
  where takkernel's desktop jar packages them (`ClasspathAssets`); before,
  every icon load failed and the engine retried on a new thread each
  frame. With icons loading, the point renderer's desktop-GL state raised
  `GL_INVALID_ENUM` on ANGLE every frame: new engine patch
  `points-es-state-desktop-only.patch` (40 in the series). New canary
  `render/test/asset-icons.sh` (make test-render, CI) fails on any
  unresolved `asset:` URI.
- commo names a failed QUIC handshake's cause in its log, e.g. `quic IO
  error during handshake: recvfrom failed: Connection refused (errno 61)`
  instead of the bare first half (`dev/g1/NOTES.md` G1.16; closes
  `dev/spike/g55/NOTES.md` trap 8). New
  `patches/commo/0006-quic-socket-error-cause.patch`: `UdpSocket`'s
  `sendto`/`recvfrom` failures carry their errno, and the QUIC handshake's
  rethrow keeps it. `make test-quic` gains a `cause` leg (a closed loopback
  port) that fails without the patch.
- The Brewfile lists the spike's Homebrew packages (`ninja`, `mdbtools`,
  `glib`, `assimp`, from `spike-55.yml`), so they are in the lock and
  the OSV scan; `supply-chain.yml` now runs on any workflow change,
  since its drift step reads them all (`dev/spike/g55/NOTES.md` trap 4).
- `grep -q` at the end of a pipe under `pipefail` now has a guard (G1
  trap 2, G2 trap 8, `dev/spike/g55/NOTES.md` trap 3): grep quits on the
  first match, the writer takes SIGPIPE, and the match reads as a
  failure. `dev/check-pipefail-grep.sh` (`make lint`, CI's lint job)
  fails any such script under `dev/`; it found four, now fixed by
  capturing first: `dev/g2/fetch-angle.sh` (two `lipo -info` checks and
  the `otool -L` Metal check, part of G2.5 finding #7) and the commo
  canary in `dev/g1/build-commo.sh`. `dev/check-transplants.sh` and the
  pre-commit hook also cover `dev/spike/g55/transplants/`, ready for the
  rebase's 5.5 jars.
- The Swift shell exits with the render's exit code (`dev/g2/NOTES.md`
  §G2.5, trap #56, G2 correctness audit #8). It exited 0 on every run:
  AppKit's `terminate` ends the process itself, so the lines after
  `app.run()` that read `WindowApp`'s code never ran, and a failed
  render, a missing basemap and an EGL failure all read as success.
  The shell now exits from `applicationWillTerminate` with that code.
  `dev/g2/shell/test/exit-code.sh`, the new second leg of
  `make test-shell`, requires exit 2 for a basemap that does not exist.

- A missing or malformed option value is a usage error, exit 2
  (`dev/g2/NOTES.md` §G2.5, trap #55, G2 correctness audit #6). The
  Swift shell crashed in an array-index trap when a value option came
  last (`mactak-shell --out`), and `RenderSmoke` ended in a Java stack
  trace and exit 1 for the same input or for a non-number. Both now
  print `<option> needs a value` (or `bad <option> <value>`) and exit 2.
  `dev/g2/shell/test/args.sh` and `dev/g2/render/test/args.sh` pin it in
  CI.

- `dev/g2/shell/run.sh` removes its scratch `MACTAK_HOME` again
  (`dev/g2/NOTES.md` §G2.5, trap #54, G2 correctness audit #5). The
  script armed an `EXIT` trap and then `exec`ed the shell binary, which
  replaces bash, so the trap never ran and each run left a directory in
  `$TMPDIR`. It now runs the binary normally and exits with its status.
  `dev/check-trap-exec.sh` (CI lint job, `make lint`) fails any `dev/`
  script that execs past an `EXIT` trap.

- `Uri.getQueryParameter` decodes `+` to a space (`dev/g2/NOTES.md`
  §G2.5, G2 correctness audit #4). The macOS `android.net.Uri` stand-in
  returned `My+Layer` for `?layers=My+Layer`; Android returns
  `My Layer`. `%2B` still reads back as a literal `+`, and `getQuery()`
  is unchanged. Seven query checks join `dev/g2/render/test/uri.sh`.

- The GLES shim refuses an array-backed `Buffer` for vertex arrays
  (`dev/g2/NOTES.md` §G2.5, trap #53, G2 correctness audit #3).
  `glVertexAttribPointer` and `glVertexAttribIPointer` passed GL a
  pointer into a temporary copy of the backing array and then freed
  the copy, leaving GL a dangling pointer at draw time. They now throw
  `IllegalArgumentException`, as Android does; `gen-gles-shim.py` emits
  `bufferDirect` for those two entry points and `mactak_gles.c` is
  regenerated. `dev/g2/render/test/gles-shim.sh` (CI render job,
  `make test-render`) pins the contract.

- `Uri.fromFile` round-trips any path (`dev/g2/NOTES.md` §G2.5, trap
  #52, G2 correctness audit #2). The macOS `android.net.Uri` stand-in
  built `file://` URIs from the raw path, so a `#` or `?` in a folder
  name cut `getPath()` short and `%25` read back as `%`; the engine
  opens its databases at that path. `fromFile` now encodes the path as
  Android does, and `Uri.encode` keeps Android's unreserved set
  (`_-!.~'()*`). `dev/g2/render/test/uri.sh` (CI's JVM job) pins it.

- The render smoke's basemap leg can now fail (`dev/g2/NOTES.md` §G2.5,
  trap #51, G2 correctness audit #1). `RenderSmoke` and `WindowApp`
  passed on "content pixels > 0", which the vector layer drawn over the
  basemap satisfies by itself (23890 of 262144 px in CI), so a basemap
  that never rendered still read `PASS`. `ContentGate` now requires
  content to cover half the frame when a basemap is attached, for the
  poll loop and the verdict alike. `dev/g2/render/test/basemap-gate.sh`
  (CI, `make test-render`) builds a basemap that misses the camera frame
  and requires the smoke to fail. `fixtures/make-basemap.sh` takes
  optional bounds for it.

- commo's `closeSocket` diagnostic printed twice per close
  (`dev/g1/patches/commo/0001-diag-socketRead-errno.patch`, found in the
  G1 security audit's native-code read, `dev/g1/NOTES.md` §G1.14). The
  patch carried the `[commo-diag] closeSocket` block twice at the one
  `::close(fd)` macOS builds. The duplicate is gone. NOTES said the patch
  probed "both `::close(fd)` sites"; the other is Android-only netlink
  code, so it now says closeSocket.

- G1 correctness audit, pass 3 (`dev/g1/NOTES.md` §G1.13, four traps):
  the kernel-mode JNI pins cleaned up with `remove(dir)` on a non-empty
  directory, which fails, leaking a `/tmp/takjni-kernel-*` dir per
  `make test-jni` run. They now unlink and `rmdir`, and a leak fails
  the pin. `JniGuardsOnLoad.LeavesTheEnvClean` no longer relies on the
  previous test having called `JNI_OnLoad`; run alone or shuffled, it
  had passed vacuously. `jni_test_env.hpp` drops an always-true null
  check on a function address, which clang warned about in every test
  TU, and its comment now states the real linkage, not a weak import.
  `make-datapackage.sh` prints its usage instead
  of an unbound-variable error. The rest of `dev/g1` (patch series at
  `--fuzz=0`, the GDAL 3 VSI port, the C++17 header patch, `tools/`)
  was reviewed with no change needed.
- `dev/g1` docs-only cleanup: NOTES §G1.11 now quotes the CI results it
  had left pending (#75's hermetic round-trip `PASS` and `layer.sh` in
  `native-engine`). Its `System.exit` trap names the guard that exists,
  the round-trip's exit-code check, and the path left unpinned. §G1.11
  and §G1.12 headings name their branches, as §G1.10's does. This
  section's entries are back in newest-first order.
- GDAL 3 axis order on the C++ OGR path (`dev/g1/NOTES.md` §G1.12, the C++
  residual of G2 trap #48): an offline layer in a projected CRS (UTM
  shapefile, Web-Mercator GeoPackage) opened with lat/lon swapped. The
  engine's native transforms target a plain `importFromEPSG(4326)`, which
  GDAL 3 orders lat,lon. `dev/g1/patches/gdal3-axis-order-cpp-default.patch`
  sets `OSR_DEFAULT_AXIS_MAPPING_STRATEGY=TRADITIONAL_GIS_ORDER` first thing
  in `GdalLibrary::initImpl`. `test/layer.sh` gains UTM 10N and EPSG:3857
  legs and checks a known point's coordinates on every leg; before, it only
  counted features.
- G1 correctness audit, pass 2 (`dev/g1/NOTES.md` §G1.11, five traps):
  `CotEvent` refuses a received `<point>` without a finite, in-range
  lat/lon, and Java-only number forms (`45f`, `0x1p5`). The tracks DB had
  stored them as `"NaN"` text, which reads back as 0,0. `TrackStore`
  stores an unknown `hae` as SQL NULL. `CotXml.xmlEscape` keeps tab/LF/CR
  and replaces characters XML 1.0 cannot carry; one control character in
  a callsign had made every outgoing CoT unparseable. `HeadlessCLI`
  closes the tracks DB on failure exits too (`System.exit` had skipped
  the `finally`). `run.sh` fails fast when client A exits before
  iface-up. Pinned by 13 new `CotEventSelfTest` assertions
  (`test/cot.sh`).
- G1 correctness audit (`dev/g1/NOTES.md` §G1.10): `getDirContents` and
  the filtered `IO_listFiles` no longer return empty listings. They passed
  an unbound `STLVectorAdapter` to `listFiles`, the core-engine twin of the
  jni-proxy bug G1.9 fixed; fixed by the new
  `dev/g1/patches/stlvectoradapter-bind-contents.patch`. Engine patches now
  apply with `--fuzz=0`, and the megatexture patch, which had only ever
  applied with fuzz, is regenerated. The build scripts' EXIT trap no longer
  SIGTERMs the script itself when it's run from a terminal (exit 143 after
  a successful build). atak-headless XML-escapes uid/callsign in the CoT it
  sends, validates `--send-marker`/`--duration`, refuses a data package
  whose address proto disagrees with its certs, and refuses a
  same-basename PKCS#12 pair before one file overwrites the other.
  `CotEvent` reads `<point>`/`<contact>` as direct children,
  `LayerStore.bounds()` now unions Z, and `test/layer.sh` checks exact
  feature counts.
- GDAL 3 axis order (trap #48): `GdalLibrary.EPSG_4326` and every dataset
  SRS `GdalDatasetProjection2` transforms through are pinned to
  `OAMS_TRADITIONAL_GIS_ORDER` via a new `GdalLibrary.traditionalGisOrder`
  helper, so the engine's `TransformPoint(lon, lat)` calls (written for
  GDAL 2.x) georeference correctly on GDAL ≥ 3; previously
  `(Infinity, Infinity)`. Engine Java patch + shadows
  (`dev/g1/patches/gdal3-axis-order-traditional-gis.patch`). Also: the
  render classpath puts `gdal.jar` ahead of `android-port-3.1.0.jar`, whose
  GDAL 2.4-era `org.gdal` copy was the real source of trap 17's
  `UnsatisfiedLinkError` (trap #49); `GdalLibrary.init()` still stopped at
  the excluded VSI filesystem-handler native (trap #50) until the next entry.
- `GdalLibrary.init()` completes on GDAL 3 (trap #50): `jni/vsi_jfile.cpp`
  rejoins the JNI glue via `dev/g1/patches/vsi-jfile-gdal3-api.patch`, which
  ports its `VSIFilesystemHandler`/`VSIVirtualHandle` overrides to GDAL 3's
  interface (`Open` → `VSIVirtualHandleUniquePtr` + options, byte-count
  `Read`/`Write`, new `ClearErr`/`Error`, `shared_ptr` `InstallHandler`).
  The `/vsitakio/` Java-backed virtual filesystem is installed again;
  `GdalProjectionSmoke` asserts `init() == true` and opens a GeoTIFF through
  it (G2.4 b.1a).
- JNI layer bridge: a Java exception thrown inside a `GLLayer3` callback no
  longer poisons the render thread. `ManagedGLLayer2` now reports (once) and
  clears exceptions thrown by `getSubject()`, `draw()`, `release()`,
  `start()` and `stop()`, mirroring the draw-only fix
  `ManagedGLMapRenderable2` already got; the constructor also skips its
  marshal/adapt pair while an exception is pending, leaving the native
  subject null instead of populating it against a poisoned thread.
  (`dev/g1/patches/jnilayer2-exception-clears.patch`)
- JNI SPI dispatch: `ManagedGLLayerSpi2::create` no longer reports a Java
  exception thrown by the SPI as `TE_InvalidArg` with the exception still
  pending — the factory (`GLLayerFactory2`) reads any non-OK result as
  "not my subject" and advances to the next SPI, whose JNI calls then ran
  against the exception in flight. A thrown `create` is now described,
  cleared and reported as `TE_Err`; a clean null return keeps
  `TE_InvalidArg`. (`dev/g1/patches/jnilayerspi2-exception-clears.patch`)
- Terrain (per-frame bug): `GLGlobe` and `GLMapView2` guard
  `glEnable/glDisableVertexAttribArray(aEcefVertCoords)` — the planar
  terrain shader variants (`TerrainTilePlanar*`) declare no ECEF attribute,
  the location is -1 there, and both renderers select the planar variant
  for non-ellipsoid geometry, so every 2D/planar terrain frame raised
  `GL_INVALID_VALUE`. (`dev/g1/patches/attrib-location-guards.patch`)
- Terrain tile shader: `GLTerrainTile`'s local-frame selection tested
  `aEcefVertCoords > 0`, rejecting a legitimate attribute location 0 while
  the enable/pointer code in the same file (and the wave-2 guard patch)
  already accepts `>= 0`; ECEF terrain used the wrong local frame whenever
  the attribute landed on location 0.
  (`dev/g1/patches/terraintile-ecef-ge.patch`)
- Batch geometry (defensive hardening): `GLBatchGeometryRenderer3` guards
  every attribute-location query in the anti-aliased-lines and point
  draws. All eight queried attributes are used by the single cached
  program today, so -1 can only fire on a compile/link failure — the
  guards keep such a failure from poisoning the frame's GL error state.
  (same `attrib-location-guards.patch`)
- Terrain local frame (wave 5): `GLMapView2` picks the terrain tile's
  local frame from the active shader family's ECEF capability
  (`aEcefVertCoords >= 0`), as `GLGlobe` already did, instead of SRID
  equality between the projected elevation data and the draw SRID — a
  planar pass could concatenate the projected data's local frame whenever
  the elevation cache already held data in the draw SRID.
  (`dev/g1/patches/glmapview2-srid-capability.patch`)
- Batch geometry (wave 5): `GLBatchGeometryShaders` no longer stores
  `aRotation`'s uniform location into `aColor` — a dead store (the real
  `aColor` attribute lookup overwrote it a few lines later), kept from
  wave 4 as a report-only foot-gun.
  (`dev/g1/patches/glbatchshaders-dead-store.patch`)
- JNI bridge exception hygiene (wave 5): the remaining unguarded JNI
  dispatches on the live render-thread surface report (once) and clear a
  thrown Java exception instead of leaving it pending, where it turned
  every later JNI call on the thread into a silent failure:
  `jglobe.cpp`'s nine `CallbackForwarder` map-listener dispatches
  (`onMapMoved` fires per camera frame)
  (`jglobe-listener-guards.patch`); `jglmapview.cpp`'s two
  `CameraChangedForwarder` dispatches map a throw to `TE_Err` instead of
  a bare `TE_Ok` (`jglmapview-forwarder-guards.patch`); and
  `ManagedRenderContext`'s 16 sites — scalar getters return their neutral
  value, dispatch methods `TE_Err`, and the `getRenderSurface` helper
  clears so a throw no longer escapes the `NOTHROWS` constructor
  (`managedrendercontext-guards.patch`).
- JNI projection/math interop (wave 5): `ManagedProjection::forward` and
  `inverse` — the per-frame projection marshal path — map a throw to
  `TE_Err` before their null checks, and the shared `Interop_create`
  GeoPoint helper clears its own throw; core `Interop`'s per-frame
  `MapSceneModel` export no longer returns `TE_Ok` past a failed
  `NewObject` and its in-place `init()` dispatch is guarded. The
  `math/Interop` marshals gain null-argument guards (a null `jobject`
  there is a JVM crash, not a Java exception) plus `NewObject` guards,
  and the model resource-map marshal loop is guarded per call — those
  three are defensive only today.
  (`dev/g1/patches/projection-math-interop-guards.patch`)
- IOProviderFactory JNI (wave 5): `remove` and `mkdirs` use the file's
  own canonical `ExceptionCheck → Clear → TE_Err` guard their 11 sibling
  methods already had — a `SecurityException` previously fed garbage into
  the boolean, a coin-flip result with the exception still pending — as
  does `createTempFile`'s `getAbsolutePath` follow-up.
- IOProviderFactory file counts (wave 5): `getFileCount` called `isFile`
  twice; the second call was meant to be `isDirectory`, so the directory
  branch was unreachable and every directory returned `TE_IllegalState`.
  (`dev/g1/patches/ioproviderfactory-guards-and-filecount.patch`)
- JNI class-init failure masking (wave 6, systemic): every class/init
  function in the JNI tree guarded its lookups with an unconditional
  `return true` — a failed `FindClass`/`GetMethodID` stored null method
  IDs, reported success, and turned every later call on those IDs into
  undefined behavior. The sweep guards 46 live init functions across 40
  files (house `if(!x) return false;` shape; `SET_METHOD_DEFINITION` /
  `SET_FIELD_DEFINITION` macros carry the guard inside; inline
  `GetStaticObjectField`/`GetStaticFieldID` chains hoist a guarded
  `jfieldID`), and common.cpp's `JNI_OnLoad`/`ATAKMapEngineJNI_equals`
  lookups are guarded or exception-cleared. The Class/EngineLibrary
  block in `JNI_OnLoad` stays failure-tolerant by design — guarding it
  with early returns makes the JVM eagerly link `EngineLibrary` at load,
  whose verification needs bcprov the smoke classpath doesn't carry.
  (11 patches, `dev/g1/patches/*sweep*.patch` +
  `common-onload-classloader-guards.patch` +
  `textformat2-class-init-consumer-guards.patch`; notes in
  `dev/g1/NOTES.md` G1.8)
- Core Interop entry gates (wave 6, closes the wave-5 `NewObject` ×2
  residual): `GeoPoint_interop_entry`/`NativeProjection_interop_entry`
  now report their init result and the five callers gate —
  `Interop_copy` returns `TE_IllegalState`, `Interop_create` and both
  `Interop_wrap` overloads return `NULL` instead of calling
  `NewObject`/`CallBooleanMethod` against null method IDs.
- ManagedProjection scalar getters (wave 6 residual): `getMinLatitude`,
  `getMinLongitude`, `getMaxLatitude`, `getMaxLongitude`, `is3D` and
  `getSpatialReferenceID` bail with neutral values (`NAN`/`false`/`0`)
  when their method ID never resolved, instead of passing NULL into
  `Call*Method`.
- ManagedTextFormat2 desktop degradation (wave 6): every lookup in its
  init fails on desktop JVMs (the classes live in the Android app
  package), so the text-format consumers (`getStringWidth`,
  `getCharWidth`, `getCharHeight`, `getDescent`, `getStringHeight`,
  `getBaselineSpacing`, `getFontSize`, `loadGlyph`) and
  `ManagedTextFormatFactory::createTextFormat` now gate on the method
  IDs they use and return neutral values or `TE_Err` instead of calling
  through null.
  (`dev/g1/patches/textformat2-class-init-consumer-guards.patch`)
- `dev/g1` docs-only cleanup: NOTES §G1.8's audit paragraph now quotes
  `class_init_audit.py`'s canonical output (post-sweep fully guarded
  35, not 34; pre-sweep partial 4, not 3; unread clinit callers 23
  post-sweep, not 25 — the wave-6 entry gates closed 2); the wave-5
  defensive roster is committed into §G1.7 as a re-derived 27-file
  enumeration (100 sites on post-wave-6 main, 102 at the wave-5 close —
  wave-6's `ExceptionClear` hygiene drained `common.cpp` 6→4; both
  numbers now recorded in `dev/g1/tools/README.md`'s expected-output
  block); and the F-1 dead `setFocusPointOffset` slot is recorded
  (`MapRenderer3_init` binds it from a nonexistent `isAnimating(FF)V`
  and never consumes it — wave-7 deletes it). No code changes.
- JNI `IOProviderFactoryProxy::listFiles` (desktop JNI filesystem)
  dropped every directory entry: the `STLVectorAdapter` was
  default-constructed instead of bound to the caller's vector, so the
  Java `IOProviderFactory.list(File)` results (returned correctly) were
  collected into the adapter's private store and discarded —
  `getFileCount` on a directory reported `TE_Ok` with 0 and `length`
  on a directory reported 0. Both call sites now bind
  (`contents_w(contents)`).
  (`dev/g1/patches/ioproviderfactory-listfiles-adapter-bind.patch`;
  caught by the G1.9 kernel-mode pin `GetFileCountOfADirectory`, which
  failed 0-vs-2 on the first healthy-boot run)

### Security

- CI checkouts no longer leave the job token on disk
  (`dev/g1/NOTES.md` §G1.14, G1 security audit #12). 14 checkouts in
  `ci.yml`, `cot-roundtrip.yml` and `docs.yml` now set
  `persist-credentials: false`, as `supply-chain.yml` already did, so the
  token is not in `.git/config` while build scripts and Homebrew-installed
  tools run. The token is read-only and job-scoped; this is defence in
  depth. The two `changes` jobs keep it for their `git fetch`.

- The TLS server-purpose canary now covers OpenTAKServer's own
  certificate profiles (`dev/g1/NOTES.md` §G1.14, G1 security audit #1).
  `dev/g1/headless/test/tls-purpose.sh` signs a leaf with each profile
  pinned in `test/fixtures/ots-cert-profiles.cnf` (from OpenTAKServer's
  `ca_config.py`): the server certificate must connect and a user
  certificate must be refused. `dev/check-ots-profiles.py`
  (`make check-ots-profiles`) fails when upstream's profiles no longer
  match the pinned copy; `.github/workflows/ots-profile-drift.yml` runs
  it nightly.

- Recorded, not fixed: opening a layer file can make GDAL fetch remote
  URLs (`dev/g1/NOTES.md` §G1.14, G1 security audit #10). The engine
  opens layer files with every GDAL driver registered. An OGR VRT naming
  a `/vsicurl/` source, and a GML file whose `schemaLocation` names a WFS
  URL, each sent requests to a loopback listener. atak-headless opens
  only files the user names today; G6 must restrict drivers before it
  imports overlays from data packages or peers. The deep pass also
  records commo's stream framing, XML parse and lack of a listening
  socket as reviewed clean, and that native dependencies are only as
  current as Homebrew on the machine (#11). The #7 evidence block in
  NOTES moves out of the middle of #1's.

- atak-headless creates its `--db` tracks database owner-only (0600)
  (`dev/g1/NOTES.md` §G1.14, G1 security audit #7). The file holds every
  position received from other users, and the engine's sqlite open created
  it under the default umask, readable by every local account.
  `TrackStore` now creates a new file 0600 first; sqlite gives its journal
  files the same mode. `dev/g1/headless/run.sh` fails on any other mode.
  Pass 2 also narrows finding #4: commo's curl paths skip the chain check
  only when the caller passes no CA (or the transfer is peer-hosted), so
  G6 must always pass the truststore rather than patch commo.

- atak-headless escapes control characters in server-supplied output
  (`dev/g1/NOTES.md` §G1.14, G1 security audit #3). `headless:
  cot-received` printed a hostile server's ESC/BEL/C1 bytes straight to
  the terminal. The track summary printed parsed attributes, so a callsign
  carrying `&#10;` could forge a second `headless: track` line, one of
  the lines `run.sh` greps as evidence. `CotXml.printable` makes C0, DEL
  and C1 controls visible as `\xNN`. `HeadlessCLI` uses it for
  received CoT, contact uids and parse errors, and `CotEvent.toString`
  uses it per field. Pinned by six new `CotEventSelfTest` checks
  (`test/cot.sh`).
- commo TLS: the server certificate must now be fit for a TLS *server*
  (`dev/g1/NOTES.md` §G1.14, G1 security audit #1, High). Commo verified
  only that the server's certificate chained to the truststore CA, and
  skips hostname checks by design, so a same-CA `clientAuth`-only
  certificate (any enrolled user's) could impersonate the TAK server.
  `dev/g1/patches/commo/0002-sslcertchecker-require-server-purpose.patch`
  sets `X509_PURPOSE_SSL_SERVER` in `SSLCertChecker::checkCert`, which
  still accepts `serverAuth` and no-EKU server certificates.
  `dev/g1/headless/test/tls-purpose.sh` (CI: `cot-roundtrip.yml`;
  `make test-tls`) gives `fake-cot-server.py` a `--tls` mode and pins
  accept, accept, refuse. The impostor leg connects on unpatched commo
  and is refused with `CONN_SSL_PEER_CERT_NOT_TRUSTED` after.
- Transplant jar integrity is now enforced (`dev/g1/NOTES.md` §G1.14,
  G1 security audit): `dev/g1/transplants/SHA256SUMS` never listed the
  two slf4j jars, and the pre-commit hook's `shasum -c` only checks listed
  files, so an unlisted or swapped jar passed silently. CI never checked
  transplant hashes at all, though it loads these jars into a JVM next to
  native code. The slf4j hashes are added (both jars match Maven Central's
  published SHA-1). `dev/check-transplants.sh` fails on a mismatch *or* an
  unlisted jar; it backs the pre-commit hook, `make check-transplants` and
  a CI lint step that runs on every PR.

## [0.3.1] - 2026-11-07 — G2: window surfaces (M3.0–M3.1) + hardening

### Added

- `RenderSmoke --window W×H` + `make test-render-window` /
  `make test-render-resize` (M3.1): the engine renders into a real
  ANGLE window surface — a host dylib (`render/WindowHost.m`) owns a
  bare off-screen `CAMetalLayer` (no AppKit: AppKit wants the main
  thread and the `java` launcher's main is a spawned pthread, which a
  bare layer dodges), `render/WindowHost.java` drives it over JNI, and
  `--resize` changes the layer's `drawableSize` mid-run the way a real
  host does on a window resize. PASS requires a window surface on the
  layer, the mid-run resize gone through the host (`eglQuerySurface`
  truth at the new size), the `OnSizeChangedListener` fired, every
  `swap()` a successful present (counted; zero failures), and content
  pixels at the new size. ANGLE-Metal sizes a window surface once at
  creation and refuses a second surface on a live layer
  (`EGL_BAD_ALLOC`), so `adoptSurfaceSize` destroy-then-recreates on
  the same layer — the sizing contract is documented at the site
  (`mactak_egl.cpp`). The exercise needs no GUI session, so CI runs it
  itself, upgrading M3.0's compile-only/manual split (#49).

- `make smoke-window` (M3.0): the G2 window-surface gate — an NSWindow
  with a live `CAMetalLayer` becomes an ANGLE EGL window surface
  (`eglCreateWindowSurface`, Metal platform), draws a GL ES 3.0
  triangle, reads back centre/corner pixels into an exact-size P6 PPM
  artifact, and presents for 3 s (~30 fps). CI compiles it
  (`--compile-only`); the live run is manual on a GUI Mac. It fails
  instead of lying: unwritable/empty artifact (#39), nil Metal device
  exits 2 (#42), judging before EGL teardown so FAILs report live
  diagnostics (#38), 0 presented frames is a FAIL regardless of cause
  (#40 — decided strictest over log-only and hybrid options), unknown
  flags get a usage line (#37), and the present loop logs its measured
  duration (#41).

- `atak-headless --datapackage FILE` resolves an ATAK data package instead of
  hand-feeding flags: CoT host:port from `preference.pref`'s `cot_streams`,
  the callsign, and the PKCS#12 pair extracted to a temp dir — explicit
  flags still win, `MACTAK_CERT_PASS` overrides the package's password, and
  failures exit 2. Pure-JDK importer hardened against XXE, Zip-Slip and
  oversize entries (#31: 16 MiB for `preference.pref`, 64 MiB per PKCS#12,
  refused with the byte count); the address line takes a bracketed IPv6
  literal (stored unbracketed), range-checks the port to 1–65535 on the
  package and `--connect` paths alike, matches the proto token exactly
  (`ssl`/`tls`/`tcp` — `dtls` is refused, not mislabeled ssl), and refuses
  a client/truststore pair sharing one basename (#32); the canary
  (`test/datapackage.sh`) runs in the `jvm-tests` CI job, which now also
  compile-gates `HeadlessCLI.java` itself (#29 — CI previously never
  type-checked the launcher).

### Fixed

- The `--datapackage` cert temp dir is deleted on every exit, not just on
  the success path — a failed run no longer leaks extracted PKCS#12s in
  `$TMPDIR` (#27); the selftest cleans its `dpselftest-*` dirs too (#30).
- The canary's openssl recipe runs on bare macOS LibreSSL
  (`/usr/bin/openssl`), so the fixture builds without Homebrew OpenSSL (#28).
- Engine patch `megatexture-sharetile-comma-operator.patch`:
  `GLMegaTexture::shareTile` wrote `other,shareWith = this;` — the comma
  operator set `this->shareWith = this`, so every share after the first
  returned `TE_IllegalState`. `shareTile` has no callers at the pin
  (front/back swaps use `transferTile`), so G2.4 was never gated on it.
- Engine patch `quadtilenode4-resolvetexture-program-bind.patch` (G2.4a,
  groundwork for real imagery): `GLQuadTileNode4.resolveTexture` composited
  with `uColor` on whatever program was current — it now binds its own
  program first. Shipped as an engine shadow derived from the patch (the
  source tree stays at the pin), drift-gated in CI with the staged dylibs
  re-signed; the local drift check SKIPs loudly with its reason, the patch
  loop dies on failure, and codesign errors surface (PR #53).
- `render/WindowHost.m` compiles with ARC: under MRC the autoreleased
  `[CAMetalLayer layer]` was deallocated by `open()`'s `@autoreleasepool`,
  so the `jlong` the Java side received, every `g_layer` check and ANGLE's
  retain inside `eglCreateWindowSurface` all touched freed memory (the
  smoke passed on allocator luck). The Metal device is created once and
  handed to the layer instead of being fetched a second time (PR #55).
- The render harness stops passing without its evidence: a failed PPM
  renderback (`fopen` or short write) warns and gates
  (`MACTAK_SMOKE_PPM`); the ANGLE linkage check captures `otool -L`
  before grepping — under pipefail `grep -q` could exit 141 (EPIPE) and
  read as "stub linkage"; `fetch-angle.sh` runs `install_name_tool` bare
  and asserts `otool -D` reports `@rpath/<name>.dylib` (a skipped id
  rewrite left Electron's `./x` install names for dyld to trip over far
  from the staging); the smoke's `--out` parent is created before Java
  runs; `render/build-window-host.sh` honors `JAVA_HOME` (CI's
  setup-java) before `/usr/libexec/java_home` (PR #55).
- `headless/run.sh` polls A's log for `iface-up` (bounded at 90 s,
  failing with A's log) instead of a fixed `sleep 1` that raced the
  launcher's compile; `layer.sh` no longer silently asserts user files
  at exactly one feature (`FILE:N` overrides, a bare `FILE` says what it
  assumed, a non-numeric `N` falls back loudly); `make lint` covers
  `dev/g1/headless/atak-headless`, which the `dev/**/*.sh` glob never
  matched (PR #55).
- `fetch-angle.sh` keeps codesign stderr (swallowed failures exited
  undiagnosably) and both smoke runners guard the ANGLE dir before
  `cd`ing, where `set -e` ate the missing-ANGLE message; the render
  smoke's bcprov fetch retries — single-shot Maven Central curls flake
  CI; the classpath existence check splits on `:` only (a whitespace
  split false-failed spaced paths); window-host staleness is keyed on
  the build script and the JDK's `jni.h` too (PR #56).
- The G1 round-trip fails loudly when an `ogr2ogr` conversion dies (a
  silently dropped leg still printed PASS), and its evidence lands in
  one `mktemp -d` dir — `mktemp -t` leaked two orphans per run (PR #56).

### CI

- `cot-roundtrip.yml` gains `workflow_dispatch`, runs on edits to the
  workflow itself, and uploads failed-run evidence — the runner's
  TMPDIR dies with the job (PR #56).
- `supply-chain.yml` splits: the Brewfile job (`brew bundle`
  install/check, lock regeneration, and the new Brewfile == union of
  the workflows' `brew install` lines gate, which also triggers on
  `ci.yml` and `cot-roundtrip.yml` edits) stays on macOS, while
  osv-scanner runs on ubuntu — its container action is Linux-only and
  had never produced a results file on `macos-26` (PR #55).

## [0.3.0] - 2026-11-05 — G2: map renders (ANGLE on Metal)

### Added

- ANGLE (EGL 1.5 / ES 3.0 on Metal) occupies the engine's GLES slot: the
  engine renders from the JVM into an EGL pbuffer with zero GL errors
  (#17), gated by a pure-C canary (`smoke/egl-triangle.c`) that exercises
  Metal-platform → pbuffer → draw → readback independent of the engine.
- First map content: a GeoJSON `FeatureLayer` (polygons, lines, labels)
  renders through the engine on ANGLE (#18).
- Offline basemap: an MBTiles raster fixture (generated offline by the
  `gdal` CLI) renders under the vector layer (#18).
- Render smoke harness with PNG artifacts; `make build-angle` and
  `make test-render` gate it locally and in CI (#17, #18).
- `gen-gles-shim.py` emits a full-coverage GLES no-op stub
  (`mactak_gles_stub.c`), so stub-mode CI builds link again (#18);
  `make gen-gles-shim` + a CI drift gate keep the generated artifacts
  honest (#22).

### Changed

- The render smoke waits for content pixels — it polls the GL readback
  and keeps rendering until content appears (capped at 5× settle /
  min 15 s) instead of trusting a fixed wall-clock floor (#23).
- GLES shim cache evicts programs on `glDeleteProgram`, and debug paths
  get `FindClass` null-checks; `MACTAK_GL_DEBUG=2` dumps the Java stack
  next to the native backtrace (#22).
- The layer canary reports on every CI run (#17).

### Fixed

- `GLMegaTexture::release()/clear()` erase-while-iterating SIGSEGV under
  CI (#17).
- The ANGLE staging download retries release-CDN 504s: a mid-transfer
  drop (curl 56) is outside curl's default transient set, so
  `fetch-angle.sh` downloads with
  `--retry 5 --retry-delay 5 --retry-all-errors --retry-max-time 600`
  (#23).

## [0.2.0] - 2026-11-04 — G1: headless engine + CoT round-trip

### Added

- Deterministic native engine build plus a C++ test canary (G1.0), with
  the working tree consolidated under `dev/`.
- In-process engine load from a Zulu 8 arm64 JVM via JNI glue and a load
  smoke (#1).
- `atak-headless --connect HOST:PORT`: commoncommo stack headless; CoT
  round-trip verified against FreeTAKServer and OpenTAKServer
  (two clients, marker + presence relayed both ways) (#3).
- `atak-headless --layer FILE`: GeoJSON/GPKG/KML/SHP open through the
  native OGR provider into `PersistentDataSourceFeatureDataStore2` and
  read back — the offline-layer criterion, with a four-format canary in
  CI (#4).
- Track persistence: one JVM loads engine + comms together; received CoT
  persists through the engine's `DatabaseImpl` JNI into a sqlite tracks
  DB (`--db`), and the latest fix per uid prints on exit — witnessed on
  OpenTAKServer over TCP and SSL (certs from an ATAK data package) and
  hermetically in CI (#15).
- `fake-cot-server`: a CoT relay for local testing (buffers partial
  lines, relays bytes verbatim, relays client lines to other clients).
- Local dev gates: pre-commit hook chain (shellcheck, markdownlint,
  actionlint, jar SHA256 manifests) plus a Makefile (#5).
- Supply-chain automation: dependabot, Brewfile lock + osv-scanner job
  (#5).

### CI

- Tier 0/1 on GitHub Actions: docs lint, native-engine PR gate, JVM
  tests, shell/workflow lint (landed 2026-11-02; runners pinned to
  `macos-26`).
- CoT round-trip wired into CI — a run with empty artifacts fails
  (exit 4); `fake-cot-server` covers the hermetic leg (#5).
- Every PR reports — docs-only changes run no-op lint guards instead of
  leaving checks pending (#12, #14).

## [0.1.0] - 2026-11-02 — G0: engine builds on macOS arm64

### Added

- Founding feasibility report set (ATAK-CIV 4.6.0.5 evidence) and the
  program documents: architecture, Pathway C host strategy, gate-gated
  roadmap, CI/QA plan.
- Pathway A baseline: a WinTAK golden VM with a verified FreeTAKServer
  round-trip — the reference behavior for the port.
- `libtakengine.dylib` compiles and links on macOS arm64 (~460
  translation units), all five takkernel Java modules publish to
  mavenLocal on Zulu 8, and a `dlopen` smoke passes.
- CI Tier 0 seed: docs lint + shell/workflow lint.

### Changed

- Licensed under GPL-3; LAN IPs scrubbed from evidence; renamed macTAK.
