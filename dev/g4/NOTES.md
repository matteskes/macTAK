# G4 — data and import parity, rung 1

G4 lets the app import files the way ATAK 5.5 does. That covers 5.5's
vector overlays (KML/KMZ, GPX, shapefile, GeoJSON, GML, GeoPackage), its
FalconView DRW and LPT files, MVT tiles, zipped DTED, mission packages,
CoT files and user icon sets, and every other file type 5.5's resolver
list takes, from the four sources 5.5's Import Manager offers. It also
covers 5.5's exporters. **Exit:** from a clean start, the app
imports a fixed set of these files and shows the same overlays, items
and elevation that ATAK 5.5 shows for the same files
(`docs/roadmap.md` G4).

## The plan (proposed 2026-11-29; scope set by the owner: follow ATAK)

Decided before this plan:

- **The app-layer decision** (`docs/atak-feature-coverage.md` §The
  app-layer decision). ATAK's app code, including what 5.5 moved into
  takkernel's `shared` module, is ported to Swift with the Java as the
  spec. Swift reaches the engine only through `mactak.engine.EngineBridge`.
- **The engine parses and stores the files, as on Android.** OGR
  (`OgrFeatureDataSource`), FalconView (`FalconViewFeatureDataSource`,
  over mdbtools), MVT, GeoPackage (`GeoPackageFeatureDataStore2`) and
  DTED (`DtedElevationSource`) are takkernel's and already in macTAK's
  build (the bundled GDAL still lacks the GML and MVT drivers; §What
  macTAK has now). Swift gets no copy of features, attributes or geometry.
- **The roadmap rewrite of 2026-11-29** (#286). It dropped the first G4
  plan's Swift↔C++ bridge, `ImportedContent`, Swift-side SpatiaLite and
  data-package signing.
- **The exit compares against ATAK 5.5, not WinTAK** (owner,
  2026-11-29).
- **G4 follows ATAK** (owner, 2026-11-29). Where 5.5 has a behaviour,
  G4 ports it rather than choosing a subset:
  - all four Import Manager sources;
  - every resolver in `GetKernelSorters`;
  - 5.5's exporters;
  - an exit run against ATAK 5.5 itself.

  The only departures are what macOS can't do, and each is named where
  it occurs.

### What 5.5 does (read at the pin)

The 5.5 app and kernel were read at `atak-civ` `9f6893d` from `src/`'s
git objects (`git -C src show 9f6893d:<path>`). Findings come from
reading the code, not from running it.

**1. The resolvers moved to the kernel.** 5.5 deprecates the app's
`importfiles/sort/Import*Sort` classes (removal at 5.8). It replaces
them with `gov.tak.api.importfiles.ImportResolver` and its subclasses in
`takkernel/shared`:
`ImportKMLResolver`, `ImportGPXResolver`, `ImportGPXRouteResolver`,
`ImportSHPResolver`, `ImportSHPZResolver`, `ImportGeoJsonResolver`,
`ImportGeoJsonZResolver`, `ImportGMLResolver`, `ImportGMLZResolver`,
`ImportDRWResolver`, `ImportLPTResolver`, `ImportMVTResolver`,
`ImportDTEDResolver`, `ImportDTEDZResolver` (v1 `.zip`, v2 `.dpk`),
`ImportCotResolver`, `ImportMissionPackageResolver` (v1, v2),
`ImportUserIconSetResolver`, `ImportTXTResolver`,
`ImportAlternateContactResolver`, `ImportLayersResolver` and
`GeoPackageImportResolver`. These are what macTAK ports. The `*Sort`
classes are read only for behaviour that the kernel resolvers leave to
the app.

**2. A resolver matches, sorts, then notifies.**

- `match(file)`: by extension, then most resolvers sniff the content
  (`<kml`, a zip entry ending `.dt0`–`.dt3` with no `MANIFEST/`, and so
  on).
- `beginImport(file, flags)`: copies, moves or leaves the file in place
  under the resolver's destination directory. `IMPORT_COPY` beats
  `IMPORT_MOVE`, which beats `IMPORT_INPLACE`. A failed move falls back
  to a copy. `getDestinationPath` appends the extension when the name
  lacks it.
- `onFileSorted`: sends a `FileSortedNotification` (content type, MIME
  type, source and destination URIs, flags) to the file-sorted
  listeners, then calls the import listeners.
- Other flags: `SHOW_NOTIFICATIONS`, `ZOOM_TO_FILE` and `HIDE_FILE`.
- Format-specific work hangs off listeners that
  `ImportResolverCallbackRegistry` attaches per resolver class:
  - `CotCallback` on `ImportCotResolver`;
  - `GPXRouteCallback` on `ImportGPXResolver`;
  - `UserIconSetCallback`;
  - `MissionPackageCallback` (match and begin-import);
  - `DTEDZCallback` (begin-import and file-sorted);
  - `AlternateContactCallback`.

**3. The order matters.**

- `ImportFilesTask.GetKernelSorters` builds the list in a fixed order:
  KML, alternate contact, CoT, DRW, DTED, DTEDZ v1/v2, GeoJSON(Z),
  GML(Z), GPX, GPX route, LPT, MVT (`.mvt`, `.mbtiles`), prefs,
  SHP(Z), mission package v1/v2 (strict), user icon set, TXT (`.txt`,
  `.xml`), then dynamically registered resolvers (GeoPackage is one),
  then the layers resolver, then the not-yet-ported legacy ones.
- Last of all comes a non-strict mission-package resolver, so a zip
  with no manifest is imported as a mission package.
- `ImportFileTask` (one file) collects every resolver that matches and
  lets each trim the set (`filterFoundResolvers`). If more than one is
  left and `FlagPromptOnMultipleMatch` is set, the user picks. If none
  matches, the user is told the file is unknown.
- `ImportFilesTask.sort` (a directory) walks it recursively and doesn't
  overwrite a file already at its destination.

**4. One feature store for the vector overlays.**

- `WktMapComponent` opens one `PersistentDataSourceFeatureDataStore3`
  at `Databases/spatial2.sqlite`, with `OgrFeatureDataSource.metadataEnabled`
  set. It wraps the store in one `FeatureLayer3` ("Spatial Database"),
  which sits in the `VECTOR_OVERLAYS` render stack.
- It registers a content source per type: KML, SHP, GPX, GML, GeoJSON,
  FalconView LPT and DRW, and MVT. Each content source pairs a
  `*SpatialDb` importer with a `*ContentResolver`.
- At startup it refreshes the store, drops invalid entries, and rescans
  the `overlays` directory (`OverlaysScanner`). A file is kept there and
  re-read, not copied into the database.
- **GeoPackage is separate:** `GeopackageMapComponent` and
  `GeoPackageImporter` use `GeoPackageFeatureDataStore2` with an import
  database of their own.

**5. Where files go.**

- Vector overlays go under `overlays/` and DTED under `DTED/`.
- Mission packages go under `tools/datapackage/`, then are extracted,
  and each entry is sorted again.
- User icon sets go into `UserIconDatabase` (`iconsets.sqlite`). 5.5
  also ships five default sets in `assets/iconsets`.

**6. The Import Manager** (`importfiles/ui/ImportManagerView`).

- It offers four sources: Local SD, Gallery, KML Network Link and HTTP
  URL.
- It asks for a strategy (copy, move or use in place) every time. It
  builds a "remember this choice" box but never shows it
  (`//d.setCustomView(cb)`), so nothing remembers the choice (found in
  G4.1c).
- It posts a notification for each stage: "Attempting to copy",
  "finished import" with tap-to-zoom, and the failure and unknown-file
  dialogs.
- Imported overlays appear in the Overlay Manager under File Overlays.

### What macTAK has now

- `LayerStore` (G1, `dev/g1/headless`): OGR into a
  `PersistentDataSourceFeatureDataStore3`.
- The map attaches files only at startup, through `MapConfig.layers` and
  `LaunchConfig`.
- DTED elevation through G2's `ElevationSources`.
- GDAL kept offline: its HTTP client refuses every request, so a
  GeoJSON `crs` link can't fetch (#167, fixed). `make test-gdal-network`
  checks that OGR opens make no network requests.
- The bundled GDAL (`dev/deps/gdal-drivers.txt`) and the engine's open
  allowlist (`dev/g1/jni-extra/mactak_gdal.cpp`) didn't match 5.5's
  formats (G4.2a fixed GML and FlatGeobuf):
  - **No GML driver.** #168 (GML with schema downloads and `.gfs`
    writing off) was closed as deferred to its milestone, not done.
  - **No MVT driver.** This plan assumed 5.5 reads `.mvt` and
    `.mbtiles` through the engine's `MVTFeatureDataSource` over GDAL's
    MVT driver. It doesn't: 5.5 registers no "MVT" provider, and vector
    MBTiles go in as imagery (§G4.4b as built). The driver isn't needed.
  - **FlatGeobuf is still built and allowed.** #156, which drops it,
    was also closed as deferred.

  G4.2a fixed GML and FlatGeobuf.
- Data-package import for server connections (G3.2b, `DataPackage.swift`).
- The CoT model, marker and route importers, and StateSaver (G3.4a,
  G3.9, G3.10).
- The Overlay Manager tree (G3.11), whose File Overlays node is still
  empty.
- The app keeps its databases under `Application Support/macTAK/`. G4
  puts 5.5's `atak/` layout there: `overlays/`, `DTED/`,
  `Databases/spatial2.sqlite`, `tools/datapackage/`.

### Milestones

| Milestone | What | Gate |
|---|---|---|
| **G4.1** | the import pipeline: the overlay store behind the facade, the resolver port, the Import Manager with 5.5's four sources | a fixture imported at runtime draws, survives a relaunch, and is gone when removed (CI pixel gate); resolver rule tests; hand check |
| G4.2 | OGR overlays: KML/KMZ, GPX (with GPX routes), SHP(Z), GeoJSON(Z), GML(Z); GeoPackage; feature details and editing | a pixel gate per format family; `make test-gdal-network` over the import path |
| G4.3 | FalconView DRW and LPT | a pixel gate |
| G4.4 | elevation and tiles: DTED cells and zipped DTED; the MVT resolvers (`.mvt`, `.mbtiles`), which never match in 5.5; DTED streaming and the Elevation Downloader; tiled terrain, the Elevation Manager and DTED outlines; elevation use (Force DTED, Pull Elevation, coordinate entry); elevation overlays (slope, heat map, nadir toggle, viewshed, contours); the route elevation profile | elevation at a point after import; the MVT resolvers' parse answers as in 5.5; a streamed cell's and a tiled terrain source's height at a point; a forced-DTED point; a pixel gate and the frame gate per overlay; a route profile's heights and totals |
| G4.5 | CoT files; mission packages, import and export | a CoT file's marker on the map; an export → import round trip in CI |
| G4.6 | user icon sets, with 5.5's five default sets | an icon-set point's pixels (CI) |
| G4.7 | the rest of 5.5's resolvers: imagery (layers, with vector MBTiles, GRG, tilesets, KMZ packages), JPEG and video, TXT/XML, contact CSV, SQLite, JSON prefs, support info, APK and INFZ | a test per resolver; an imagery pixel gate; a JPEG's point on the map |
| G4.8 | export: 5.5's `ExporterManager` and the Overlay Manager's multi-select Export to KML, KMZ, SHP, GPX and mission packages; the media and video exporters; Tile Capture; Image Capture; FTP upload | export → import round trips per format (CI); a captured area's pixels; an upload to a local server |
| G4.9 | Map Layers: imagery choice, online sources (WMS, WMTS), Download and Cache, transparency, outlines; the whole Map Controls group; grid lines | a chosen layer's pixels; an online source from a local server; a cached area drawn offline |
| G4.10 | 3D models (files and streaming mesh services) and WFS | a model's pixels; a WFS layer from a local server |
| G4.11 | route tools: navigation and cues, the planner framework, route-around regions, embedded routes, draw mode, whole-line drag, dimming | a scripted self reaching each checkpoint with 5.5's cues; a route-around region in a planner's request |
| G4.12 | rubbersheeting: images and models fitted by hand, exported as GRG or OBJ; vehicle shapes | a fitted image's pixels; an export → import round trip; a placed vehicle's pixels |
| G4.13 | track history: breadcrumbs, the Track History tool, export, server tracks | a recorded track's points; an export → import round trip; server tracks from a local server |
| G4.14 | marker attachments, with the image gallery and viewer they need | an attachment kept with its marker; its badge's pixels; a sent attachment received |
| G4.15 | the TAK.gov link: sign-in and synced map sources (imagery and terrain) | map sources synced from a local stand-in server |
| G4.16 | hashtags: tags in remarks, the overlay and search, package tags on import | a marker found by its tag; a package's tags on its items |
| G4.17 | drawing tools: the toolbar, creating and editing shapes, editable details, telestration, tactical graphics, BPHA | a drawn shape's pixels and CoT; an edit kept across a relaunch |
| Exit | `make g4-exit`: the fixture set imported from a clean start, compared with ATAK 5.5 running in an Android emulator | overlays, items and elevation match 5.5's for the same files; the owner watches |

### Build order

Set 2026-12-07 (owner). The milestone numbers stay as they are, so the
references in issues, PRs and these notes still hold; this list, not
the numbering, says what is built next. Shapes go first among the new
work because 5.5's Download and Cache, route-around, the route
profile's analysis panel, rubbersheets, hashtags and the data package
lasso all use them.

1. G4.5c3, the map select tool, already under way.
2. Shapes: G4.5d, then G4.17, then G4.2d.
3. Elevation: G4.4c–g, in that order (all but G4.4g could also come
   before shapes).
4. G4.14, attachments: G4.7b's JPEG import, G4.8b and G4.16 use them.
5. Imagery: G4.9a with G4.7a, then G4.7b–d, then G4.9b–d.
6. **Checkpoint run:** `make g4-exit` over the fixtures of the work done
   so far (import, shapes, elevation, imagery), against 5.5 as the exit
   does. It doesn't close anything; what fails is fixed before step 7.
7. G4.6, icon sets (it needs nothing, so it may fill a gap anywhere).
8. G4.10, then G4.12.
9. G4.8, export, a–e: after everything it exports.
10. G4.11, route tools: route-around needs shapes.
11. G4.13, track history: its export after G4.8.
12. G4.15, the TAK.gov link: after G4.4d and G4.9.
13. G4.16, hashtags: after attachments.
14. G4.5e, the lasso: after G4.17. It may come any time after step 2.
15. The exit.

### The PRs

Each PR appends its as-built section here, as in G3.

#### G4.1, the import pipeline

- **a `g4/overlay-store`.** The facade opens 5.5's store:
  - one `PersistentDataSourceFeatureDataStore3` at
    `Databases/spatial2.sqlite`, with OGR metadata on;
  - one `FeatureLayer3`;
  - the content types registered as `WktMapComponent` registers them.
  - `EngineBridge` gains add, remove and list calls for overlays,
    keyed by file. Each is made on the GL thread.
  - At startup the store is refreshed and `overlays/` is rescanned, as
    `fullScan` does.
  - The app stops passing `MapConfig.layers`; the G2 harness keeps it.
  - Gate: a CI render step adds a fixture at runtime and checks its
    pixels, relaunches and checks them again, then removes it and
    checks they're gone.
- **b `g4/import-resolvers`.** The Swift port of
  `gov.tak.api.importfiles.ImportResolver`:
  - flags, listeners, copy/move/in-place, destination paths;
  - `ImportResolverCallbackRegistry`;
  - `GetKernelSorters`' order;
  - `ImportFileTask`'s match, trim and prompt;
  - `ImportFilesTask`'s recursive sort.
  - KML is the first format through it, as it is first in 5.5's list.
  - The content handler for vector overlays hands the sorted file to
    G4.1a's store.
  - Gate: tests of 5.5's rules (order, precedence, extension appending,
    no overwrite in a directory sort), and a KML import through the
    whole chain.
- **c `g4/import-manager`.** The app side:
  - 5.5's import-type chooser, reached from File › Import… as the
    Import tool is reached from 5.5's tool menu.
  - Local SD: 5.5's file browser (`ImportManagerFileBrowser`), on
    macOS's open panel. Gallery is G4.7b's, since it needs the JPEG
    resolver.
  - The strategy prompt, asked every time: 5.5 never shows its "remember
    this choice" box.
  - 5.5's notices: started, finished with zoom to file, failed, unknown
    file.
  - The Overlay Manager's File Overlays: show and hide, go to, delete.
  - Gate: a CI pixel gate for a hidden overlay, and the owner's hand
    check.
- **d `g4/remote-import`.** 5.5's KML Network Link and HTTP URL sources:
  - `ImportRemoteFileTask`, `ImportNetworkLinksTask`,
    `KMLNetworkLinkDownloader` and `NetworkLinkRefresh`;
  - the remote-resources list (`RemoteResource`, `AddEditResource`),
    with its refresh intervals.
  - Fetches go only to the URL the user entered, or to a network link
    in a KML the user imported, as 5.5 does. Nothing is fetched behind
    a parser, which #167 guards.
  - Not as 5.5 (owner, 2026-11-30): HTTPS certificates are checked. 5.5
    accepts any certificate here and then sends the saved password.
  - Gate: CI imports a file and a network link from a local fake HTTP
    server and sees one refresh. `make test-gdal-network` still sees no
    other request.

#### G4.2, OGR overlays

- **a `g4/ogr-resolvers`.** The rest of the OGR resolvers, each with its
  content sniffing as 5.5 has it:
  - GPX and GPX route, with `GPXRouteCallback` (as built, it makes no
    route: 5.5's callback never reads the file);
  - SHP and SHPZ;
  - GeoJSON(Z) and GML(Z);
  - KMZ.
  - GDAL to 5.5's set: the GML driver built and allowed, with schema
    downloads and `.gfs` writing off (#168, reopened when G4.2a starts), and FlatGeobuf
    dropped (#156, likewise). Both changes go into `gdal-drivers.txt`
    and `mactak_gdal.cpp`'s allowlist.
  - Gate: a pixel gate per family, and `make test-gdal-network` extended
    to imports.
- **b `g4/geopackage`.** `GeoPackageImportResolver` with
  `GeoPackageImporter`'s own store and import database, shown as 5.5
  shows them. Gate: a pixel gate.
- **c, feature details and editing**, in three PRs (owner, 2026-12-01:
  5.5's side is about 3,900 lines in three features):
  - **c1 `g4/feature-rows`.** File Overlays' rows open onto their folders
    and features (`FeatureSetHierarchyListItem`'s children,
    `FeatureHierarchyListItem`: eye, go to, delete), and the Overlay
    Manager's search finds features (`find`), as 5.5 does (moved here
    from G4.1c, owner 2026-11-30). Gate: a pixel gate for a feature's eye
    and delete across a relaunch, and the owner's hand check.
  - **c2 `g4/feature-details`.** A feature clicked on the map (5.5's
    `FeatureDataStoreDeepMapItemQuery` hit test and its feature menus)
    and its details (`FeaturesDetailsDropdownReceiver`: the Metadata tab's
    HTML, the Details tab). Gate: the owner's hand check.
  - **c3 `g4/feature-edit`.** 5.5's style editor
    (`FeatureEditDropdownReceiver`, `FeatureEditDetailsView`: colour,
    thickness, opacity, icon), opened from the details, a row's edit
    button and Multi-Select's Edit Features (`FeatureEditListUserSelect`),
    written back through the store. Gate: a model test of an edit kept
    across a relaunch, and the owner's hand check.
- **d `g4/drawing-kml-import`.** Added 2026-12-07 (owner): 5.5's
  `DrawingToolsKMLImporter` and `KmlImportListActivity`, KML brought in
  as editable drawing shapes, the second KML path 5.5 offers beside the
  feature overlay. After G4.5d, which gives macTAK its shapes. Gate: a
  KML's polygon, line and point imported as shapes, each kept across a
  relaunch.

#### G4.3, FalconView

**`g4/falconview`:** `ImportDRWResolver` and
`ImportLPTResolver`, with `FalconViewFeatureDataSource` registered
behind the facade. Gate: a pixel gate.

#### G4.4, elevation and tiles

- **a `g4/dted`.** `ImportDTEDResolver` and `ImportDTEDZResolver` with
  `DTEDZCallback`: cells unpacked into `DTED/` and served as G2 serves
  DTED today. Gate: the elevation at a known point after the import.
- **b `g4/mvt`.** `ImportMVTResolver` for `.mvt` and `.mbtiles`, through
  the MVT content source. Changed by what 5.5 does (owner, 2026-12-05):
  5.5 registers no "MVT" provider, so neither resolver matches, and a
  vector `.mbtiles` goes to `ImportLayersResolver` (G4.7a). G4.4b ports
  the resolvers as they are, with no GDAL MVT driver. Gate: the
  resolvers' parse answers as in 5.5 (§G4.4b as built).
- **c `g4/dted-streaming`.** Added 2026-12-07 (owner): 5.5 streams
  elevation by default, so under the G4 rule it belongs here. A port of
  5.5's `ElevationDownloader`: the kernel's shared
  `gov.tak.platform.client.dted.ElevationDownloader` and the app's
  wrapper.
  - On a map move, the level 0 cells under the view that are missing
    locally and that the bundled `remote_elevation_cov` lists (100 cells
    at most, as 5.5 skips a larger view) are fetched from
    `https://<server>/elevation/DTED/<cell>.zip` by 5 workers and
    unzipped into `DTED/`. The file watcher (G4.4a, `AtakDted`) picks
    them up. A cell that failed is tried again after 5 minutes; a cell
    no longer in view is not fetched.
  - 5.5's settings: "Stream Elevation Data" (`prefs_dted_stream`, on by
    default) and "Elevation Server" (`prefs_dted_stream_server`,
    `tak.gov` by default), and the "Elevation Downloader" button that
    downloads whole-hemisphere DTED0 zips from the same server.
  - HTTPS certificates are verified, as for remote import (owner,
    2026-11-30); 5.5's `URLConnection` verifies them too.
  - Gate: a local HTTPS test server serving a fixture cell, never
    `tak.gov`; after a map move over it, the height at a known point
    must be the cell's. Settle #340 first: every streamed cell lands
    through the live pickup that flake is about.
  - Exit run: the 5.5 reference keeps streaming at its default, on, so
    both sides stream alike.
- **d `g4/tiled-terrain`.** Added 2026-12-07 (owner): 5.5's third
  network elevation feature. Ports of `elev/tiles/TiledElevationSources`,
  `TiledElevationImporter` and `contentservices/cdn/
  TiledGeospatialContentMarshal` (terrain), with the engine's
  `StreamingTiles`, `TileClientFactory`, `TileContainerFactory` and
  `TileMatrixElevationSource`. Likely two PRs:
  - **d1, the sources.** A streaming-tiles config (JSON, `"content":
    "terrain"`, MIME `application/vnd.tak-streaming-tiles+terrain`) or
    a local terrain tile container goes in through the Import Manager.
    5.5 keeps them in its `Databases/streamingterrain.db` catalog,
    reattaches them at launch, and caches streamed tiles in
    `terraincache/<name>.sqlite`; 5.5 also sets `elmgr.terrain-cache.dir`
    and a 40 MB `elmgr.terrain-cache.limit`, which macTAK leaves unset
    today (§#334 as built) and takes up here. A config whose content is
    not terrain is refused, as in 5.5.
  - **d2, the Elevation Manager.** 5.5's Overlay Manager entry "Elevation
    Data" opens a `LayersManager` over the elevation sources: visibility,
    their order (`LayerZOrderControl`, which 5.5's
    `ElevationSourcesHandler` reads; macTAK's port has no order to read
    yet, §#334 as built) and selecting an area of a streaming source to
    download for offline use.
    Also 5.5's DTED coverage outlines (`dt2/GLDt2OutlineOverlay`), one
    colour per level, listening to the DTED file watcher (macTAK's
    `AtakDted` already tracks the cells), shown and hidden from the same
    Elevation Data entry.
  - Certificates verified, as in c.
  - Gate: the local HTTPS test server also serves terrain tiles; after
    importing a config pointing at it, the height at a known point must
    be the tiles'. d2: an order change flips which source wins at a
    point where two overlap, and a cell's outline is drawn.
- **e `g4/elevation-use`.** Added 2026-12-07 (owner): 5.5's two settings
  for how elevation is used, on the same screen as streaming.
  - **Force DTED Elevation** (`force_dted_elevation_only`, off by
    default). 5.5 applies it in `ATAKUtilities.getElevation`, so it
    reaches every caller of that and of `getElevationMetadata`, not only
    the three tools its summary names (Point Dropper, Red X, Digital
    Pointer): macTAK's `MapLocator` altitude goes through the same port.
    The Red X and Digital Pointer don't exist in macTAK yet and pick it
    up when built.
  - **Pull Elevation Mode** (`pull_elevation_mode`: `dted`, `best` by
    default, `prompt`), used by the "pull elevation" button of 5.5's
    coordinate entry dialog (`gui/coordinateentry/
    CoordinateEntryCapability`); `prompt` opens `ElevationChooserDialog`,
    one row per source with data at the point. macTAK has no coordinate
    entry dialog (`PointDropper.swift`: "Not yet: long-press coordinate
    entry"), so e builds that dialog first, as 5.5 has it, then the
    setting and the chooser. Likely two PRs: e1 the dialog, e2 the
    elevation settings.
  - Gate: a point placed with Force DTED on takes DTED's height and
    source where 3DEP covers it too; each pull mode fills the altitude
    as 5.5 does.
- **f `g4/elevation-overlays`.** Added 2026-12-07 (owner): 5.5's
  `ElevationOverlaysMapComponent` and its viewshed tool.
  - **f1, slope and heat map.** 5.5's "Terrain Slope Angle" overlay over
    the engine's `TerrainSlopeLayer`, and its heat map over the engine's
    `ElevationHeatmapLayer` (`HeatMapOverlay`, `graphics/GLHeatMap2`),
    wired into the engine host; their Overlay Manager entries, the
    legend (`GradientWidget`) and key (`IsoKeyWidget`) as SwiftUI, and
    5.5's settings for them (`ElevationOverlaysPreferenceFragment`).
  - **f2, the nadir toggle.** `NadirElevationToggle`
    (`elevationRenderOnNadir`, on by default) hides the elevation
    shading while the map looks straight down; 5.5 lists it in the
    Overlay Manager's Map Controls group, which macTAK adds here.
  - **f3, the viewshed renderer.** Moved in from G6 (owner, 2026-12-07;
    #346 closed). 5.5's `elev/graphics/GLHeatMap`, `GLViewShed2`,
    `HeatMapParams`, `SharedDataModel` and `elev/ViewShedLayer2`, about
    1,800 lines, ported to the engine host in Java. The visibility is
    worked out on the CPU, ring by ring outward from the observer, from
    the elevation sources, off the GL thread
    (`GLAsynchronousMapRenderable`), and drawn as a texture over the
    terrain; every class it uses is in the engine jar, and its few
    Android ones (`Color`, `CancellationSignal`, `SystemClock`) have
    plain Java stand-ins. With it, `elev/ViewShedReceiver`'s show,
    line, update and dismiss actions, bridged from Swift: observer
    point or marker, height above it, radius, circular, seen and unseen
    opacity, line samples between two markers.
  - **f4, the viewshed tool.** 5.5's `viewshed/ViewshedDropDownReceiver`
    (about 2,150 lines) as SwiftUI, behaviour as in 5.5: one tool with
    three tabs, Heatmap, Viewshed and Contour Lines; the viewshed list;
    `ViewshedPointSelector` over the map click handling the Point
    Dropper uses; marker details' "Show Viewshed". 5.5's link from the
    route elevation profile comes with G4.4g (g4).
  - **f5, contour lines.** `viewshed/ContourLinesOverlay`, behind the
    tool's Contour Lines tab: lines built from the elevation with GDAL's
    `ContourGenerate`, drawn as polylines in their own group. First
    step: confirm the bundled GDAL keeps the contour code; a local
    bundle (2026-12-07) exports `GDALContourGenerate` and the JNI
    binding, so check the CI dist the same way.
  - Gates: a pixel gate per overlay; for viewshed, an observer behind a
    known ridge in the 3DEP fixture, where a point beyond the ridge must
    come out unseen and one in the open in front of it seen. Each
    overlay is held to the 16.7 ms p95 frame gate on ANGLE (trap #77's
    stack): the slope and heat map shade the terrain on the GPU every
    frame; viewshed computes off the GL thread and draws a texture.
- **g `g4/route-elevation`.** Added 2026-12-07 (owner): 5.5's route
  elevation profile, `routes/elevation` (about 4,100 lines; the
  services and model about 1,200, the rest Android UI over
  achartengine). After G4.4f, as g4 needs its viewshed renderer.
  - **g1, the profile data.** `RouteElevationService`,
    `AnalyticsElevationService` and the model (`RouteData`,
    `SegmentData`, `ControlPointData`, `UnitConverter`) ported to Swift
    in `MacTAKComms`: 5.5's step, a point every 30 ft and at most 1,000
    (`computeRelativeFrequency`); heights from one bulk
    `ElevationManager.getElevation` query, through a new bridge call
    (the bridge only asks one point at a time today); processing off the
    main thread and cancellable, as `ProcessRouteThread`; the
    `elevProfileInterpolateAlt` setting.
  - **g2, the screen.** "Elevation Profile" in Route Details, as 5.5's
    `RoutePlannerView` button; the chart, in Swift Charts (part of
    macOS, so no new dependency), distance against height with the
    checkpoints marked; the seeker bar; the totals panel (Total Dist.,
    Max Alt., Min Alt., Gain, Loss, Max Slope); units and MSL/HAE from
    `alt_unit_pref`, `alt_display_pref`, `rab_rng_units_pref`.
  - **g3, seeker and self.** `SeekerMarker` on the map as the seeker
    moves, with its MGRS, MSL and gain/slope readout and
    `elevProfileCenterOnSeeker`; self on the profile as `SelfPresenter`
    does it, recomputed every 2 s or after 10 m.
  - **g4, viewshed and line of sight.** The analysis panel's viewshed
    from the seeker (height above path, radius, circular, seen and
    unseen intensity, adjust together) over G4.4f's renderer, and the
    chart's line of sight (`elevation_chart_lineofsight_visible`).
  - Gates: a route across the 3DEP fixture, where each sampled height
    equals the elevation at that point and the totals match values
    worked out from the same samples; moving the seeker puts its marker
    on the matching route point; a viewshed from the seeker matches one
    placed on that point directly.

#### G4.5, CoT and mission packages

- **a `g4/cot-files`.** `ImportCotResolver` with `CotCallback`: the
  event goes through the Swift CoT model and the G3 importers, as if
  received. Gate: a file's marker on the map (CI).
- **b `g4/mission-package-import`.** `ImportMissionPackageResolver` (v1
  with no manifest, v2 with `MANIFEST/manifest.xml`) and 5.5's
  extractor; each entry goes through the resolvers. Gate: the fixture
  package's contents all land. Changed by what 5.5 does (owner,
  2026-12-05; §G4.5b as built):
  - the Data Packages list (`MissionPackageMapOverlay`) moves to c, with
    the tool that builds packages;
  - prefs and certificates inside a package move to G4.7c: 5.5 handles
    them with `ImportPrefResolver` and `ImportCertResolver`, and G3.2b's
    `DataPackage.swift` becomes their handler there.
- **c `g4/mission-package-export`.** 5.5's data-package export of
  chosen items and files, with a manifest, and the Data Packages list
  (`MissionPackageMapOverlay`) of the packages imported and built.
  Gate: export → import round trip in CI. Split in three PRs (owner,
  2026-12-06):
  - **c1 `g4/mission-package-builder`:** `MissionPackageBuilder`,
    `CompressionTask` and the package model (`MissionPackageListGroup`,
    `MissionPackageManifestAdapter`, `getUiPackages`); the round trip
    gate (§G4.5c1 as built);
  - **c2 `g4/data-packages-list`:** the Data Packages list in the
    Overlay Manager: create, add items (File Select, and the Overlay
    Manager's Multi-Select), save, delete (leave or remove contents),
    extract or remove an item, the edit and new-package name dialogs
    (`MissionPackageExportMarshal`'s flow, which G4.8's export reuses);
  - **c3 `g4/map-select-tool`:** `MapItemSelectTool`, adding items by
    clicking them on the map.

  Moved to G5 (owner, 2026-12-06): a package's Send, the server
  download (`MissionPackageQueryResultView`) and the transfer log
  (`FileTransferLogView`). The lasso came back to G4 as G4.5e (owner,
  2026-12-07), once shapes were planned.
- **d `g4/drawing-shapes`.** Added 2026-12-07 (owner): shapes received
  by CoT, from CoT files, data packages and the network, drawn on the
  map as 5.5 draws them. Today they import as list entries with no shape.
  5.5's `drawing` importers (`DrawingShapeImporter`,
  `DrawingCircleImporter`, `DrawingEllipseImporter`, `RectangleImporter`,
  `MultiPolylineImporter`, `EditablePolylineImporter`) and its map items
  (`DrawingShape`, `DrawingCircle`, `DrawingEllipse`, `DrawingRectangle`,
  `GenericPoint`) for `u-d-f`, `u-d-f-m`, `u-d-c-c`, `u-d-c-e`, `u-d-r`
  and `u-d-p`, kept by the StateSaver, with their details views read-only
  (`CircleDetailsView`, `RectangleDetailsView`, `ShapeDetailsView` and
  the rest; editing is G4.17). Gate: each shape type's pixels from a CoT
  file, and a CoT round trip.
- **e `g4/lasso`.** Back from G5 (owner, 2026-12-07): 5.5's lasso
  (`LassoSelectionReceiver`, `LassoSelectionDialog`,
  `LassoContentProvider`) over `RegionShapeTool`, picking or removing a
  package's items by an area drawn on the map. After G4.17. Gate: the
  items inside a drawn area added to a package, and the ones outside
  left out.

#### G4.6, user icon sets

**`g4/icon-sets`:** `ImportUserIconSetResolver`,
`UserIconSetCallback` and a Swift port of `UserIconDatabase`, with 5.5's
five default sets bundled and offered in the Point Dropper (G3.9b).
Gate: an icon-set point's pixels (CI).

#### G4.7, the rest of 5.5's resolvers

Each resolver is ported with its matching rules and destination, in
`GetKernelSorters`' order:

- **a `g4/imagery-import`.** Imagery:
  - `ImportLayersResolver` into the raster store, as G2's basemaps use
    it, vector MBTiles included: 5.5 draws those with takkernel's
    `GLVectorTiles` and its OMT and RBT styles (§G4.4b as built). Its
    pixel gate covers G4.4b's `mvt-line.mbtiles`;
  - `ImportGRGResolver`, with 5.5's GRG overlay (added 2026-12-07,
    owner): `GRGMapComponent`, `GRGMapOverlay`'s list in the Overlay
    Manager, the image overlay outlines (`ImageOverlay`,
    `GLImageOverlay`), `GRGDeepMapItemQuery` for clicks, and MCIA GRGs
    (`MCIA_GRG`, `MCIAGRGMapOverlay`);
  - `ImportTilesetResolver` into `layers/`;
  - `ImportKMZPackageResolver`, for KMZs holding more than one kind of
    data.
  - Gate: an imagery pixel gate.
- **b `g4/images-video`.** Images and video:
  - `ImportJPEGResolver`: a point dropped at the EXIF location, with
    the image attached, as 5.5 does it;
  - the Import Manager's Gallery source, from the Photos library or the
    pictures folder;
  - `ImportVideoResolver` into `tools/videos`. Playback is G6's video
    rung.
  - Gate: a JPEG's point on the map (CI).
- **c `g4/misc-resolvers`.** The rest:
  - `ImportTXTResolver` with its signatures;
  - `ImportAlternateContactResolver` (contact CSV);
  - `ImportSQLiteResolver` for ATAK's own databases;
  - `ImportJSONPrefResolver`, `ImportPrefResolver` and
    `ImportCertResolver`, sharing G3.2b's handling, which `DataPackage.swift`
    becomes; they also take the prefs and certificates inside a data
    package (G4.5b);
  - `ImportSupportInfoResolver`.
  - Gate: a test per resolver.
- **d `g4/apk-infz`.** `ImportAPKResolver` and `ImportINFZResolver`
  install Android plugins and sync plugin repositories. Neither can
  work on macOS, which is the plugin divergence on the roadmap (G6,
  item 6).
  - Both are ported so that such files match and aren't mis-sorted as
    zips or mission packages.
  - Each tells the user the file is an Android plugin, which macTAK
    can't install.
  - Gate: a test that each file matches only its own resolver.

#### G4.8, export

- **`g4/export`:** 5.5's `ExporterManager`, `ExportMarshal` and the
  export dialog, reached from the Overlay Manager's multi-select
  Export, which G3.11 left out.
  - Exporters: `KMLExportMarshal`, `KMZExportMarshal`,
    `SHPExportMarshal` and `GPXExportMarshal` (over `OGRExportMarshal`),
    plus `MissionPackageExportMarshal`, which shares G4.5c's builder.
  - Gate: an export → import round trip per format (CI).
- **b `g4/export-media`.** Added 2026-12-07 (owner): the two exporters
  5.5 registers outside `WktMapComponent`, `AttachmentExportMarshal`
  ("Media", `CoTInfoMapComponent`) and `VideoExportMarshal` ("Video",
  `VideoMapComponent`, over G4.7b's video aliases). Gate: an exported
  attachment and video alias found in the result.
- **c `g4/tile-capture`.** Added 2026-12-07 (owner): 5.5's
  `tilecapture` (about 3,000 lines): `TileCapture` and its task over the
  tile readers (GDAL, mobile, native, mosaic, multi-layer), and
  `ImageryCaptureDialog` with its post-processing of imagery and map
  items for a drawn area. Gate: a captured area's pixels against the
  source imagery's.
- **d `g4/image-capture`.** Added 2026-12-07 (owner): 5.5's
  `imagecapture` (about 3,800 lines): `ImageDialog`, `CapturePP` and the
  offscreen capture service, a drawn map area captured as an image,
  with `GridTool`'s optional grid and labels, saved as an image or a
  GRG. Gate: a captured image's pixels against the map's.
- **e `g4/ftp-upload`.** Added 2026-12-07 (owner): 5.5's `ftp` (about
  1,000 lines): `FtpUploader` and its store-file operation, files and
  data packages sent to an FTP or FTPS server. FTPS certificates are
  checked, as for remote import. Gate: an upload to a local FTPS test
  server.

#### G4.9, Map Layers

Added 2026-12-07 (owner). 5.5's `layers` (about 15,000 lines). macTAK's
basemaps come only from the launch config today, and G4.7a's imported
imagery needs 5.5's chooser.

- **a `g4/map-layers`.** `LayersManager`, `LayersManagerView` and the
  Mobile, Native and Favorites lists (`MobileLayerSelectionAdapter`,
  `NativeLayerSelectionAdapter`, `favorites`), `LayerZOrderControl`,
  the scanners that find imagery (`ScanLayersService`, `ImageryScanner`),
  transparency, outlines (`GLLayerOutlinesLayer`) and zoom to layer, as
  SwiftUI over the facade.
- **b `g4/online-layers`.** Online sources: 5.5's mobile source files
  and `OnlineLayersManagerView`, WMS and WMTS servers
  (`WMSPreferenceFragment`, `ExternalLayerDataImporter`), and Download
  and Cache (`OnlineLayersDownloadManager`, `LayerDownloader`,
  `wms/DownloadAndCacheService`) with `RegionShapeTool`'s area. HTTPS
  certificates are checked, as for remote import.
- **c `g4/map-controls`.** The whole `MapControlsOverlay` group:
  illumination (`IlluminationDialog`), imagery transparency and
  scaling, feature center labels, lollipops, legacy altitude rendering,
  stars, and G4.4f's nadir toggle (which lands first, if G4.4f does).
- **d `g4/grid-lines`.** Added 2026-12-07 (owner, from #347): 5.5's
  `gridlines` (about 2,500 lines), its own "Grid Lines" overlay, not
  part of the Map Controls group: `GridLinesOverlay` and
  `GLGridLinesOverlay`, the MGRS zones and grid tiles (`GLZonesOverlay`,
  `GLZoneRegion`, `GLGridTile`), the lat/long zones
  (`GLLatLngZoneOverlay`), its Overlay Manager entry and visibility, and
  `GridLinesPreferenceFragment`'s settings. Drawn in the engine host.
- Gates: a chosen layer's pixels; an online source served by a local
  test server; an area downloaded, then drawn with the server stopped;
  the grid's pixels at a known view, within the 16.7 ms p95 frame gate.

#### G4.10, 3D models and WFS

Added 2026-12-07 (owner). Both are importers 5.5's app adds itself
(`addImporterClass`), outside `GetKernelSorters`' list.

- **a `g4/models`.** `model` (about 8,200 lines): `ModelImporter`,
  `ModelMarshal`, `ModelContentHandler` and `ModelContentResolver`, the
  Overlay Manager's Models entries and `ModelDetailsDropdownReceiver`,
  drawn by the engine's model layer (in macTAK's build, unused so far).
  5.5's detailed viewer (`viewer/`) is Android GL; ported as SceneKit
  only if the engine's layer can't show it.
- **b `g4/streaming-mesh`.** `StreamingMeshServiceImportUtil` and
  `Cesium3DTilesServiceQuery`: streaming mesh services (Cesium 3D Tiles)
  imported from their config.
- **c `g4/wfs`.** `wfs` (about 870 lines): `WFSImporter`, `WFSMarshal`
  and `WFSManager`, a WFS config into a feature layer.
- Gates: a model's pixels; a 3D Tiles set and a WFS layer, each served
  by a local test server.

#### G4.11, route tools

Added 2026-12-07 (owner): the "route tools" G4's roadmap entry names,
and what G3.10 left out.

- **a `g4/route-navigation`.** `RouteNavigator`,
  `RouteNavigatorEngine` and `RouteNavigationManager` (about 2,800
  lines), `NavigationInstrumentPanel` (about 1,100), and `routes/nav`
  (about 2,500): cues and their expansion, feedback, zoom and scene
  services, objective pairing, reroute. Driven by self (G3.4b). Likely
  two PRs, the engine and the panel.
- **b `g4/route-planners`.** `RoutePlannerManager`,
  `RoutePlannerInterface2` and `ManualRoutePlannerInterface2`, the
  options view, and route-around regions (`routes/routearound`, about
  1,000 lines). 5.5 registers no planner itself; plugins do, so this
  ports the framework and its UI.
- **c `g4/route-extras`.** Routes embedded in markers (`_route`,
  `MarkerIncludedRouteDetailHandler`), draw mode, dragging a whole line,
  and dimming the other routes while one is edited.
- Gates: a scripted self moving along a route reaches each checkpoint
  with 5.5's cues; a route-around region's area in a test planner's
  request; an embedded route's round trip through CoT.
- 5.5's `navigation` package is the nav buttons and tool loadouts, not
  route navigation; it isn't part of G4.11.

#### G4.12, rubbersheeting

Added 2026-12-07 (owner). 5.5's `rubbersheet` (about 7,600 lines),
after G4.10, whose model loading it uses.

- **a `g4/rubbersheet`.** `RubberSheetManager`, `RubberImage` and
  `RubberModel` with their GL renderers, the edit tools
  (`RubberSheetEditTool`, `RubberModelEditTool`), the Overlay Manager
  entry with its Import button, the image and model drop-downs, and
  export (`ExportGRGTask`, `ExportOBJTask`). Likely two PRs, images
  then models.
- **b `g4/vehicles`.** Added 2026-12-07 (owner): 5.5's `vehicle`
  (about 7,300 lines): `VehicleShape` outlines and `VehicleModel`
  models placed on the map, `VehicleRotationTool` and
  `VehicleModelEditTool` (over `RubberModelEditTool`), the details view,
  `VehicleModelDetailHandler` for CoT, and the vehicle palette G3.9 left
  out.
- Gates: a fitted image's pixels; a GRG export → import round trip; a
  placed vehicle's pixels and its CoT round trip.

#### G4.13, track history

Added 2026-12-07 (owner). 5.5's `track` (about 12,800 lines).

- **a `g4/breadcrumbs`.** `BreadcrumbReceiver`, `CrumbDatabase` and
  `TrackPolyline`: self's track recorded by default
  (`toggle_log_tracks`), `track_infinite`, `track_prefix`.
- **b `g4/track-history`.** `TrackHistoryDropDown` and its views: the
  list, search and details, tracks drawn on the map.
- **c `g4/track-export`.** `ExportTrackHistoryTask` and
  `TrackExportDialog`: KML, KMZ, GPX and CSV.
- **d `g4/server-tracks`.** `QueryUserTracksOperation` and
  `PostUserTracksOperation` against a TAK Server, certificates checked.
- Gates: a recorded track's points; an export → import round trip; a
  server's track history from a local test server.

#### G4.14, marker attachments

Added 2026-12-07 (owner). 5.5's `attachment` (about 3,300 lines), and
from `image` only what attachments need (owner): G4.8b's media exporter
comes after it.

- **a `g4/attachments`.** `AttachFileTask`, `AttachmentBroadcastReceiver`
  and `AttachmentMapOverlay`: files and photos attached to a marker,
  kept in 5.5's attachments folder by uid, listed in the Overlay
  Manager; the badges (`AttachmentBillboardLayer`); sending them
  (`DeleteAfterSendCallback`).
- **b `g4/attachment-viewer`.** From `image`: `ImageGalleryReceiver`
  with its file adapter (`ImageGalleryBaseAdapter`,
  `ImageGalleryFileAdapter`), `ImageDropDownReceiver` and
  `ImageDetailsView` for one image, and `ExifHelper` for its metadata,
  as SwiftUI. Image markup (`ImageEditReceiver`, `quickpic`), NITF,
  360° images and the rest of `image` stay in G6's long tail.
- Gates: an attachment kept with its marker across a relaunch; its
  badge's pixels; a sent attachment received by a second client.

#### G4.15, the TAK.gov link

Added 2026-12-07 (owner). 5.5's `eud` (about 1,900 lines), after G4.4d
and G4.9, which it feeds.

- **`g4/takgov-link`.** `EudRegistrationWorkflow` and
  `EudApiWorkflowUI`: the OAuth device sign-in, its tokens kept in the
  Keychain where 5.5 uses encrypted preferences
  (`EncryptedPreferencesOAuthDataStore`); `EudApiClient`'s map source
  sync, imagery into Map Layers and terrain into tiled terrain, synced
  sources removed when tak.gov drops them; the preference screen.
- Left out: `EudApiProductProvider`'s products and plugin updates,
  which are Android packages (as G4.7d).
- Gate: sign-in and sync against a local test server standing in for
  tak.gov; never tak.gov itself in CI.

#### G4.16, hashtags

Added 2026-12-07 (owner). 5.5's `hashtags` (about 3,400 lines).

- **a `g4/hashtags`.** `HashtagManager` and its content types, tags
  parsed from remarks (`RemarksLayout`, `HashtagEditText`,
  `HashtagDialog`), sticky hashtags, attachments' tags
  (`AttachmentHashtagListener`, after G4.14).
- **b `g4/hashtag-overlay`.** The Hashtags overlay in the Overlay
  Manager, `HashtagSearch` and sort modes, delete by tag; and a data
  package's remarks tags copied onto each item on import, the gap G4.5b
  noted.
- Gates: a tagged marker found by its tag; an imported package's items
  carrying its tags.

#### G4.17, drawing tools

Added 2026-12-07 (owner). The rest of 5.5's `drawing` (about 17,300
lines with G4.5d's part) and `editableShapes` (about 6,300), after
G4.5d. Best built before G4.8's exports, which carry shapes.

- **a `g4/drawing-toolbar`.** `DrawingToolsToolbar` and
  `DrawingPreferences`; the creation tools (`ShapeCreationTool`,
  `CircleCreationTool`, `DrawingEllipseCreationTool`,
  `DrawingRectangleCreationTool`) and freehand
  (`TelestrationTool`).
- **b `g4/shape-edit`.** The edit tools (`ShapeEditTool`,
  `DrawingCircleEditTool`, `DrawingEllipseEditTool`,
  `DrawingRectangleEditTool`) over `editableShapes`' handles, and the
  details views made editable (name, colour, fill, line style, centre,
  radii, labels).
- **c `g4/tactical-graphics`.** `drawing/milsym`: tactical graphics and
  markers drawn with the 2525 renderer G3.9 uses, their palette and
  details. Range and bearing details (`ShapeMsdDetailHandler`).
- **d `g4/bpha`.** 5.5's `bpha`: the Battle Position Holding Area
  rectangle and its grid.
- Gates: a drawn shape's pixels and its CoT; an edit kept across a
  relaunch; a tactical graphic's pixels.

#### The exit

- **a `g4/exit-fixtures`.** One file per resolver, plus a mission
  package that holds one of each (§Fixtures), checked in with
  their licences. From G4.9–G4.13: an imagery source file, a 3D model,
  a WFS config, a rubbersheet image and a recorded track; from
  G4.14–G4.16, a marker with an attachment and a tagged marker; a CoT
  file with each shape type and a KML imported as shapes.
- **b `g4/exit-reference`.** ATAK-CIV 5.5.1.10 built from the pin. The
  owner adds an Android emulator to VMPal (File › Add Phone or Tablet…,
  which only the owner can do). A script installs ATAK there with
  `vmpal_device`, imports each fixture through 5.5's own Import
  Manager, and records what 5.5 shows: the overlays, the items and the
  elevation at set points.
- **c `g4/exit-run`.** `make g4-exit`, scripted with the app's
  `--exit-script` as G3's was. It imports the same fixtures into macTAK
  from a clean start and checks the result against b's record.
- The same run, over the fixtures built so far, is the checkpoint in
  the build order (step 6).
- Then a docs PR closes G4.

### Fixtures

5.5 supports DRW, LPT and MVT but has no tests or sample files for them,
and DRW/LPT are Access databases that mdbtools can read but not write.
macTAK still gates them in each PR (owner, 2026-11-29), so it needs one
real file of each:

- **DRW and LPT:** public samples with a known licence, found in
  G4.3's PR. The owner picks among them before any is checked in. None
  turned up (GitHub, Peregrine, Falconvert and Excel2FV hold none), so
  macTAK writes its own with Jackcess (owner, 2026-12-02; §G4.3 as built).
- **MVT:** `mvt-line.mbtiles`, `overlay-line.geojson`'s line as vector
  tiles, written by GDAL's MBTiles driver (`mvt/make-mvt.sh`), in G4.4b's
  PR.
- **CoT:** `cot-marker.cot`, a marker event written by hand, in G4.5a's
  PR.
- **Data packages:** `mission-package.zip` (a v2 package with a
  manifest) and `plain-package.zip` (a zip without one), written by
  `mission-package/make-mission-package.sh`, in G4.5b's PR.

The exit's fixture set (§The exit, a) reuses these.

### Not in G4

- Video playback (G6's video rung): G4 only sorts video files.
- Installing Android plugins (the roadmap's plugin divergence): G4.7d
  matches APK and INFZ files and says why they can't be installed.

### Sources at the pin

- `takkernel/shared/src/main/java/gov/tak/api/importfiles/*.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/task/{ImportFilesTask,ImportFileTask}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/callbacks/*.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/ui/ImportManagerView.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importexport/ImportExportMapComponent.java`
- `atak/ATAK/app/src/main/java/com/atakmap/spatial/wkt/WktMapComponent.java`
- `atak/ATAK/app/src/main/java/com/atakmap/spatial/file/*SpatialDb.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/gpkg/{GeopackageMapComponent,GeoPackageImporter}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/icons/UserIconDatabase.java`
- `atak/ATAK/app/src/main/assets/iconsets/`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/sort/*Resolver.java` (the not-yet-ported legacy resolvers)
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/{http,resource}/*.java`, `importfiles/task/{ImportRemoteFileTask,ImportNetworkLinksTask,NetworkLinkRefresh}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/features/{FeaturesDetailsDropdownReceiver,FeatureEditDropdownReceiver,FeatureEditListUserSelect}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importexport/{ExporterManager,ExportMarshal,ExportDialog}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/spatial/file/export/*.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/missionpackage/export/MissionPackageExportMarshal.java`

## G4.1a as built (`g4/overlay-store`)

**The engine half** (`dev/g2/render/src/mactak/render/OverlayStore.java`)
opens 5.5's store as `WktMapComponent.refreshPersistedComponents` does:

- it makes `overlays/` and deletes the old `Databases/spatial.sqlite`;
- it opens one `PersistentDataSourceFeatureDataStore3` at
  `Databases/spatial2.sqlite`, with `OgrFeatureDataSource.metadataEnabled`
  on;
- it wraps the store in one `FeatureLayer3` named "Spatial Database".
  5.5 passes the store to the `FeatureDataStore2` constructor, which is
  deprecated now; macTAK passes it adapted to `FeatureDataStore4`, as
  `LayerStore` does.

The feature providers are registered as 5.5's
`AtakMapView.registerServiceProviders` registers them: FalconView at
priority 2, then OGR at 1. `LayerStore.registerProviders` does it once
per process, for both stores.

`MapConfig.atakDir` names the app's ATAK directory. `WindowApp` opens the
store under it before the marker layer, so overlays draw over the
basemaps and under the map items. `EngineBridge` gains three calls:

- `addOverlay(path, hint)`: `SpatialDbContentSource.processFile`, which
  updates a file the store has and adds one it lacks with the source's
  provider hint;
- `removeOverlay(path)`: `deleteData`;
- `overlays()`: each file in the store and its first feature set's
  type, or null before the store opens.

Adds and removes hold the store's modify lock, as `WktImporter` does.
They run on a worker thread (`mactak-overlays`), not the GL thread: the
plan said the GL thread, but 5.5 parses on `WktMapInitThread` and the
scanner's pool, and a parse can take seconds. The layer picks up the
change through the store's content-changed listener.

**The app half** (`app/Sources/MacTAKComms/Spatial`) is Swift:

- `SpatialDbContentSource` ports `processAccept` and `getProviderHint`
  for `WktMapComponent`'s eight sources: KML/KMZ, SHP, GPX, GML,
  GeoJSON, LPT, DRW and MVT.
  - They are kept in the order 5.5's scan visits them. That is the
    iteration order of its `HashMap` keyed by type (lpt, GML, drw, shp,
    MVT, kml, GeoJSON, GPX), which decides which source sees a `.zip`
    first.
  - A `.zip` belongs to SHP, GML or GeoJSON only when one of its
    entries ends in that source's extension (`containsShpFile` and its
    twins). It is read with G3.2b's `ZipArchive`, which refuses zip64
    and encrypted archives where Java's `ZipFile` would read them.
- `OverlaysScanner.fullScan` is `WktMapComponent.refresh` followed by
  `OverlaysScanner.scan`:
  - stored files that are gone from disk are dropped;
  - `overlays/` is walked, and each accepted file that the store lacks
    is parsed;
  - only the sources that recursed into a directory look inside it.

  5.5 lists a directory in the file system's order; macTAK sorts by
  name, so a scan is repeatable. Children are named under the parent's
  own path, as `File.listFiles` names them, so the paths match the
  store's (a `/var` → `/private/var` mismatch the tests caught).
- `FileOverlays` runs the scan once the engine's store is open. The plan
  is made off the main thread, and the engine calls are made on it.
  `EngineHost` drives it from its status poll.

**The ATAK directory** is `Application Support/macTAK`. A
`--settings-suite` copy uses `Application Support/macTAK/suites/<suite>`.

**The app stops passing `MapConfig.layers`.** `launch.json` and
`bundle.sh` lose `layers` and `--layer`, so the bundled app no longer
opens on the San Francisco landmarks fixture. Its overlays are what sit
in `overlays/` and the store, as in 5.5. The G2 harness (`run.sh`,
`mactak-shell`) keeps `--layer`.

**Gate:** `dev/g4/test/overlay-store.sh`, a CI render step. It runs
three launches on one ATAK directory:

1. a red KML line (`dev/g4/fixtures/overlay-line.kml`) is added after
   the first frame, and its pixels appear;
2. after a relaunch the store still draws it; it is removed, and its
   pixels go;
3. after another relaunch it stays gone, and the store is empty.

The shown check must fail on an empty store, and the removed check must
fail when the file removed isn't the one in the store.
`FileOverlaysTests` covers 5.5's accept rules, provider hints, zip
sniffing, scan order, the refresh, and the one scan per launch.

**Still to come in later G4 PRs:**

- the zipped providers 5.5 registers in `initComponents` (`shp-zipped`
  and `gml-zipped`) came with G4.2a. 5.5 never registers
  `geojson-zipped`, so a zipped GeoJSON in `overlays/` doesn't parse
  there either, and macTAK keeps that;
- FalconView's and MVT's icons, which are Android resources, come with
  G4.3 (done) and G4.4b;
- the content resolvers, the Overlay Manager groups and the parse-error
  notices (stderr for now) come with G4.1c;
- the importers come with G4.1b;
- the feature details and edit receivers come with G4.2c2 and c3;
- the exporters come with G4.8.

**Dev Mac:** Homebrew had replaced `openssl@3` with `openssl@4`, and the
engine natives link `openssl@3`. It was reinstalled beside it
(2026-11-30).

## G4.1b as built (`g4/import-resolvers`)

The Swift port of 5.5's import pipeline, in `app/Sources/MacTAKComms/ImportFiles`:

- **`ImportResolver`** (`gov.tak.api.importfiles.ImportResolver`): the
  sort flags, the four listener kinds, `match`, `filterFoundResolvers`,
  `beginImport`, `destinationPath` and `onFileSorted`. As 5.5 has them:
  - `IMPORT_COPY` beats `IMPORT_MOVE`, which beats `IMPORT_INPLACE`; with
    none of them, and always for a directory, the file is used in place;
  - a failed move falls back to a copy, and a copy or move replaces a
    file already at the destination;
  - the extension is appended case-sensitively, so `A.KML` goes to
    `A.KML.kml`.

  `fileSorted` is the resolver's own rather than a `ThreadLocal`. Every
  task gets a fresh list, as in 5.5, so no two threads sort with one
  resolver.
- **`ImportKMLResolver`**: `.kml`, then `<kml` or a namespaced `<…:kml`
  in the first 2048 characters, sorted into `overlays/` as content type
  `KML`.
- **`ImportResolverCallbackRegistry`**: callbacks per resolver class,
  subclasses included, and import listeners for every resolver, those
  already registered too. 5.5's six callbacks come with their resolvers'
  PRs. 5.5's registry is a singleton; the app owns one here.
- **`ImporterManager` and `Importer`**: importers by content type, and
  the first that takes a MIME type. The app owns one, on the main actor.
- **`ImportResolvers`**, the resolver half of `ImportExportMapComponent`:
  - `kernelSorters()` is `GetKernelSorters`. It holds the ported
    resolvers in 5.5's order, followed by the dynamically registered ones
    (`addImporterClass`, which GeoPackage will use). `kernelOrder` spells
    out 5.5's full order, so each later PR can drop its resolver into
    place, and a test checks that the ported ones keep it.
  - `initImportResolver` attaches `ImportReceiver` and the registry. The
    receiver hands a sorted file to the importer for its content and MIME
    type, on the main actor where 5.5 uses its `ImportParserThread` pool.
- **`ImportFileTask`** (one file):
  - match, then each matching resolver may trim the set;
  - the user's pick when `FlagPromptOnMultipleMatch` is set, from the set
    deduplicated by displayable name, with the pick going first;
  - with a different file at the destination: `FlagSkipDeleteOnMD5Match`
    drops an unchanged one, and `FlagPromptOverwrite` asks first;
  - the task flags become sort flags as 5.5 maps them;
  - errors use 5.5's wording ("Did not import unsupported file: %s", and
    so on).

  The prompts are callbacks; their dialogs are G4.1c's.
- **`ImportFilesTask`** (a directory), as 5.5 runs it at start-up over
  its cache's `atakdata`:
  - each file is imported in place, recursively;
  - a file whose destination an earlier file in the same run took is
    left alone;
  - directories left empty are deleted;
  - each resolver that sorted something then finalises.

  macTAK's `atakdata` is `Caches/macTAK/atakdata`, or
  `Caches/macTAK/suites/<suite>/atakdata`. The app runs the task once
  G4.1a's launch scan is done, because the importers need the store
  open.

**The overlays' importers.** `FileOverlays` now registers each content
source's two importers, one by type and one by content type, as
`WktMapComponent`'s `ContentSource` does. Each content source gains its
MIME types. `importData` is `SpatialDbContentSource.importData`: a file
the store already has is dropped, then parsed again.

The engine parses off the main thread, so "success" here only means the
parse is queued. The parse's outcome, and with it 5.5's "Finished/Failed
Import" notices, zoom to file and hide file, comes with G4.1c, as do
`ImportFileSortedListener`, `NotifyingImportListener`, `IMPORT_COMPLETE`
and the Overlay Manager refresh.

**Gate:** `ImportResolverTests` (15 tests). They cover 5.5's rules:

- flag precedence, replacement at the destination, directories used in
  place, case-sensitive extension appending;
- the KML content probe;
- `GetKernelSorters`' order, with dynamic resolvers after the built-ins;
- the registry;
- `ImportFileTask`: unsupported and missing files, MD5 skip, refused
  overwrite, the deduplicated pick and the trim;
- `ImportFilesTask`: in place, and never twice to one destination.

One test imports a KML through the whole chain to the store's `addOverlay`
with the `ogr` hint, first moved and then copied over a stored copy, which
is dropped and parsed again. On the dev Mac, a KML left in a throwaway
suite's `atakdata` was sorted at start-up and parsed into the real store
(2026-11-30).

## G4.1c as built (`g4/import-manager`)

The Import Manager and the Overlay Manager's File Overlays, read from
5.5's `ImportManagerView`, `ImportFileTask`, `SpatialDbContentSource`,
`FeatureDataStoreMapOverlay`, `FeatureDataStoreHierarchyListItem`,
`FeatureSetHierarchyListItem`, the content handlers and the two import
listeners.

**The engine** (`OverlayStore`, `WindowApp`, `EngineBridge`):

- `importOverlay` is `SpatialDbContentSource.importData` under the modify
  lock. A file the store has keeps its visibility: hidden before, hidden
  after. `HIDE_FILE` hides the new features.
- `setOverlayVisible` shows or hides one root folder of a file, or the
  whole file, by its feature sets.
- `overlayRoots` gives the File Overlays rows, one per root folder of each
  file. As `rescanRoots` and `FeatureDataStorePathUtils.processPath` build
  them, a root is the first folder of the feature sets' names. Each row
  has:
  - whether it shows: a one-set folder's flag, else any feature shown;
  - `FeatureSetHierarchyListItem`'s child and descendant counts;
  - the file's bounds, which GoTo fits;
  - whether a feature meets the field of view's box
    (`buildQueryParams2`).
- `overlayResults` hands the app what the worker has done: parses
  (launch-scan adds and imports), removes and visibility changes.

**The app:**

- **The Import Manager** (`ImportManager.swift`), at File › Import….
  - "Select Import Type" offers Local File and Choose App…. Gallery comes
    with G4.7b, KML Link and HTTP URL with G4.1d.
  - Choose App… is Android's other file pickers; here, the open panel
    with any file. As 5.5's `onReceive` runs it, the file isn't asked a
    strategy, so it is moved, and isn't zoomed to. 5.5 reads only the
    result's single URI, which Android leaves empty when several files are
    picked, so a pick of several imports nothing.
  - Local File is 5.5's Local SD, renamed because a Mac has no SD card
    (owner, 2026-11-30). It is the open panel: "Select Files to
    Import", files and folders, several at once. It shows 5.5's static extension list; the
    video and imagery suffixes 5.5 adds come with G4.7. It starts in
    `defaultDirectory`, else `lastDirectory`, which each import keeps.
  - Then "Suggested Import Strategy": Copy, Move or Use In Place.
  - Each file runs as an `ImportFileTask` with 5.5's flags. Its prompts
    are 5.5's ("Select Desired Import Method for %s", "Overwrite Existing
    Import?" / "Overwrite: %s?"). Failures collect in one "Import
    Cancelled" alert, a line each.
- **Notices** (`ImportNotices.swift`): `NotificationUtil` as macOS
  notifications.
  - `importData` posts "Starting Import: %s"; the same notice becomes
    "Finished Import: %s" or "Failed Import: %s". A click on "Finished"
    goes to the file (`ZOOM_TO_FILE_ACTION`).
  - Every failed parse, the launch scan's too, posts "Error processing
    file: %s".
  - `NotifyingImportListener` posts "Finished Import: <original name>"
    with `SHOW_NOTIFICATIONS`, so an Import Manager import shows two
    "Finished" notices, as on 5.5.
  - macOS notifications have no colours, and need the app bundle: under
    `swift run` a notice goes to the log.
- **Zoom:** `ZOOM_TO_FILE` fits the file's bounds after a successful
  parse. `ImportFileSortedListener` goes to a sorted file the store
  already has, whatever the flags, as 5.5 does; a new file has no bounds
  yet.
- **File Overlays** (`OverlayTree`, `OverlayManager`, `FileOverlays`):
  - "File Overlays" is order 9, under Shapes. It holds a list per content
    source, titled with the group name, with a row per root folder.
  - Empty lists hide.
  - A source list counts its rows and all its features; a row has its own
    counts. A row's title keeps the `/` after a folder's last one
    (`getTitle`).
  - A row's eye shows or hides its folder. A source list is shown when any
    row is, never partly, and its eye sets every file of its type, those
    out of view too.
  - A row's scope button goes to the file, when it has bounds.
  - Multi-Select Delete is `ImportReceiver.remove`: the importer drops
    the file from the store, then the file is deleted from the disk.
  - Show All off keeps a row when one of its features meets the view's
    box. Self-Authored drops every row: `MapItemFilter` rejects feature
    sets.
  - 5.5 opens a row onto its folders and features, and its search finds
    features. Those rows came with G4.2c1 (owner 2026-11-30); before it a
    click on a row did nothing and a search found no file rows.

**Gate:**

- `overlay-store.sh` gains the eye. A KML is added and hidden, and its
  pixels go. After a relaunch it is still hidden; shown, its pixels come
  back.
- The hidden check must fail when another file is hidden.
- The harness's content gate counts only shown files, since a store
  holding one hidden file draws nothing.
- Swift tests:
  - `FileOverlaysImportTests` (10): the notices, zoom, the listeners and
    their order, the lists, visibility, delete;
  - `OverlayTreeTests` (5 new): File Overlays' place, counts, filters,
    search and titles;
  - `OverlayManagerTests` (1 new): the eye and delete reaching the store.
- On the dev Mac, a KML left in a throwaway suite's `atakdata` was
  imported at start-up, and the sidebar listed it under File Overlays
  (2026-11-30). The suite's files were removed afterwards.
- The owner's hand check covers the dialogs and notices.

## G4.1d as built (`g4/remote-import`)

5.5's KML Link and HTTP URL, read from `ImportManagerView`,
`AddEditResource`, `ImportManagerMapOverlay`, `RemoteResourceListItem`,
`RemoteResource(s)`, `RemoteResourceResolver`, `ImportFileDownloader`,
`KMLNetworkLinkDownloader`, `NetworkLinkRefresh`, `ImportRemoteFileTask`,
`ImportNetworkLinksTask`, `ImportManagerDropdown`, the remote parts of
`ImportExportMapComponent` and `KMLUtil`, and
`AtakAuthenticationHandlerHTTP`. All Swift, in
`MacTAKComms/ImportFiles/Remote` and the app; the engine is unchanged.

**The resources** (`NetworkResources`, `RemoteResource`):

- A resource has a name, a type (`KML`, `KMZ` or anything else), a URL,
  its local file, MD5 and time, a refresh in seconds, "remove on exit",
  and children (the links found inside a network link).
- They are kept by name in `tools/import/import_links.xml`, as Simple XML
  2.7.1 writes it. The format was checked against the jar at the pin:
  element order, indents, escaping, and `<version>1</version>` last. The
  reader is as strict as Simple's: an unknown element, a missing field,
  a padded number or no `<version>` fails the whole file.
- They are read once the overlay store is open. Each refreshing every
  10 s or more starts downloading, without notices.
- Adding a received resource whose name another URL holds renames it
  (`getNonDuplicateName`, ".2" first: 5.5 counts the original as 1). The
  same URL only updates the refresh and "remove on exit". Two resources
  with one MD5 at different paths: the older's file is deleted and it
  points at the newer.
- A delete takes the resource's file, its children's, their overlays,
  and its refresh; "content only" keeps the resource. At quit, those set
  to remove on exit do, while the store is still open.
- CoT `b-i-r-r` from another device is added (renaming as above) with
  "Network Resource Configuration Received", which opens Network
  Resources when clicked. `toCot` is ported; Share, which sends it in a
  mission package, comes with G4.5c.

**HTTP URL** (`ImportFileDownloader`, `ImportRemoteFileTask`): the file
goes to where it was last kept, else `atak/tmp/<name>`, with the reply's
Content-Type extension when the name lacks it (`ResourceFile`'s table,
matched whole). Then `ImportFileTask` sorts it with only
`FlagSkipDeleteOnMD5Match`: no prompts, the first resolver, moved. The
resource takes the sorted file's path, MD5, type and time.

- 5.5's quirk, kept: a file that sorts as KML makes the resource's type
  `KML`, so its next download is a network link's (below), imported in
  place from `tmp/`.

**KML Link** (`KMLNetworkLinkDownloader`, `ImportNetworkLinksTask`):

- The file goes to `atak/tmp/<name-based UUID of name + URL>/`, emptied
  first. A name without `.kml`/`.kmz` is lower-cased and gets `.kmz` for
  a zip, else `.kml`.
- Every http(s) NetworkLink in it (a KMZ's first KML) is fetched next, to
  `<file>-<href, ':' dropped, '/' as '-'>`, as a child of the top
  resource, until none are left.
- Each KML file there is imported where it is, with no notices; the
  resource or child with that path takes its path, MD5, type and time.
- With a refresh, the resource refreshes, and each `onInterval` link
  inside refreshes as its own resource named `<file>-<link name>`, which
  5.5 then saves as a top-level resource (kept).
- `NetworkLinkRefresh` cancels a name's old task on a new interval but
  keeps it first in its list, so a later stop reaches the cancelled task
  and the new one runs on (kept, as 5.5 does).
- 5.5 also sorts a link's GRG and KMZ files. KMZ joined with G4.2a; GRG
  joins with G4.7a.

**`RemoteResourceResolver`**, added to the kernel resolvers as
`LayersMapComponent` adds it:

- A `.kml` with `<kml` and `<NetworkLink` (each in some 8192-character
  buffer), or an `.xml` whose first buffer holds `<RemoteResource>`.
- One link opens the add dialog on it; more are added with "Added N KML
  network links" and Network Resources opens. 5.5's quirks, kept: an XML
  that fails to load adds none with "Added 0 KML network links", and
  `sanitizeFilename` drops a `?` before the type is cut at it
  (`data.kmz?x=1` gives type `KMZX=1`).
- The KML is then imported in place by the KML importer, and
  `beginImport` returns false. So when the user picks Network Resource,
  the KML resolver sorts the file too, as on 5.5.

**The connection** (`RemoteHTTP`):

- User-Agent "TAK", 30 s timeouts. A status of 400 or more fails. A KML
  download follows a redirect to any http(s) URL, a file download only to
  its own scheme.
- Basic auth as `AtakAuthenticationHandlerHTTP`. A host that answered
  401/403 is marked; it is tried with the saved login, then up to three
  times with what the user enters. Each entry is saved (Keychain internet
  passwords, one set per settings suite). A host the user cancels isn't
  asked again this session. URLSession's own retry of a challenged
  request is cancelled, so the server sees what 5.5 sends.
- An https URL on port 8443 whose host is a connected TAK server goes
  through commo's curl with that server's client certificate and
  truststore, as 5.5's `TakHttpClient`. `mactak_commo_https_get` gained a
  client PKCS#12 and the reply's Content-Type for it.
- **Not as 5.5 (owner, 2026-11-30): certificates are checked.** 5.5
  accepts any HTTPS certificate here (`setAcceptAllVerifier`) and then
  sends the saved password. macTAK uses the Mac's trust, and a TAK
  server's own truststore for that server; an untrusted certificate fails
  with 5.5's "Remote … Download Failed" notice.
- Plain `http://` works for any host, as 5.5's manifest allows
  (`usesCleartextTraffic`): `app/Info.plist` sets ATS's
  `NSAllowsArbitraryLoads`. Without it, macOS refused plain HTTP to a
  named host; IP addresses and `localhost` were exempt, so the tests and
  a `127.0.0.1` feed didn't show it (found in the owner's hand check).
  Checked in a bundled probe: plain HTTP loads, and self-signed, expired
  and wrong-host certificates are still refused.

**The app:**

- The Import Manager offers Local File, KML Link, HTTP URL and Choose
  App…. KML Link and HTTP URL open `AddEditResource` as a sheet:
  - status, Import (a `.kml`/`.xml` of links), Name (5.5's characters),
    URL with its 10-entry history, Auto Refresh (300 s when first
    ticked, at least 10), Remove Local Content Upon Shutdown, and when
    editing the type, MD5, path and GMT time;
  - Cancel asks unless nothing changed. Add or Update checks the form
    (5.5's toasts, incl. Android's `WEB_URL` pattern), says what 5.5
    says, and opens Network Resources. Turning auto refresh off asks
    first, as on 5.5.
- **Network Resources** in the Overlay Manager, order 8, hidden when
  empty:
  - a row per resource, its sub-links under it: a green or red status,
    the type and "(N sub-links)", and an eye once its files are in the
    store, binary as 5.5's `VisibilityMultiplexer` is;
  - Download (Stream with a refresh) after "Verify Download"; Edit; and
    Delete, "Local content only" or "Content and configuration". Share
    is greyed out until G4.5c;
  - the list's + opens the Import Manager; Multi-Select deletes resources;
  - Show All keeps every row (a row has no place). Self-Authored keeps
    only rows with sub-links (`MapItemFilter`). Search finds a top row by
    title, URL or type.
- The basic-auth prompt is 5.5's "Login to <host>", with the 401/403
  reason and Show Password. Toasts show for 3.5 s over the map.
- Not ported: the `tak://com.atakmap.app/import?url=` launch URI
  (`INTERNAL_TRANSIENT`), as macTAK registers no URL scheme yet.

**Gate:** `NetworkResourcesTests` (22), run in CI by `make test-app`
against a local HTTP server:

- `import_links.xml` byte for byte against Simple's output, and Simple's
  failures;
- the network-link parse and its quirks, and the resolver's match;
- an HTTP URL downloaded, sorted and saved, then downloaded again as a
  link;
- a network link and the link inside it imported in place, one refresh of
  the link, and the inner link refreshing on its own;
- basic auth asked once, saved and reused, and three wrong logins
  failing;
- a self-signed HTTPS server refused (`openssl s_server` with the test
  PKI);
- the list's rules, the refresh quirk, CoT, the dialog's checks and
  outcomes, and the Overlay Manager's list.

`make test-gdal-network` is unchanged: OGR still makes no request.

## G4.2a as built (`g4/ogr-resolvers`)

5.5's OGR resolvers, read from `gov.tak.api.importfiles`'
`ImportGPXResolver`, `ImportGPXRouteResolver`, `ImportSHPResolver`,
`ImportSHPZResolver`, `ImportGeoJsonResolver`, `ImportGeoJsonZResolver`,
`ImportGMLResolver` and `ImportGMLZResolver`, the app's `ImportKMZResolver`,
`KMZPackageImporter.getContentTypes`, `GPXRouteCallback`,
`RouteMapReceiver.ImportRouteTask`, the `*SpatialDb` zipped providers and
`RecursiveFeatureDataSource`.

**The engine** (`dev/deps`, `dev/g1`):

- GDAL is 5.5's set. The GML driver is built and allowed (#168), and
  FlatGeobuf is neither (#156): `gdal-drivers.txt`, `build-deps.sh`,
  `mactak_gdal.cpp`'s allowlist and `ogr-open-driver-allowlist.patch`.
- A `.gml` path, plain or inside a zip, goes to the GML driver alone, with
  `DOWNLOAD_SCHEMA=NO`, `SKIP_RESOLVE_ELEMS=ALL` and `WRITE_GFS=NO`. Those
  are open options that only GML takes, so no other open sees them. Stock
  GDAL writes a `.gfs` beside a GML it reads; the engine doesn't.
- 5.5's zipped providers, `shp-zipped` and `gml-zipped`
  (`ZippedFeatureDataSource` over a port of `RecursiveFeatureDataSource`,
  in `mactak.headless`). The overlay store registers them as
  `WktMapComponent.initComponents` does. They open the zip as a
  `ZipVirtualFile` and give each `.shp` or `.gml` in it to `ogr`, which
  reads through `/vsizip/`.
- `ogr-provider-name.patch`: the engine's OGR provider and its content are
  named `ogr`, as on Android. The desktop build said `OGR`, and
  `RecursiveFeatureDataSource` keeps only content whose provider is `ogr`,
  so every zipped entry was dropped. The store now records `ogr`, as 5.5
  does.

**The resolvers** (`MacTAKComms/ImportFiles`), in `GetKernelSorters`'
order, with 5.5's names, content types and MIME types:

- GPX and GPX route: `<gpx` in the first 1024 characters, `GPX`,
  `application/gpx+xml`. The route resolver tells only the file-sorted
  listeners, and doesn't mark the file sorted.
- SHP: the file code 9994, big-endian. Its sort copies the member files
  (the same name in any case, and `<name>.shp.xml`) unless the import is
  in place; a move and no flag copy too, as 5.5 does. SHPZ: a valid
  `.shp`, a `.shx` and a `.dbf` in the zip. Both are `Shapefile`.
- GeoJSON: `FeatureCollection` in 2048 characters. GeoJSONZ: a `.geojson`
  entry, with 5.5's content type, the string `GEOJSON_CONTENT_TYPE`. No
  importer takes it, so a zipped GeoJSON is sorted into `overlays/` and
  not parsed. 5.5 never registers `geojson-zipped` either, so the launch
  scan fails it each time, as there.
- GML: `<gml` in 2048 characters. GMLZ: a `.gml` entry. Both `GML`.
- KMZ (`KMZ File`, after the dynamic resolvers), strict as the task's
  flag says:
  1. `hasKML`: strict, one top-level `doc.kml` in any case, no other
     `.kml`, and it is KML; otherwise any `.kml` entry that is KML. A zip
     5.5's `ZipFile` can't open passes (ATAK-8959).
  2. `getContentTypes` holds `KML`: a geometry inside a Placemark in the
     document KML (the top-level `doc.kml`, else the first top-level
     `.kml`). A KMZ of GroundOverlays is a GRG's and doesn't match.
  3. OGR opens it with a driver whose name holds `kml`. This is 5.5's
     `ogr.Open` through the engine (`EngineBridge.ogrDriverName`, on the
     main thread); without the engine, no KMZ matches.
- A KML Link's downloads go through `ImportNetworkLinksTask`'s sorters:
  KMZ (not strict), then KML, the first that matches. The resource's type
  is the sorter's extension (`KMZ`, `KML`), and a KMZ is imported as KML
  with the KMZ MIME type. So a linked KMZ (GhostMaps' raw KMZ URL, say)
  now draws. GRG joins with G4.7a.

**`GPXRouteCallback`**, which the callback registry gives both GPX
resolvers: 5.5 sends `Uri.fromFile(src).toString()` to `ROUTE_IMPORT`,
and `ImportRouteTask` opens `new File(that string)`. That is the relative
path `file:/…`, never the file. So a sorted GPX toasts "Importing GPX
Route: <name>" (the name from the escaped URI, less its `%`s) and the read
fails. With `displayResults` off, nothing else shows and no route is made.
Ported as that: the toast, then the failed read. The older
`ImportGPXRouteSort` passed the path and made routes, which is what the
plan's "makes G3.10 routes" described; 5.5 wins.

`RouteGpxIO`'s conversion isn't reached on this path, so it isn't ported.
When the route import menu comes, note that it dereferences a route's TAK
`<extensions>` without null checks. A GPX `<rte>` without them throws in
an `AsyncTask`, which ends the app on Android.

**Gate:**

- `dev/g4/test/ogr-families.sh` (CI): one line as GeoJSON, GML, zipped GML,
  SHP, zipped SHP, GPX and KMZ, each added to the store with its content
  source's provider, must draw. GeoJSON, GML and SHP carry an
  `OGR_STYLE` field to be red. GPX can't (GDAL names a GPX extension
  `ogr_OGR_STYLE`), so it is checked in the engine's default colour, blue
  for that file in a fresh process. No `.gfs` may appear beside the GML.
  The check must fail on an empty store, and for the zipped GML given to
  plain `ogr`.
- `make test-gdal-network`: the hostile GML now opens and must read its
  feature without a request, and so must a zipped copy through
  `gml-zipped`. The control must see stock GDAL write a `.gfs`.
- `layer.sh`: plain GML, zipped GML and zipped SHP legs
  (`atak-headless --layer FILE,HINT`).
- `OGRResolverTests` (15): each resolver's match, sort and types, the KMZ
  checks, the GPX callback's toast, and each family imported through the
  chain to the store with its hint. `NetworkResourcesTests` adds a linked
  KMZ, sorted as `KMZ` and imported.

## G4.2b as built (`g4/geopackage`)

5.5's GeoPackage import, read from takkernel's
`gov.tak.api.importfiles.GeoPackageImportResolver` and the app's
`com.atakmap.android.gpkg` package: `GeopackageMapComponent`,
`GeoPackageImporter` (its `Currency` and `GeoPackageImportDatabase`),
`GeoPackageContentResolver`, `GeoPackageContentHandler` and
`GeoPackageMapOverlay`, with `FeatureDataStoreMapOverlay`,
`FeatureDataStoreHierarchyListItem` and `FeatureSetHierarchyListItem` for
the rows.

A GeoPackage isn't parsed into the file overlays' store. Each file is its
own `GeoPackageFeatureDataStore2` in a `FeatureLayer3` named after the file,
under one `MultiLayer` named "Geopackage", and the imports are kept in a
catalog of their own, `Databases/GeoPackageImports.sqlite`.

**The engine** (`dev/g2/render`, `dev/g1/patches`):

- `GeoPackages` is the engine half of `GeoPackageImporter`. At start-up
  (`initDb`, on the overlay worker) it reopens the catalogued files on a
  pool of up to five threads, dropping any that are gone or won't open,
  then opens each GeoPackage in `overlays/` without cataloguing it.
  `importData` gives `SUCCESS` (new, or changed since: reopened), `IGNORE`
  (catalogued and unchanged: same size and modification time) or
  `FAILURE`. `deleteData` drops the layer, the catalog row and the content
  handler. A handler's bounds are the `gpkg_contents` rows' extents
  (`GeoPackageContentResolver.addHandler`).
- `FeatureSetRoots` holds what `OverlayStore` did for its File Overlays
  rows (the root folders, their visibility and counts, the field of view),
  so a GeoPackage's store gets the same rows.
- `EngineBridge`: `importGeoPackage`, `deleteGeoPackage`,
  `setGeoPackageVisible`, `geoPackageResults`, `geoPackageRoots`,
  `geoPackageBounds`.
- `gpkg-spatialite-version.patch`: `GeoPackage.checkGeoPackageSupport`
  wants SpatiaLite 4.2 or later but tests `major < 4 || minor < 2`, so the
  bundled SpatiaLite 5.1.0 failed it, and every GeoPackage with it. ATAK's
  own SpatiaLite (takthirdparty, its patch dated 2018) predates 5.0. The
  patch compares the version as the message says. The failure then threw
  `SQLiteException`, which the desktop's Android stubs can't construct
  ("Stub!"); `importFile` catches either. A/B: without the patch the gate
  fails on every leg that should draw.

**The app** (`MacTAKComms`, `MacTAKCot`):

- `GeoPackageImportResolver`, registered at run time
  (`addImporterClass`), so it sorts after the TXT resolvers and before
  KMZ. As 5.5's `addImporterClass` does, that registers its extension
  with the file browser's list (`ImportFilesTask.registerExtension`;
  `ImportResolvers.supportedExtensions`), and `removeImporterClass`
  unregisters it. 5.5's imagery types don't name `gpkg`, so that is how
  a `.gpkg` can be picked in Local File. The owner's hand check found it
  greyed out before this.
- `GeoPackageImporter` is the importer for `GeoPackage`,
  `application/octet-stream`. It posts the notices, lists the files and
  passes the eye and delete through.
- File Overlays gets the "Geopackage" parent: a list per file, titled by
  its name, with the file's root folders under it.
- `FileOverlays.goTo` asks a GeoPackage's handler for a file its store
  doesn't have, as `URIContentManager` asks each resolver. Both the
  ZOOM_TO_FILE notice tap and `ImportFileSortedListener` go through it.
- `SQLiteDatabase(readingOnly:)` is a read-only open with no WAL, for
  `isGeoPackage` on someone else's file.

**As 5.5, quirks included:**

- The resolver's extension is `"gpkg"`, without the dot. So `xgpkg`
  matches, `A.GPKG` sorts to `A.GPKGgpkg`, and `ImportFileTask` reports the
  type as `PKG` (it drops the extension's first character).
- A match is a GeoPackage by header and `gpkg_contents` alone. The
  deprecated app resolver also wanted a features table; the kernel one
  doesn't.
- A file sorts into the ATAK directory itself, not `overlays/`. It goes
  to the file-sorted listeners only, so `NotifyingImportListener` posts
  nothing for it.
- The notices are "Starting Import: <name>", then "Finished Import" or
  "Skipped Duplicate Import" (green, tap to go to the file), or "Failed
  Import" (red). ZOOM_TO_FILE goes to the file's handler whatever the
  result. HIDE_FILE hides the whole file after the import when it has a
  handler, so after an ignored import too.
- A layer's visibility lives in its store, so it isn't kept across a
  relaunch.
- Layers are found by file name, so two files with one name share a
  slot. `overlays/` GeoPackages aren't catalogued, so an import of one
  adds a second layer.
- A layer shows only below a resolution worked out from its extent
  (`estimateDisplayThreshold`), and the engine fades it in near that
  threshold. A flat line's extent has no height, which puts it at zoom 17,
  about 1.19 m a pixel; the gate's line is diagonal for that reason.
- That estimate puts the table name in its SQL unquoted, so a table such
  as `geopackage-line` fails to open, and the import fails.
- A GeoPackage's root rows have no GoTo, and their Delete does nothing
  ("Failed to find group file to delete"). The row looks for its file
  through `DataSourceDataStoreControl`, which a GeoPackage's store isn't.
  The file's list deletes the file (`ImportReceiver.remove`: off the map
  and the catalog, then the disk).
- The file's list's uid is the store's URI with `::null` (no type filter).
- The handler's bounds are `gpkg_contents`' extents in each table's own
  coordinates, not reprojected.

**How macTAK does it** (the same outcome, done differently): 5.5's
`importData` runs synchronously on the import thread. Here the engine runs
it on the overlay worker, and the app posts the notices and zooms when the
result comes back (`poll`). `loadOverlays` runs on that worker too, not on
the main thread. `isGeoPackage` runs 5.5's check through the app's SQLite,
not the engine's `IOProvider`.

**Gate:**

- `dev/g4/test/geopackage.sh` (CI): `geopackage-line.geojson` as a
  GeoPackage, a white 2-pixel line (the engine's default style), must draw
  from `overlays/`, when imported (`SUCCESS`, with the catalog written)
  and after a relaunch. A second import gives `IGNORE`. Hidden, it goes.
  Deleted, it goes, and the next launch has nothing. A quoted table name
  fails to import. The check must fail after the delete and with nothing
  imported.
- `GeoPackageTests` (13 at first): the resolver's match, the read-only probe, the
  sort and its listeners, its place among the sorters, the notices for
  each result, zoom and hide, the lists, the eye, delete, the chain from
  `ImportFileTask` to the engine, and `FileOverlays.goTo` reaching the
  handler. `OverlayTreeTests` (2) cover the "Geopackage" parent and its
  lists. `OverlayManagerTests` (1) covers the eye and delete on them.
  `GeoPackageTests` grew to 14 with the extension's registration.
- Owner hand check PASSED (2026-12-01), on a two-table GeoPackage in San
  Francisco: import and its notices, the Geopackage list and its rows
  (no Go To), the eye on a table and on the file, "Skipped Duplicate
  Import", a relaunch, and Multi-Select delete (a row: nothing; the
  file's list: off the map and the disk).

## G4.2c1 as built (`g4/feature-rows`)

5.5's File Overlays rows opened, read from
`com.atakmap.android.features`: `FeatureSetHierarchyListItem`
(`getChildAt`, `createChildSet`, `fillWindow`, `getUID`, `isVisible`,
`setVisible`), `FeatureHierarchyListItem` (`iconUriFromStyle`,
`colorFromStyle`, `setVisible`, `delete`, `goTo`, `getPoint`),
`FeatureDataStorePathUtils` (`processPath`, `getFolder`),
`FeatureDataStoreHierarchyListItem.find`, `FeatureHierarchyUtils.getAltitude`,
the kernel's `Utils.isFeatureVisible`, and the click in
`HierarchyListReceiver.HierarchyListItemClickListener` with
`MapTouchController.goTo`.

**The engine** (`dev/g2/render`):

- `FeatureSetRoots` builds 5.5's whole folder tree (`PathEntry`s, by
  `processPath`), not only the roots. `addChildren` gives a folder's rows:
  its folders by name (case ignored), then its own feature set's features
  by name, or by distance from a point when it holds fewer than 2,000
  (`MAX_DISTANCE_SORT`). A feature row carries its name, id, eye (none
  when the store keeps no visibility per feature), style icon and colour,
  envelope, a point's altitude (relative ones over the terrain) and
  whether the store deletes features. `addFound` is the lists' search.
  `setFeatureVisible` and `deleteFeature` check the store's flags first.
- `OverlayStore` and `GeoPackages`: `children`, `find`, and a folder's eye
  by its trail (the folders from the root down). `OverlayStore` has the
  feature eye and delete; a GeoPackage's store has neither
  (`MODIFY_PROHIBITED`, `VISIBILITY_SETTINGS_FEATURESET`).
- `EngineBridge`: `overlayChildren`, `findOverlayFeatures`,
  `setOverlayFeatureVisible`, `deleteOverlayFeature`, `geoPackageChildren`,
  `findGeoPackageFeatures`. `setOverlayVisible` and `setGeoPackageVisible`
  take a trail (`String[]`) instead of a root folder.
- `EngineBridge.zipEntry`: a `zip://` icon's bytes, for the rows' icons.
- `RemoteIcons` (`EngineBridge.remoteIcon`): an `http(s)://` icon, as 5.5's
  `ATAKUtilities.setIcon` loads one for a row, and the URL icon cache
  `Databases/iconcache.sqlite` (`GLMapComponent.initializeIconCacheDB`),
  seeded from 5.5's `dbs/iconcache.sqlite` asset, now in
  `dev/g2/render/resources/assets/dbs`.
- `RenderSmoke`: `--print-tree` (with each feature's icon, and a zip or
  http icon's size), `--find-features`, `--hide-feature`, `--delete-feature`.

**The app** (`MacTAKCot`, `MacTAKComms`, `MacTAK`):

- `FileOverlayRow` has a trail and, while open, its children
  (`FileOverlayChild`: a folder row, or a `FeatureRow`). `FeatureChildren`
  reads the engine's rows; `FileOverlays.lists` and `GeoPackageImporter.lists`
  read the rows `open` names, and the open folders below them.
- `OverlayTree`: an open row's nodes in the store's order, a folder with
  `import_folder_icon`, a feature with its icon in its colour and its id
  for its uid. `search` takes the store's answer for each File Overlays
  list's find.
- `OverlayManager`: a feature's eye and delete go to its store.
- The Overlay Manager: a row opens in place (5.5 pushes it). A feature
  row shows its position, range, bearing and altitude (`adaptLocationItem`).
  A click goes to it, selects it and shows it if hidden; in Multi-Select it
  only goes to it. `IconCache` reads an icon from a file too, and asks
  after one loading over the web until it arrives.

**As 5.5, quirks included:**

- 5.5 parses KML with OGR (`OgrSpatialDb`'s hint), and its LIBKML driver
  makes a layer per folder named by the folder alone, so a KML's nested
  folders each show as a root row; KML never gives a row below a root.
  Folder rows below a root come only where a provider puts `/` in a
  feature set's name. (`overlay-folders.kml`: Roads and Trails, both at
  the top.)
- Only the roots are tested against the field of view; a row's folders
  and features aren't.
- The search asks each source list (its type) and each GeoPackage's list
  (no type), with `%term%`, or `term%` for one letter, up to 250 by name,
  in the view's box when Show All is off.
- A feature's uid is its id alone, so a search keeps one of two features
  with the same id in two stores (here the first found; 5.5's map keeps
  the last).
- A feature row has no pan or send button (`getExtraView` hides them); its
  edit button came with c3. A GeoPackage's feature has no eye and no
  delete, but goes to.
- A point goes to as a Marker (fitted into 1/18th of the view and
  focused), anything else as a shape (fitted). The radial and details 5.5
  opens with it came with c2: the click opens the feature's details.
- A row whose one feature set holds the only hidden feature reads as
  hidden (the store's `visibleOnly` answer for the set).

**How macTAK does it** (the same rows, built differently): 5.5 reads a
row's features in windows of 100 as the list scrolls (up to 500 kept);
macTAK reads them all when the row opens, and again on each refresh while
it is open. A KMZ's own icon (`zip://KMZ!/ENTRY`) is read by the engine
(`EngineBridge.zipEntry`) as 5.5's `ZipBitmapLoaderSpi` reads it: the
path split at its `!`, the entry after `!/`, local files only. An icon over
the web goes through the map's own bitmap loader, as 5.5's `setIcon` sends
it (`bitmapLoaderLoadIcon`): the URL icon cache first, then a fetch with
"User-Agent: TAK", a 500 ms connect and a 5 s read timeout, and an icon
under 128x128 kept in the cache. As in 5.5, it loads on three threads,
shows nothing while it loads, and is tried once a session; a failed one
stays blank until a relaunch. The cache is 5.5's file, seeded with 5.5's
100 Google Earth icons (`maps.google.com/mapfiles/kml/...`), so those show
offline; the map's own icons share it. HTTPS certificates are checked (the
JVM's default), as G4.1d's remote import checks them. As 5.5, only each
URI's status is kept: once loaded, each draw of its row loads it again
through the loader (from the cache, for an icon under 128x128), and its
row isn't redrawn when it arrives (5.5 has nothing that reacts to
`ICON_LOADING`); it shows the next time the row draws. Asset, base64 and
file icons show too.

**Gate:**

- `dev/g4/test/feature-rows.sh` (CI): `overlay-folders.kml`'s rows open
  onto their features, the search finds "trail", the prefix "r" and
  nothing for "zzz"; Red road's eye takes its pixels and leaves Blue
  trail's, and a relaunch keeps it hidden in the map and the rows; Green
  path's delete takes its pixels and it stays gone after a relaunch. The
  hidden check fails when another feature is hidden, the deleted check
  when the name isn't in the store. A KMZ's own icon reads as a 16x16
  image for its row, and an entry the KMZ doesn't hold doesn't. An icon
  on a loopback server loads (16x16), fetched with "User-Agent: TAK", and
  after a relaunch with the server gone it still loads, from the cache; a
  URL the server doesn't have is unreadable; Google Earth's
  `paddle/blu-blank.png` loads at the seed's 32x32 (Google's own is
  64x64), so it came from the seed, not the network.
- `OverlayTreeTests` (+5): an open row's order and nodes, a feature with
  no icon, the search asking each File Overlays list, distance from a
  feature's centre, a feature's centre. `FeatureRowsTests` (6): only open
  rows read, the fields, open folders below, the search. `OverlayManagerTests`
  (+2): a feature's eye and delete, a folder's trail; a GeoPackage
  feature's lack of both.
- Owner hand check: PASSED (2026-12-02), on main 2fd31ad with a KMZ
  (nested folders, lines, a yard, a KMZ-packed icon, Google Earth paddles,
  a 120 m point) and a one-line GeoPackage: rows open in place, icons,
  colours, position, range, bearing and altitude, go-to with select and
  show, eye kept across a relaunch, folder eye, delete kept across a
  relaunch, search ("trail", "r", "zzz"), and a GeoPackage feature with no
  eye or delete.

## G4.2c2 as built (`g4/feature-details`)

A feature of the file overlays or a GeoPackage answers a click on the map,
as 5.5's `FeatureDataStoreDeepMapItemQuery` makes it a map item with the
feature radial (`menus/feature_menu.xml`, `feature_point_menu.xml`) and
`FeaturesDetailsDropdownReceiver` shows it. macTAK's stand-ins are G3.9c's:
a right-click menu for the radial, the inspector beside the map for the
drop-down.

**The engine** (`dev/g2/render`):

- `FeatureHits`: 5.5's `deepHitTestItemsImpl`. A click's pixel goes to each
  feature layer's `HitTestControl` (the renderer's own test, 32 pixels
  across, limit 1) on the GL thread, in 5.5's order
  (`RootMapGroup.deepHitTest`): the overlays' queries run in their
  `IdentityHashMap`'s order, the file overlays' and the GeoPackages', so
  which goes first is fixed for a launch but not from one launch to the
  next, and the first with a hit ends it. The GeoPackages' query asks
  every GeoPackage (`GeoPackageMapItemQuery`), and the hits are sorted by
  `ZORDER_HITTEST_COMPARATOR`: a point (a Marker, z-order -99) before a
  line or shape (2), then the newest map item (each layer keeps its
  features' map items in an LRU of 100 while their version holds).
- `FeatureSetRoots.addDetails` and `FeatureMetadata`: `featureToMapItem`'s
  metadata. The feature's row (c1's fields), then its title (its name, else
  its name attribute, else "[Unnamed]"), the Metadata HTML and the remarks
  (`attributesToMetadata`: an "html" attribute as it is, its newlines `<BR>`
  when it holds no tags; else a table of every attribute, `name*` ones left
  out when there is a title, a long "date"/"time" past 5.5's cutoff as a
  date), its feature set's name, its file (`Utils.getSourceFile`: none for a
  GeoPackage's) and whether it is editable (not MVT's).
- `WindowApp.featureAt` (`EngineBridge.featureAt`): the hit on the GL thread,
  waited for (up to a second), then the details off it. `featureDetails`
  reads them by id, for a row. `setFeatureLabelVisible`: the layer's
  `FeaturesLabelControl.setShapeLabelVisible`, on the GL thread.
- `RenderSmoke --hit-feature LAT,LON`: the hit and its details at a point's
  pixel.

**The app** (`MacTAKCot`, `MacTAKComms`, `MacTAK`):

- `FeatureDetails` (the map item's fields), parsed by `FeatureChildren`;
  `FileOverlays.details(of:)` for a row.
- `FeatureInspector`: the inspected feature (`SHOW_DETAILS`), the eye
  (`TOGGLE_VISIBILITY`: hidden in its store; off when the store keeps no
  visibility per feature), the label (`LABEL_TOGGLE`), and the Details
  tab's Raw box (5.5's `mapItemRawRemarks`, in the app's settings).
- `EngineHost`: after a marker and a route line, a click asks for a feature;
  a running tool takes it as the ground, as it does a route's line. A
  right-click on one opens its menu.
- The menu (`FeatureActions`): Details, Range & Bearing from Here (5.5's
  pairing line: from a point's position, or from a shape's click point
  with the start marker; from a row with no click, the tool asks for the
  start), Hide, and Labels for a line or a shape.
- The inspector (`FeatureInspectorView`): a Metadata tab (the HTML, or "No
  Metadata", in a web view with JavaScript off; relative links read the
  feature's file as a zip, as 5.5's `shouldInterceptRequest` reads
  `file:///android_asset/` from a KMZ, `EngineBridge.metadataEntry`, as
  text/html whatever it is; else the app's own asset at that path, as
  Android's WebView loads `file:///android_asset/` itself) and a Details tab
  (`MapItemDetailsView`: name, location and altitude, remarks as HTML or
  raw). A feature row's click in the Overlay Manager opens it too.

**As 5.5, quirks included:**

- The table keeps a "Name" attribute when there is a title: only names
  starting with a lower-case "name" are left out.
- The details' range and bearing table isn't shown (5.5 hides it since
  3.2), nor the Send/Export row.
- A row's Hide only hides: the eye there is `TOGGLE_VISIBILITY`, which sets
  the feature hidden; it shows again from its row in the Overlay Manager.
- A feature's label state lasts the session (5.5 keeps it on the feature's
  cached map item).
- Every `file:///android_asset/` request a feature's file answers is
  "text/html" (WebKit still shows an image so typed, as Android's WebView
  does), read whole through takkernel's `ZipVirtualFile`, whose stream of a
  stored (uncompressed) entry ends at 16384 bytes, in 5.5 too.
- Which store a click tries first, the file overlays' or the GeoPackages',
  changes from launch to launch, as 5.5's `IdentityHashMap` order does.

**How macTAK does it:**

- The radial's blast rings and 9-line (`capability.weapons`,
  `capability.fires`) and polar coordinates aren't in the menu: macTAK has
  none of them yet (G3.9c left them out of the point menu too).
- The Metadata tab's edit button came with c3. The Details tab's gallery
  button comes with attachments (5.5's `.ATTACHMENT_URIS`), which no
  provider macTAK uses sets.
- The click on a point starts Range & Bearing at the point's position, not
  at its marker; a feature doesn't move, so the line is the same.

**Gate:**

- `dev/g4/test/feature-details.sh` (CI; its clicks wait for the hits to
  settle, trap 2): `feature-details.kml`'s Pier, Notice
  and Fence and a GeoPackage's line, each found at its pixel with its
  title, feature set, file and HTML (the table, and an "html" field with
  `<BR>`); the GeoPackage's line answers from its own store, with no
  file; empty ground finds nothing. A second GeoPackage's line crossing
  the first, drawn on top: a click where only it is makes its map item
  first, so on the crossing the first line's, newer, wins (it fails under
  the old "drawn on top first" order, checked by A/B). The Metadata tab's
  answer (`--metadata-entry`): a KMZ's 5 MB deflated entry whole, none
  from a plain KML or for an entry the KMZ hasn't.
- `FeatureDetailsTests` (7): the fields, a GeoPackage feature's missing eye
  and file, a short answer, a row's details from its store, the eye, the
  label on and off, the Raw box kept.
- Owner hand check: PASSED (2026-12-01). The 5.5-parity changes (#303),
  PASSED 2026-12-02: a web icon (served after 5 s) stays blank in its row
  and shows when the row redraws; a KMZ's Metadata tab shows its own
  image.

## G4.2c3 as built (`g4/feature-edit`)

5.5's style editor, read from `com.atakmap.android.features`:
`FeatureEditDropdownReceiver` (its three `show`s), `FeatureEditDetailsView`
(`setRequests`, `_addStyleFromFeature`, `_setVisibleElements`, `_getColor`,
the `_update*` methods, `requestUpdate` and `UpdateRequest`, the four
`StyleModifier`s and `modifyCompositeStyle`, the icon adapters),
`FeatureEditRequest`, `FeatureEditListUserSelect` (`accept`,
`processUserSelections`, `merge`), the edit buttons of
`FeatureHierarchyListItem` and `FeatureSetHierarchyListItem` (with
`getFeatureQueryParams`), `FeaturesDetailsDropdownReceiver.editStyle`,
`HierarchyListReceiver.multiselectPrompt`, `HierarchyListAdapter`'s
selected paths, `gui/ColorPalette` and `ColorPicker`, layout
`edit_feature_view`, and the kernel's `GLBitmapLoader` resource loader.

**The engine** (`dev/g2/render`):

- `FeatureEdits`: `FeatureEditRequest` (a store and a query, its equality
  and hash as 5.5's), the requests each way in builds (`feature`,
  `rowEdit`, `selectedFolder`, `selectedType`), Multi-Select's `merged`,
  and `Session`, the view without its views: `open` is `setRequests` (the
  styles of every feature found, which controls show; null when a query
  fails), `state` what the views show, and `thickness`, `opacity`,
  `color`, `icon` the four changes, each sent to every feature on an
  8-thread pool (`UpdateRequest`, 15 ms between requests).
- `OverlayStore.editRequests`: the app's description of what it edits
  ("feature", "row", "folder", "type") as requests on the file overlays'
  store, merged.
- `WindowApp` (`EngineBridge`): `featureEditOpen`, `featureEditChange`,
  `featureEditClose`, the open editors by id; each change written posts an
  "edit" result, and the Overlay Manager rebuilds.
- `DrawableIcons`: the "android.resource" icons the editor writes, by name
  (below), registered over the engine's loader for that scheme, and
  `EngineBridge.drawable` for the app. The bitmaps are 5.5's
  (`resources/res/drawable`: the four markers, green_flag, sensor,
  ic_menu_binos, and the Spot Map selectors' nine-patch default images,
  for the picker only).
- `RenderSmoke --edit KIND TARGET WHAT VALUE` and `--expect-edited-run`.

**The app** (`MacTAKCot`, `MacTAKComms`, `MacTAK`):

- `FeatureEditor`: the three ways in (`edit(feature:)`, `edit(row:)` with
  its 500-feature limit, `edit(selection:)` titled "Edit Features"), the
  toasts, the four changes, `close`; which rows Edit Features takes
  (`accepts`), what it edits of the checked rows (`targets`: the highest
  checked), which rows have the edit button; the icon dialog's pages and
  the page kept (`feature.editor.iconset.page`). `ColorPaletteState` is
  5.5's palette as the editor opens it.
- `FeatureEditorView`: the editor in the inspector column, over the
  details it may be opened from (5.5's drop-down over the details'), with
  Done to close it. `ColorPaletteView` ("Select A Color": the grid, the
  preview, Custom, Opacity), `CustomColorDialog` (R, G, B),
  `IconsetDialog`, `FeatureEditToast` (`Toast.LENGTH_LONG`, over the map).
- The details' Metadata tab has the edit button; a folder row and a
  feature row of the file overlays' store have one; Multi-Select is a
  menu, "Choose Multi-Select Action": Edit Features and Delete.
- `OverlayTree.Node.contentType`: a folder row's list type, for the edit
  button's MVT rule.
- A drawable that macTAK ships shows as its bitmap in a row
  (`IconCache`, `getUriBitmap`'s resource case); one it doesn't, and that
  no symbol stands for, shows nothing.

**As 5.5, quirks included:**

- The details' edit button is always there and opens the file overlays'
  store by the feature's id, whatever store the feature is in (5.5's XXX
  in `editStyle`). A GeoPackage feature's id isn't in it, so the editor
  opens with only the colour button and changes nothing; if a file
  overlay's feature has the same id, that one is edited.
- A folder row's edit button edits its own feature set when it has one,
  not the folders below it; with none, every set below it. Its 500 limit
  is the folder's descendant count; Multi-Select has none.
- The editor shows the last feature's value of each kind; a request that
  finds nothing still opens it. The colour button takes the last shown
  control's colour (icon, then stroke, then fill), and only a colour
  change changes it (not Opacity). The palette opens on the icon's colour,
  else the fill's, else the stroke's. The thickness bar opens at
  `(width - 1) * 10`, cut to a whole number.
- Each change cancels the one of the same editor still going, whatever it
  changed (`UpdateRequest`'s hash is its requests'): a colour still being
  written stops when the thickness moves.
- A grid colour is chosen opaque, as it is. The palette's Opacity and
  Custom only change the preview, which is chosen by clicking it, and then
  the stroke takes that alpha too. A colour keeps a fill's own alpha
  (`ColorModifier`); Opacity sets only the fill's.
- A Spot Map icon is a selector (XML), which no bitmap decode reads: the
  map draws the engine's dot instead, its row shows no icon, and the
  image button shows nothing when the editor opens again. The picker
  shows the selector's default image.
- `merge` checks the first request's feature set ids twice, never the
  other's.
- Edit Features clears Multi-Select before the editor opens.

**How macTAK does it:**

- 5.5's resource URIs carry an R id the Android build generates;
  macTAK's carry the drawable's name
  ("android.resource://com.atakmap.app.civ/hostile"), as c1's rows
  already do, and its own loader reads them.
- 5.5 offers Edit Features only inside File Overlays (its lists open as
  pages); the Overlay Manager opens lists in place, so it is always
  offered, and only the rows 5.5 would accept get a check box (owner,
  2026-12-02). Export, the menu's third action, comes with G4.8.
- Unchecking a row under a checked list unchecks the list, leaving its
  other rows checked, as 5.5's selected paths do; before, the list stayed
  checked whole (Delete too).
- 5.5 never stops an editor's update pool; macTAK's threads end once the
  editor is closed and its changes are written.
- The icon dialog has no user icon set pages: macTAK has none until G4.6.

**Gate:**

- `dev/g4/test/feature-edit.sh` (CI, `feature-edit.kml`): each editor's
  opening state; a feature's colour, kept across a relaunch; a row's
  thickness; a row's colour on its own set only; a fill's colour keeping
  its opacity, then Opacity full; an icon to hostile, then to a Spot Map
  selector (the dot); the KML list's colour on every feature; all kept
  relaunched; a gone row doesn't open. The wrong feature, Thin and an
  unchanged Opacity each fail their check. A/B: without `DrawableIcons`
  the engine can't handle the hostile icon and its check fails.
- `FeatureEditorTests` (16): what each way in asks for, the toasts and the
  500 limit, the changes, one editor at a time, Edit Features over the
  rows, the edit buttons, the palette and the icon pages.
- Owner hand check: PASSED (2026-12-02), on `feature-edit.kml`: the
  details', a folder's and a feature's edit buttons, colour, thickness,
  opacity, the palette's preview and Custom, Markers and Spot Map icons,
  Multi-Select's Edit Features and unchecking under a checked list, and
  the edits kept across a relaunch.

## G4.3 as built (`g4/falconview`)

5.5's FalconView import, read from `gov.tak.api.importfiles`'
`ImportDRWResolver` and `ImportLPTResolver`, `ImportFilesTask.
GetKernelSorters`, the app's `FalconViewSpatialDb`,
`FalconViewContentHandler` and `FalconViewContentResolver`, and takkernel's
`FalconViewFeatureDataSource` (C++) and `MsAccessDatabaseFactory`.

**The engine** already had what 5.5 has: `FalconViewFeatureDataSource`
over mdbtools, registered at priority 2 by `LayerStore` (G4.1a), and the
content sources' `falconview` hint. What G4.3 adds:

- `EngineBridge.msAccessHasRows(path, table)`: 5.5's
  `MsAccessDatabaseFactory.createDatabase` and a first row from `select *
  from TABLE`. 5.5 catches nothing there, so a failed open or query throws
  out of `match`. A throw can't cross the JNI call, so macTAK logs it and
  answers no.
- 5.5's LPT icons: `asset://lpticons/lpt_<name>.png`, the name lower-cased
  with spaces and dashes made underscores, and `blue local` when the
  column is empty. All 217 of the app's `assets/lpticons` are copied into
  `dev/g2/render/resources/assets/lpticons`, where `ClasspathAssets` serves
  them. `ic_falconview_lpt` and `ic_falconview_drw` (5.5's xhdpi
  drawables) go into `resources/res/drawable`.

**The resolvers** (`MacTAKComms/ImportFiles/ImportFalconViewResolvers.swift`):

- DRW: a `.drw` whose table `Main` has a row. LPT: a `.lpt` whose table
  `Points` has a row. Both sort into `overlays/`, with content type `DRW`
  or `LPT` and MIME `application/x-msaccess`, which the FalconView content
  sources' importers take.
- They take `GetKernelSorters`' places: DRW after KML (`DRW File`), LPT
  after the GPX route resolver. 5.5 names LPT's resolver with
  `R.string.gpx_file`, `GPX File`, not `lpt_file`; ported as that.
- The query is the engine's (`ImportResolvers.msAccessHasRows`, on the
  main thread, as the KMZ resolver's `ogr.Open` is). With no engine,
  neither matches.
- The Overlay Manager's LPT and DRW lists take 5.5's icons
  (`FalconViewSpatialDb.getIconPath`).

**The fixtures** (`dev/g4/fixtures`): `falconview-line.drw` and
`falconview-points.lpt`, Jet 4 (Access 2000) databases written by
`falconview/MakeFalconView.java` over Jackcess 4.0.5 (Apache-2.0).
`falconview/make-falconview.sh` fetches it and its two dependencies from
Maven Central, pinned by SHA-256, into `~/.cache/mactak/jackcess`; run it
only to change the files. Jackcess is a dev tool and doesn't ship. 5.5
reads both tables by column position, never by name, so the generator
names only what it reads:

- DRW `Main`: item number, data type, data. Item 1 is an open red
  polyline (colour 249), 8 px, along `overlay-line.kml`'s line; item 2 a
  closed square outlined black and filled solid blue (252).
- LPT `Points`: id, description, latitude, longitude, elevation, eight
  columns 5.5 doesn't read, then the icon at column 13. One point is
  `redstar`, the other has no icon name, so it gets 5.5's default.

They are macTAK's, not FalconView's, so a field a real file has and 5.5's
reader ignores isn't here.

**Gate:**

- `dev/g4/test/falconview.sh` (CI): the DRW's red line and blue fill, and
  the LPT's red star and default blue icon, drawn from the store with the
  `falconview` hint, two items each. The Access check
  (`RenderSmoke --access-rows`) answers yes for each fixture's own table,
  and no for the other table, a text file named `.drw` (a CAD drawing has
  that extension too), an empty file and a missing one, without crashing.
  The pixel checks must fail for the DRW given to `ogr` and on an empty
  store.
- `FalconViewResolverTests` (5): each resolver's match and types, their
  places and names in `GetKernelSorters`, the content sources' icons, and
  both imported through the chain to the store with the `falconview`
  hint. `ImportResolverTests` counts 13 sorters.
- Owner hand check: PASSED (2026-12-02), in the rebuilt app with both
  fixtures imported through File > Import…: the line, the filled square,
  the red star and the default icon on the map; the DRW and LPT lists
  with their icons; the feature rows, go-to, eye and delete; all kept
  across a relaunch.

## G4.4a as built (`g4/dted`)

5.5's DTED import, read from `gov.tak.api.importfiles`' `ImportDTEDResolver`
and `ImportDTEDZResolver` (v1, v2), the app's `DTEDZCallback`,
`ImportResolverCallbackRegistry`, `ImportFilesTask.GetKernelSorters`,
`ElevationMapComponent` and `ElevationContentChangedDispatcher`, and
takkernel's `Dt2FileWatcher` and `DtedElevationSource`.

**The engine** (`mactak.render.AtakDted`), as `ElevationMapComponent`
serves `DTED/`, in the app (`WindowApp`, with an ATAK directory) and in
`RenderSmoke --atak-dir`:

- a `DtedElevationSource` on `<atak>/DTED/`, attached whether the
  directory exists or not (`findDtedPaths` doesn't check). It looks for
  each cell's file on every query, so heights over a new cell answer at
  once;
- a "DTED" content-changed dispatcher, attached as well, and a
  `Dt2FileWatcher` on the directory. Every 10 s the watcher scans it, and
  when the coverage changes (never on its first scan) it fires the
  dispatcher, so the terrain renderer rebuilds its tiles. 5.5's dispatcher
  is package-private in the app, so `AtakDted` has its port. The watcher
  is a daemon thread here, so its sleep never holds up an exit.
- teardown detaches both sources and stops the watcher (G2 trap #73).

The bundled GeoTIFF stays attached beside them. Where both cover a point,
the engine's elevation manager takes the finer one.

**The resolvers** (`MacTAKComms/ImportFiles/ImportDTEDResolvers.swift`),
after DRW in 5.5's order:

- `ImportDTEDResolver` ("DTED Cell", `DTED`, `application/dted`): a name
  ending `.dt0`–`.dt3` in any case. `readDtedFile` names the destination
  from the first 24 characters (the User Header Label): the longitude's
  hemisphere and degrees for the directory, the latitude's for the file,
  and the name's own extension lower-cased (`w123/n37.dt1`). As 5.5, it
  always moves the file, whatever the copy flag says; a file already in
  its place returns true unsorted. 5.5 throws when the file can't be
  opened; here there is no destination.
- `ImportDTEDZv1Resolver` (`.zip`) and `ImportDTEDZv2Resolver` (`.dpk`),
  both "Zipped DTED directories", `Zipped DTED`, `application/zip`. They
  match on an entry ending `.dt0`–`.dt3` whose own name starts with a
  lower-case `n`, `s`, `w` or `e`, or else whose header `readDtedFile`
  reads. Once one matches it is the only resolver (`filterFoundResolvers`),
  and its sort is the begin-import listeners' alone: the archive stays
  where it is, and no import listener (so no "Finished Import") hears of it.
- No importer takes `DTED`, as in 5.5, whose only elevation importer is
  tiled terrain's (G4.7); the receiver logs it.
- 5.5's file browser lists `dpk` and `zip` but no `.dt*` extension, so a
  single cell comes in by the import scan, not the Import Manager; macTAK
  keeps that.

**`DTEDZCallback`**: the registry gives it both zipped resolvers'
begin-import and file-sorted listeners. It posts "Importing DTED", then
writes each cell into `DTED/` under 5.5's name:

- `w122n37.dt2` (e/w, then n/s at the fifth character) goes to
  `w122/n37.dt2`;
- a cell inside an `e`/`w` directory keeps the pair, lower-cased;
- USGS's `n37_w122_1arc_v3.dt2` swaps the first two `_` parts;
- anything else takes its header's name.

Every tenth cell updates the notice ("Processing w122/n37.dt2"). An entry
that can't be read or written is skipped. Only an archive that won't open
is an error. The notice is replaced by "DTED Import Completed " (5.5's
string, with its trailing space), with "with errors" after it on an error.
As 5.5, its file-sorted path opens the notification's URI string as a
path, so it would always end with errors; nothing calls it. macTAK's zip
reader refuses zip64, so an archive over 4 GB doesn't open (an error),
and a cell is capped at 1 GB inflated.

**Gate:**

- `dev/g4/test/dted.sh` (CI) uses G2's DTED level 1 cell (`make-dem.sh`:
  550 m above sea level at 37.79N 122.45W):
  - launch: the cell is in `DTED/` at start, and the height and the
    terrain under three rays check out;
  - live: the map settles without it, then the cell lands
    (`RenderSmoke --add-dted`). The watcher reports it, and the terrain is
    rebuilt over it;
  - none: the height check must fail.
- A/B for the live leg: with the dispatcher's `contentChanged` call
  removed, the watcher still reports the cell and heights still answer,
  but the terrain stays flat (rays at 0 m against 517.73 m ground) and the
  leg fails. With the copy on the first frame instead, before the terrain
  held any tiles, it passed either way, so the copy waits for the settle.
- `DTEDResolverTests` (7): `readDtedFile`, the cell's move, the zipped
  match and filter, the callback's names and notices, an archive that
  won't open, the resolvers' places and names in `GetKernelSorters`, and
  both through the import task. `ImportResolverTests` counts 16 sorters.

## G4.4b as built (`g4/mvt`)

5.5's MVT import, read from `gov.tak.api.importfiles`' `ImportMVTResolver`,
`ImportFilesTask.GetKernelSorters`, the app's `MvtSpatialDb`,
`MvtContentHandler`, `MvtContentResolver` and `WktMapComponent`, takkernel's
`FeatureDataSourceContentFactory` (Java), `FeatureDataSource2.cpp`'s
registry, `MVTFeatureDataSource`, `MBTilesInfo`, `AtakMapView` and
`GLVectorTiles`, and takkernel's `VERSION.md`.

**What 5.5 does, which the plan got wrong.** `ImportMVTResolver.match`
takes a name ending in its extension (`.mvt`, or `.mbtiles` for the second
entry) and then needs `FeatureDataSourceContentFactory.parse(file, "MVT")`
to give content, catching any throw as no match. Nothing in 5.5 registers
a provider named "MVT":

- `AtakMapView` registers FalconView (priority 2) and OGR (1) only. It
  imports `MvtFeatureDataSource` and never uses it, and no other call to
  `FeatureDataSourceContentFactory.register` or
  `FeatureDataSourceFactory_registerProvider` exists in the app or
  takkernel outside tests.
- With a hint, the engine's registry looks the provider up by name (exact,
  then case-insensitive) and then in the legacy registry by name. It
  doesn't try the other providers, so the parse is null.
- takkernel 6.11.0 marks `MVTFeatureDataSource` obsolete ("Vector Tile
  support for Java runtimes based on `TileMatrix` framework"), and the
  Java class is `@Deprecated`.

So neither resolver ever matches in 5.5. A vector `.mbtiles` falls through
to `ImportLayersResolver`, which `GetKernelSorters` adds near the end; it
goes into `imagery/`, and takkernel draws it with `GLVectorTiles` (a
`GLMapLayerSpi3` that `Layers` registers), styled with its OMT or RBT
defaults. A bare `.mvt` matches nothing. GDAL's MVT driver is used only by
the obsolete `MVTFeatureDataStore` path, so macTAK doesn't need it. The
owner chose to follow 5.5 (2026-12-05): G4.4b ports the resolvers as they
are, and vector MBTiles come with `ImportLayersResolver` in G4.7a.

**The engine:** `EngineBridge.featureContentParses(path, hint)` is 5.5's
parse and close, false on a throw. `RenderSmoke --feature-parses FILE
HINT` prints its answer, and `--register-mvt` registers the engine's
`MvtFeatureDataSource` first, for the gate's control leg only.

**The resolvers** (`MacTAKComms/ImportFiles/ImportMVTResolvers.swift`),
after LPT in 5.5's order: `ImportMVTResolver` for `.mvt` and again for
`.mbtiles`, both "Mapbox Vector Tiles" (`R.string.mvt_file`), content type
`MVT`, MIME `application/vnd.mapbox-vector-tile`, into `overlays/`. They
ask the engine (`ImportResolvers.featureContentParses`, on the main thread,
as the DRW query does); with no engine, neither matches. The MVT content
source takes 5.5's `ic_mvt` icon (xhdpi, in
`dev/g2/render/resources/res/drawable`).

**The fixture:** `dev/g4/fixtures/mvt-line.mbtiles`, `overlay-line.geojson`'s
red line as one vector layer `line` at zooms 10–14 (metadata `format`
`pbf`, which `MBTilesInfo` reads as vector). `mvt/make-mvt.sh` writes it
with GDAL 3.13.3's MBTiles driver, byte for byte the same on every run.

**Gate:**

- `dev/g4/test/mvt.sh` (CI):
  - 5.5: the engine as the app sets it up. The fixture and an MBTiles
    whose metadata says raster don't parse as MVT;
  - control: with `--register-mvt`, the fixture parses, while the raster
    one, a DRW, an empty file and a missing one don't.
- A/B: with `MvtFeatureDataSource` registered in `LayerStore.
  registerProviders`, as 5.5 doesn't, the 5.5 leg read "mvt-line.mbtiles
  MVT: yes" and the gate failed.
- `MVTResolverTests` (5): the match (only the resolver's own extension
  asks the engine, with the hint `MVT`), no match without a parse or an
  engine, the resolvers' places and names in `GetKernelSorters`, the
  icon, and a `.mbtiles` through the import task: refused as in 5.5, and
  imported to the store with the `MVT` hint when the parse answers yes.
  `ImportResolverTests` counts 18 sorters and names a class 5.5 lists
  twice by its extension; `FalconViewResolverTests` has MVT after LPT.

## G4.5a as built (`g4/cot-files`)

5.5's CoT file import, read from takkernel `shared`'s `ImportCotResolver`
and `ImportResolver`, the app's `CotCallback`,
`ImportResolverCallbackRegistry`, `ImportFilesTask.GetKernelSorters`,
`ImportExportMapComponent`'s `IMPORT_COT` receiver, `CotDispatcher`,
`CommsMapComponent.sendCoTInternally`, `ContactListDetailHandler` and
takkernel's `SecureDelete`.

**What 5.5 does.**

- `ImportCotResolver` ("CoT Event", `R.string.cot_event`; content type
  `CoT Event`, MIME `application/cot+xml`) is third in `GetKernelSorters`,
  after KML and the contact CSV resolver (G4.7c). It matches a name
  ending `.cot`, in any case, whose first 384 characters hold both
  `<event` and `<point`.
- Its sort doesn't move the file: its destination is the file itself. It
  reads the whole file as UTF-8 and hands the text to its begin-import
  listeners only, so no file-sorted listener, import listener, overlay or
  notice hears of it. An empty file isn't sorted.
- The registry gives it `CotCallback`, which broadcasts `IMPORT_COT` with
  the text. It then deletes the file with `SecureDelete` when the file's
  path starts with atakdata's, so the next start-up's `ImportFilesTask`
  doesn't import it again.
- `IMPORT_COT`'s receiver parses the event and, if `isValid`, dispatches
  it with `dispatchFrom(event, "ImportExportMapComponent")`. That goes to
  `sendCoTInternally`, so every CoT listener takes it in as it takes what
  the network brings. Only state-saver and mission-package sources count
  as local imports (`MapItemImporter.isLocalImport`).
- An imported contact's SA (an `a-f` event with a `<contact endpoint>`)
  makes a contact as well (`ContactListDetailHandler`).

**The port:**

- `MacTAKComms/ImportFiles/ImportCotResolver.swift`, placed after KML in
  `kernelSorters`, with `FileSystemUtils.getRoot()`'s counterpart (the
  ATAK directory) as its destination.
- `CotCallback.swift`, registered for the resolver in `ImportResolvers`'
  init. `ImportResolvers.importCot` is `IMPORT_COT`, and
  `ImportResolvers.atakdata` is the directory whose files it deletes.
- `ServerConnections.importCot` is the receiver. It hands the event to the
  same `dispatch` as an event commo hears: the map items (contacts,
  markers, R&B lines, routes and delete tasks), chat, and Network
  Resources. The app points `importCot` at it on the main actor.
- `MapItems.receive` and `ContactStore.receive` take an optional path. An
  imported contact has none, so commo can reach it only once it hears it,
  as in 5.5.

**Not as 5.5:**

- `SecureDelete` truncates and unlinks the file, then overwrites its open
  handle with zeros. On APFS that overwrite writes new blocks (copy on
  write), so only the truncate and the unlink are ported.
- `sendCoTInternally` strips a `<__dest>` detail first. Nothing here reads
  one, so it is left in.
- As with what commo hears, imported markers are forgotten when commo
  stops (`ServerConnections.stop`), and they go stale only while it runs.
  5.5 keeps them until they're stale.

**The fixture:** `dev/g4/fixtures/cot-marker.cot`, a hostile ground marker
"COT FILE" (`a-h-G`) at 38.8977, -77.0365.

**Gate:**

- `CotResolverTests` (6 tests):
  - the match rules;
  - the sort reaches `CotCallback` and nothing else, and leaves the file
    where it is;
  - the delete happens under atakdata only;
  - the resolver's place, name and destination in `GetKernelSorters`, with
    the registry's callback;
  - an invalid event is dropped, and a contact's SA adds a contact with no
    path;
  - **the gate test:** the fixture, left in atakdata, is sorted by
    `ImportFilesTask` and becomes a marker on the map, with its callsign,
    type and place, and the file is deleted.
- A/B: with the resolver taken out of `kernelSorters`, the gate test
  failed: no file sorted, and "timed out after 15 s waiting for: the
  file's marker".
- `ImportResolverTests` now counts 19 sorters; `FalconViewResolverTests`
  has DRW after CoT.

## G4.5b as built (`g4/mission-package-import`)

5.5's data package import. Read from:

- takkernel `shared`: `ImportMissionPackageResolver`.
- The app's import pieces: `MissionPackageCallback`, `ImportFilesTask.GetKernelSorters`.
- The `missionpackage` package: `MissionPackageFileIO`, `MissionPackageReceiver.fileUpdateCallback`, `ExtractMissionPackageTask`, `MissionPackageBaseTask`, `MissionPackageExtractorFactory`, `MissionPackageExtractor`, `PlainZipExtractor`, `MissionPackageEventProcessor2` and its three handlers, and the manifest classes.
- File sharing: `DirectoryWatcher`, `FileInfoPersistanceHelper`, `FileInfo`.
- Elsewhere: `MapItemImporter`, `RangeAndBearingImporter`, `AttachmentManager.getFolderPath`, `MissionPackageUtils.getUniqueName`, `FileSystemUtils.isZip`.

**What 5.5 does.**

- **The resolvers.** There are three `ImportMissionPackageResolver`s ("Data Package"; content type "Data Package", MIME `application/zip`; destination `tools/datapackage`):
  - V1 (`.zip`) and V2 (`.dpk`), strict, after the zipped shapefile resolver;
  - V1 non-strict, last of all.
- **Matching.** The registry's `MissionPackageCallback` does it.
  - A strict resolver needs a zip holding a valid manifest. It is then the only resolver used.
  - The non-strict one takes any zip that no other resolver in a fresh `GetKernelSorters` list matches.
- **The sort.** The callback deletes a file already at the destination and adds `IMPORT_COPY`. Then the base class copies the package into `tools/datapackage`.
  - The file-sorted listeners find no importer for "Data Package"; 5.5 logs that too.
- **The watcher.** Extraction doesn't come from the resolver. `MissionPackageFileIO` watches `tools/datapackage` for `.zip` and `.dpk` files.
  - From Android 11, its `DirectoryWatcher` is also an import listener on every resolver, which is how a sorted package reaches it.
  - The `fileinfodb` store keeps the packages it knows, by name and directory, and a package it knows is left alone. At start it takes in the packages it doesn't know, then purges the rows of files that are gone.
- **`fileUpdateCallback`.**
  - A package with a valid manifest is extracted.
  - Any other zip is extracted only if it sits in `tools/datapackage` itself and the non-strict resolver would take it.
  - Anything under `transfer/` is ignored.
- **`ExtractMissionPackageTask`.** It always extracts with import, whatever `onReceiveImport` says.
  - A failed extraction raises the "Failed to process Data Package" alert. A package that's missing toasts "Failed to extract Data Package: <path>".
  - Then `ImportDelete` deletes the package. `ImportNoDelete` stores the extracted manifest, logs "Data Package imported from SD card: <path>" and lists the package under Data Packages. `NoImport…` does neither.
- **Extraction.** A zip without a manifest is first rewritten in place as a package (`PlainZipExtractor`).
  - Its manifest is named after the zip's whole file name.
  - Its `.cot` entries must be CoT with a uid, or they are dropped.
  - Its `MANIFEST/` directory is dropped.
- **Each content, in order.** An ignored or invalid content, or one whose entry is missing, is skipped. CoT is kept for later. A file goes to the first handler that takes it:
  - **The attachment handler.** It takes a content with a uid parameter if the map has that item, or if any CoT content has a uid parameter: 5.5 compares the content's uid with itself. The file goes to `attachments/<uid, URL-encoded>/`.
  - **The shapefile handler.** It takes a `.shp`, which is unzipped with the ignored members that refer to it. A fresh `ImportSHPResolver`, with no listeners, then copies them into `overlays/`. So a package's shapefile isn't imported until the next launch's scan of `overlays/`.
  - **The catch-all.** The file is unzipped to `tools/datapackage/files/<uid>/`. It is then offered to the resolvers as a copy, hidden when `visible` is "false", and limited to a resolver of its `contentType` if it has one. A file no resolver takes stays where it was unzipped.
- **The CoT.** The events go to `CotMapComponent.processCotEvent` with "from" MissionPackage.
  - Only the map's importers take them; chat and Network Resources don't.
  - A range and bearing line whose end isn't there yet is added and returns DEFERRED. It is offered again after the rest, and its ends are then tied.

**The port**, in `MacTAKComms/MissionPackage/` and `ImportFiles/ImportMissionPackageResolver.swift`:

- the manifest model with a strict reader and 5.5's writer;
- `FileInfoStore` (the saved table and the transfer log, which keeps 30 rows);
- the extractors, the handlers and `MissionPackageFileIO` with its task;
- `ZipFileWriter` (`Import/`), the zip `ZipOutputStream` writes, which G4.5c's export will use too;
- `MapItems.importPackaged`, which is `processCotEvent` as the archive's restore does it;
- `MapItems.hasItem`, which is `deepFindUID`.

The app makes the store (`fileinfodb.sqlite` per suite) and the watcher, and starts watching once the overlay store has scanned. It runs the CoT and the map lookups on the main thread.

**Changed from the plan (owner, 2026-12-05):**

- 5.5's Data Packages list (`MissionPackageMapOverlay`) is G4.5c's, with the tool that builds packages. Imported packages are kept and logged, and listed from G4.5c2.
- The prefs and certificates inside a package wait for G4.7c's pref and certificate resolvers. Until then they stay in `files/<uid>/`, as any file no resolver takes does.

**Not as 5.5:**

- **Live watching.** Android's FileObserver hears each write as it closes. Here a dispatch source on the directory wakes a scan, and a new or changed file is handed on once it has been steady for two scans a second apart.
- **Overwritten packages.** The callback also drops the package it overwrites from the store, which the FileObserver's DELETE event does on Android.
- **Sort flags.** The callback adds `IMPORT_COPY` through the resolver (`addSortFlag`), because Swift passes the flags by value.
- **Entry size.** Each entry is capped at 1 GB inflated, as a zipped DTED cell is.
- **Paths.** A path is sanitized only under `atak/`.
- **Attachments.** `AttachmentManager.notifyAttachmentChange` has nobody to tell yet.
- **Not ported yet.**
  - The transfer table and `DirectoryCleanup` of `incoming/` and `transfer/` come with G5's network transfers.
  - The `onReceiveAction` intent and 5.5's `ignoreLateCoTEvents` check aren't ported.

**The fixtures:** `mission-package.zip` and `plain-package.zip`, written by `mission-package/make-mission-package.sh`. Entries carry a fixed time, so a second run writes the same bytes.

- The package holds a KML, a marker "PACKAGE MARKER", a shapefile (from `overlay-line.geojson`) with four ignored members, the marker's attachment, and a `.txt` that no resolver takes yet.
- The plain zip holds a KML and a marker "PLAIN MARKER".

**Gate:**

- **`MissionPackageTests`** (8 tests):
  - the manifest read as SimpleXML reads it;
  - `GetXmlAttribute` and `URLEncoder`;
  - the three resolvers' places and matching;
  - **the gate test:** the fixture, through the Import Manager's task, lands where 5.5 puts each item. The KML goes into `overlays/` and the store, the marker onto the map, the shapefile set into `overlays/` without an import, the note into `attachments/g4-package-marker/`, and the `.txt` into `files/<uid>/readme/`. The package is kept with its extracted manifest and logged;
  - a relaunch doesn't extract the package again, a deleted package leaves the store, and a package dropped in by hand is extracted;
  - `onReceiveDelete` deletes the package;
  - a plain zip is rewritten as a package and then extracted;
  - a failed extraction's toast and alert.
- **A/B:** without `MissionPackageCallback` registered, the zipped-shapefile resolver took the fixture into `overlays/` and nothing was extracted, so the gate test failed.
- **Other tests:** `ImportResolverTests` now counts 22 sorters and names the non-strict resolver.

## G4.5c1 as built (`g4/mission-package-builder`)

5.5's data package building. Read from the `missionpackage` package (`file.MissionPackageBuilder`, `file.task.CompressionTask`, `MissionPackageFileIO.save`, `file.MissionPackageManifest`, `MissionPackageContents`, `MissionPackageManifestAdapter`, `ui.MissionPackageListGroup` and its list items, `MissionPackageUtils.getUiPackages`, the overlay's `onMissionPackageTaskComplete`), and `FileOverlayContentHandler`.

**What 5.5 does.**

- **Adding to a package.**
  - A map item goes in as `<uid>/<uid>.cot`, with its uid, `isCoT`, and the name its list shows. Adding one that is already there replaces it, and the package then counts as modified even if nothing else changed (`invalidate`).
  - A file goes in as `<md5 of its absolute path>/<its name>`, with its local path, the uid it is attached to, and what the app's content handler says of it: title, content type and visibility. The package itself isn't added, and a file already in it isn't added twice.
- **Modified.** A package is modified while its manifest differs from the baseline it was loaded or last saved as: version, path, last saved path, configuration and contents. A successful save rebases it.
- **Building** (`MissionPackageBuilder`):
  - the zip is written as `<path>.new.tmp`, then replaces the package;
  - `MANIFEST/manifest.xml` goes first, as sent (`toXml(false)`, so no local paths), with the comment "Created by ATAK. Mission Package version 2";
  - then each content in order, ignored ones too: a map item as its CoT now (`CotEventFactory.createCotEvent`), a file from its local path;
  - a content that can't be written is skipped with a warning: a missing file, the package itself, an item no longer on the map. An entry name already written isn't written twice;
  - when an item has gone from the map, its CoT is copied from the package being replaced (`<path>.orig.tmp`, entry `<uid>/<uid>.cot`).
- **Saving** (`CompressionTask` with persist, `MissionPackageFileIO.save`):
  - a rename's old file is deleted first;
  - the package goes into the file store *before* it is built, so the data package watcher leaves it alone (G4.5b);
  - once built, the row records this callsign, the package name, size, time, sha256, and the manifest with local paths (`toXml(true)`);
  - "Failed to create Package: <path>" is toasted when no file came of it.
- **The list's packages** (`getUiPackages`): the store's saved packages still on disk, each from the manifest it was extracted or saved with, under who sent or saved it.
- **Size estimates** (`estimateMapItemSize`): 768 bytes a map item, plus 140 a route point (70 a polyline point, but macTAK draws no polylines yet).

**The port**, in `MacTAKComms/MissionPackage/`:

- `MissionPackageBuilder.swift`: the builder, `CompressionTask.compress`, and `MissionPackageFileIO.save`, which runs off the caller's thread and returns the manifest with its last saved path set.
- `MissionPackageListGroup.swift`: the group, its two kinds of item, and the adapter.
- Additions to the manifest: remarks, rename, add, remove, sizes, and 5.5's equality.
- `FileInfo.sha256sum` and `readFile()`.
- `ZipFileWriter` now streams into a file: an entry is read and deflated 1 MB at a time, then its local header is patched. Its memory mode stays for G4.5b's plain zips.
- `MapItems`:
  - `packageEvent`: a marker as Send writes it, a route as 5.5 writes it, a line in the unit style;
  - `packageDescription` and `routePointCount`.
- `FileOverlays.contentInfo(path:)`: `FileOverlayContentHandler`'s title (the file name), content type and visibility.
- **App wiring.** The app wires these into the package environment, running each call on the main thread (`MacTAKApp.onMain`).

**Not as 5.5:**

- **Contacts.** A contact has no CoT here, since macTAK doesn't keep a contact's event, so it is skipped with "Failed to find MapItem". Its row still describes it.
- **Content handlers.** Only the File Overlays answer for a file. 5.5's other handlers (GeoPackage, imagery and the rest) answer as their imports grow one.
- **Zip files.** 5.5 copies a zip file to a tmp directory on the same root before adding it, an Android storage quirk. Here it is read where it is.
- **Hashtags.** 5.5 copies the remarks' hashtags onto each item; macTAK has no hashtags yet.
- **Progress and cancel** come with c2's dialog. The list's caches (`missionPackageListGroupCache`) aren't ported: the list is rebuilt from the store.

**Gate:**

- **`MissionPackageExportTests`** (7 tests):
  - contents added as 5.5 adds them;
  - a file named by its path's MD5, with what its handler says;
  - a group modified until rebased;
  - the streaming writer, read back by `ZipArchive` and tested clean by Info-ZIP's `unzip -t`;
  - the builder's zip, warnings, copied CoT, and a failed build leaving the old package;
  - **the round trip:** a package built from a marker, a route, a range and bearing line from the marker, a KML and the marker's attachment is saved, stored under the callsign with its sha256, listed, and not extracted by its own watcher. Imported on a second map through the Import Manager's task, the marker, route and line (tied to the marker again), the KML and the attachment all come back;
  - a rename deleting the old file, and a failed save's toast.
- **A/B:**
  - with the builder given no CoT, the round trip loses the marker, route and line (3 checks fail);
  - without the row written before building, the saved package isn't recorded (the gate fails).
  - The order itself (row before zip) isn't A/B'd: the watcher waits a settled second before it looks, and the row is written within it.

## G4.5c2 as built (`g4/data-packages-list`)

5.5's Data Packages list. Read from the `missionpackage` package: `ui.MissionPackageMapOverlay`, `MissionPackageHierarchyListItem`, `MissionPackageFileHierarchyListItem`, `MissionPackageMapItemHierarchyListItem`, `MissionPackageEditDialog`, `MissionPackageAdapter`, `HierarchyListUserMissionPackage`, `export.MissionPackageExportMarshal` and `MissionPackageExportWrapper`, `MissionPackageReceiver` (`SAVE`, `UPDATE`, `DELETE`, `uiAdd`, `uiRemove`, the size thresholds), `api.MissionPackageApi`, `DisplayMissionPackageToolCallback`, the tasks (`DeleteFileTask`, `ExtractFileTask`, `ExtractMapItemTask`, `RemoveContentsTask`), `MissionPackageUtils` (`getIconURI`, `getColor`, `abbreviateFilename`, `getDefaultName`) and the layouts and strings.

**What 5.5 does.**

- **The list** (`refreshImpl`, order 4 in the Overlay Manager): the store's saved packages still on disk. A package modified here and not yet saved is kept as it is. Of two packages with one uid, the newer file wins. A package whose file went leaves the list. A package's row: its name; "user (abbreviated to 15), N items"; the modified icon while modified; its size, light grey, yellow (`0xFFFFFF66`) from a third of the 20 MB no-go limit, bold red (`0xFFFF6666`) from two thirds (`(long)(float)nogo × 1F/3F`, 2F/3F). Its buttons: Save while modified, Send when it has items and isn't modified, Delete. The list's header: Download and the transfer log, Create (+), and Save All while any package is modified. A package's header: Edit, Save, Add, and Delete (Multi-Select or Lasso).
- **Contents.** A map item on the map is listed as its item: its title, icon, point, eye. One not on the map is listed by its CoT in the package: the contact callsign ("Map Item" when the callsign is the uid), the point to pan to, the icon (`getIconURI`: a type map, a 2525C or Spot Map iconset path, else the icon filters) and colour (`color/argb`, `color/value`, `strokeColor/value`, `link_attr/color`, else white). A file row has its size, an eye that is its content handler's and writes the content's `visible` parameter (so the package becomes modified), and Open when something opens it. Content not on the device shows "Not Found" and an Extract button.
- **Filters and search.** FOV and Self-Authored test a content's map item, or a file's attached item; a row with no such item is dropped while either is on, and a package left empty is hidden only then. Search matches a package's name or user, a file's name, or a map item's title.
- **Create (+)** and a package's Add: "Select Items", tiles Map Select, File Select and Overlays, with "Include attachments in the data package". File Select ("Select Files to Import") adds the files to the package, importing those the app doesn't have; none toasts "No Files Were Selected to Import!". Overlays opens the Overlay Manager in a select mode: "Select Items", Done always shown, only what can go into a package (map items not machine generated (`how` `m-…`), not team members, not never-CoT; lists of them; file sources (all their files); file rows; not GeoPackages, Network Resources, features or packages). Done exits, adds to the package (unsaved) or goes on to New or Existing, then opens the list at the package. Nothing exportable posts "No selected items support Data Package export".
- **New or Existing** (`MissionPackageExportMarshal`): "Choose New or Existing Data Package" with the attachments box (unchecked from Create's file and Overlays paths). New asks "New Data Package Name": "DP-<callsign>" made unique, 64 characters, file-name characters only. Blank toasts "Data Package name cannot be blank."; a name whose file is there toasts "Data Package <name> already exists.". The package is built and saved, then the list opens ("Failed to create Data Package" otherwise). Existing lists the saved packages, one per name (the newer), by name, with size and "N Map Items, M Files"; none toasts "No Data Packages available". The chosen package takes the items, always with attachments (`MissionPackageApi.Update` sets includeAttachments), and the files, and is saved.
- **Adding** (`addMapItems`, `addFiles`): with attachments on, a map item's files in `attachments/<URL-encoded uid>/` go with it (a route's: its points'), and "Added N attachments for selected map items" is posted. A file goes to the first event handler that takes it (attachment, shapefile with its members marked ignored, then any file). The package itself is refused ("Cannot add Data Package to itself: <name>"), and so is a file it has ("Data Package already contains file with name: <name>").
- **Auto-import** (`importFile`): not an image (`ImageFileFilter`), and not a file a content handler has. A resolver of the content's `contentType` imports it at once (hidden when `visible` is false). Otherwise the resolvers that match, after each filters the others: one imports, several are offered ("Select Desired Import Method for <name>") and the chosen one's content type is written to the content.
- **Delete a package:** "Delete Data Package?". Leave Contents removes `tools/datapackage/files/<uid>` and deletes every package file with that uid ("Deleting Data Package…"). Remove Contents, after "Confirm Delete", first removes each item from the map and each file from the app and the device (`RemoveContentsTask`). Multi-Select's delete of packages asks once per transaction ("Delete Contents"): Yes removes contents, No leaves them.
- **A content's Delete** ("Confirm Discard"): "Remove from map" (unchecked) and "Remove from package" (checked). From the package changes the package only ("Removing item from package…"). From the map takes a map item off the map, or a file's overlay out of the app and the file off the device.
- **Extract** ("Extract File" / "Extract Item", with the size, and for an item its callsign, uid, location, type and how): a file is written back to its local path, then auto-imported. An item's CoT is imported from the package. A failure shows "Failed to process Data Package" with the reason.
- **Edit** (`MissionPackageEditDialog`): Name (file-name characters), Remarks ("Enter description and #hashtags here"), "(N Map Items, M Files)" unless empty. An empty name toasts "Please specify a name for the Package". A changed name is made unique among the saved packages and set without moving the file (`setName(name)`). Changed remarks are set.
- **A file row's click:** Not Found extracts. Otherwise: its handler's go-to; an image shown; a file a resolver takes imported; else the attached item's attachments, or the file opened. Its long press shows "Data Package File": name (abbreviated to 40), type, size, date (`dd MMM yyyy HH:mm:ss` UTC), Compute MD5, path.
- **The receiver:** a package extracted and kept (`ImportNoDelete`) is added to the list, posting "Data Package added: <name>" (or "updated"). A package file deleted from `tools/datapackage` leaves it, with its unzipped files. Notices go out titled "Data Package".
- **The Data Package tool** (action bar `missionpackage`, `MISSIONPACKAGE`) opens the Overlay Manager at the list as its root (`navigateTo`, `isRootList`), so it shows even when empty and its + creates the first package. In the Overlay Manager's own root an empty list is hidden (`hideIfEmpty`).
- **Closing** the Overlay Manager with packages modified asks "Discard all unsaved changes?": Yes discards, No saves them all.

**The port:**

- `MacTAKComms/MissionPackage/DataPackages.swift`: the list (refresh, rows, the CoT of items not on the map read once per package file), save and Save All, adding, auto-import, delete, remove, extract, a file row's eye and go-to, the edit dialog's checks, and the helpers (`lengthString` as `MathUtils.GetLengthString`, `abbreviate`).
- `DataPackageExport.swift`: the export wrapper, New (`build`), Existing (`existingPackages`) and Update.
- `MissionPackageFileIO`: `listed` (uiAdd) and `removedPackage` (uiRemove) hooks.
- `MissionPackageManifestAdapter.adapt` now writes a map item's name into the manifest's own content too. 5.5's list item holds that content, so the two stay equal; without it, removing an item from a package found nothing (the removal test fails).
- `MissionPackageExtractor.extractFile` and `extractCoT`.
- `OverlayTree` (`MacTAKCot`): the Data Packages node (`DataPackageList`, `DataPackageEntry` in `DataPackageRow.swift`), its rows, filters and search.
- `OverlayManager`: package and content visibility and delete, `isPackageExportable`, `packageExportTree`, `packageExport`, `removeMapItem`. `FileOverlays.paths(ofType:)` is a file source's files. `MapItems.routePointUIDs`.
- The Data Package tool: a toolbar button and File › Data Package. They open the sidebar's list, scrolled to, and keep it shown while empty until the app quits.
- The app: `DataPackagesUI.swift` (the dialogs), the rows and buttons in `OverlayManagerView.swift`, the `.dataPackage` select mode, and the wiring in `MacTAKApp.swift`. The discard prompt runs at quit (`applicationShouldTerminate`). An item's 2525C icon is the map's own symbol (`MapMarkerSync.symbolIcon(forType:)`).

**Not as 5.5:**

- **Map Select** landed in G4.5c3. **Send, Download and the transfer log** are greyed out until G5; **Lasso** until G4.5e.
- **Header buttons.** The Overlay Manager here is a sidebar tree, so a package's header buttons (Edit, Add, Save, Delete Contents) are in a menu on its row, and a file's long press is its context menu.
- **The discard prompt** asks at quit: the sidebar's Overlay Manager is never closed.
- **Images and attachments.** macTAK has no image viewer or attachments gallery: an image, or a file with no handler, opens in the system's app, and an attached item's attachments open as its folder.
- **Hashtags:** macTAK has none yet.
- **User icon sets** in `getIconURI` come with G4.6. The 2525C icon is the engine's rendered symbol, not 5.5's asset PNG.
- **Progress dialogs:** 5.5's tasks show one; these run in place, the zip off the main thread.
- **Include attachments** isn't kept across launches, as in 5.5 (`MissionPackageViewUserState`, defaulting to on).
- **Content providers and `childUIDs`:** no macTAK item has children.

**Gate:**

- **`DataPackagesTests`** (11 tests):
  - a new package built, saved, listed, with the marker's attachment; its unique name; blank and existing names refused; the name filter;
  - an existing package taking items with attachments, and saved;
  - a package's own select adding without saving; refresh keeping it modified; "Failed to update Data Package";
  - saving rebasing the package;
  - the package itself and a file it has refused;
  - removing from the package only, or the content only;
  - Leave Contents and Remove Contents;
  - extracting a missing file and a map item, and the item's prompt;
  - the edit dialog's checks and unique name;
  - the tree's rows, an item not on the map listed by its CoT, and the empty list shown only once the tool opened it;
  - sizes, thresholds, abbreviations and the export merge as 5.5 has them.
- **`OverlayManagerTests`**: the select's filter (a machine-generated marker left out, each item once).
- **A/B:**
  - without the rebase after a save, 2 tests fail (the package stays modified);
  - without the manifest's named content, the removal test fails.

## G4.5c3 as built (`g4/map-select-tool`)

5.5's map select, read at the pin: `missionpackage.MapItemSelectTool`,
`map_item_select_tool_view.xml`, `MissionPackageMapOverlay.startMapSelectTool`,
and `MissionPackageReceiver` (`MISSIONPACKAGE_MAPSELECT`, `findMapItem`).

**What 5.5 does.** Create or a package's Add opens "Select Items". Map
Select starts `MapItemSelectTool` with the callback
`MISSIONPACKAGE_MAPSELECT` and, for a package, its `MissionPackageUID`.
The title is "Add to " and the package's name, or "Data Package". Multi-
select is the default. The prompt is "Tap to select/deselect map items."
The panel has the title, Clear, Done, the selected items with a delete on
each row, and a close control. Clear empties the selection. Done ends the
tool and sends the uids. Close ends it and sends none. Back removes the
last selected item, and ends the tool when none are left. A click on an
item toggles it. A click on the ground does nothing. A refused item toasts
"Cannot select this item." Refused: a `spatialdb::` item with no `file`
meta; a uid or type on the disallow lists; an item that has a disallow
key. The package start disallows keys `atakRoleType`, `emergency` and
`nevercot`, and types `b-m-p-s-p-i` and `self`. A shape's centre
(`shapeUID` or `assocSetUID`) selects the shape. An R&B endpoint with
`rabUUID` selects the line. Each selected item gets a highlight marker,
`asset:/icons/outline.png`, not clickable. The receiver maps each uid
through `findMapItem`: a route waypoint (`b-m-p-w`) becomes its route;
a shape centre becomes its shape. No item left toasts "No map item
selected" and opens the list. With no package uid, the list opens and
New or Existing runs, with the attachments choice from "Select Items".
With a package uid, the list opens at the package and the items are
added, unsaved, with that attachments choice.

**The port.**

- `MacTAKComms/Map/MapItemSelectTool.swift`: the selection, the package
  disallow lists, toggle, Clear, the row delete, Back, Done and close.
  `MapSelectLookup` names the item a uid is: a route, an R&B line, a
  marker, a contact, or this client. A waypoint (`b-m-p-w`) is its route.
- `MapTools` runs map select as one more tool. A route point stays a
  route point for it; the other tools still take that point as the ground.
- The app: Map Select starts the tool with "Add to " and the package
  name, or "Data Package". While it runs, a route line and an R&B line
  go to the tool. The panel (`MapItemSelectView`) sits over the map.
  Done with a package opens the list and `addMapItems` with the
  attachments choice from "Select Items". Done with no package opens the
  list and New or Existing. Close, or Done with nothing selected, toasts
  "No map item selected" and opens the list.
- Each selected item gets 5.5's `outline.png` (50×50), copied from the
  pin into `dev/g2/render/resources/assets/icons`. The highlight is not
  a click target of its own: a click on it is a click on the item.

**Not as 5.5:**

- **Shapes.** Centre points and `shapeUID` come with G4.5d and G4.17.
- **Contacts.** A contact with a role is refused (`atakRoleType`), as
  5.5 refuses it. A contact has no package CoT here (G4.5c2).
- **Features.** A file-overlay feature is refused. 5.5 refuses a
  `spatialdb` item with no `file`, and its tool still notes vector
  features as unfinished. A feature is not a package map item here.
- **R&B ends.** A line's end fixed on the ground is an Overlay Manager
  row, not a map marker. A click on the line selects the line.
- **The panel** is over the map. 5.5 shows a drop-down. Back is a
  button; the Mac has no Android Back key.
- **Allow lists.** The package start sets none, so the port keeps the
  disallow lists only.

**Gate:**

- **`MapItemSelectToolTests`** (9 tests): toggle; the ground; self, SPI
  and the three disallow keys refused; a feature refused; a waypoint as
  its route; Clear, the row delete and Back; Done keeps the uids and
  close drops them; Done with nothing selected; the lookup's waypoint
  and a marker's `emergency` key.
- **`MapToolsTests`**: starting map select ends the running tool, and a
  route point stays with map select.
- **`make test-app`:**

```text
Test Suite 'MapItemSelectToolTests' passed at 2026-12-30 20:58:52.620.
     Executed 9 tests, with 0 failures (0 unexpected) in 0.002 (0.003) seconds
Test Suite 'MacTAKCommsTests.xctest' passed at 2026-12-30 21:01:55.823.
     Executed 552 tests, with 1 test skipped and 0 failures (0 unexpected) in 295.725 (295.817) seconds
```

- **Hand check:** `make app` built `build/MacTAK.app`, and the bundle
  carries `assets/icons/outline.png`. The app launched. The click path
  was not driven: assistive access and screen capture were denied, so
  the panel, the outline and Done into a package still need a look.

## #334 as built (`g4/elevation-sources`)

**The fault:** with the bundle's 3DEP GeoTIFF (`sf-3dep-13.tif`) and a
user's DTED both attached, the NAIP square drew walls and wedges along its
edges and patches of coarser imagery. It depended on the view, appeared
when DTED loaded while the app ran, and logged no GL errors. Found during
G4.5c2's hand check.

**The cause:** macTAK never set the terrain renderer's elevation, so the
engine used its default (`ElMgrTerrainRenderService.cpp`,
`createDefaultElevationSource`): one CLOD over every attached source, where
each terrain tile takes the data that best fits its own level of detail.
Measured with the fixtures (the same plane; the GeoTIFF read as ellipsoid
heights, so ~34 m above the DTED's): straight down on 37.79N 122.45W, the
mesh was at 549.9 m at 5 m a pixel (the GeoTIFF) and at 513.9 m at 150 m a
pixel (the DTED). Neighbouring tiles at different levels took different
sources, and the skirts filled the steps with the imagery's edge.

**5.5:** `ElevationSourcesHandler.refresh` hands the renderer
(`ElevationSourceControl.setElevationSource`) a cascade of every attached
source, in the Elevation layer's z-order, grouped by name, each group
wrapped by `RenderSource` (CLOD and resolution constraints, plus the
low-res path for DTED). In a cascade the first source with data wins, so a
tile takes its heights from one source at every level.

**Ported** (`mactak.render.ElevationSourcesHandler`):

- `refresh` and `RenderSource` as 5.5 has them;
- the z-order is `ElevationSourceDataStore`'s with nothing saved:
  `SourceTraits` (DSM, tiles, DTED, SRTM, then the rest; then finest
  resolution; then name), each name at its first place;
- started once the view is up, in `WindowApp` (the app) and `RenderSmoke`;
  refreshed on every attach and detach (`OnSourcesChangedListener`, as the
  data store's content-changed event in 5.5); stopped
  (`setElevationSource(null)`) before the view stops and the sources
  detach, as `onDestroyImpl` does (G2 trap #73).

**Not ported, for want of an Elevation Manager:** a saved z-order, hidden
sources, and the terrain cache (`elmgr.terrain-cache.dir` unset, so the
CLODs cache nothing, as before).

**What it means:** the bundle's GeoTIFF is "the rest", so DTED comes first.
Where DTED has data the terrain is DTED's 90 m, not the bundle's 10 m, as in
5.5 with no order saved. Height queries (`ElevationManager.getElevation`)
still take the finest data, so inside the square a height reads 3DEP's
while the mesh is DTED's, as in 5.5.

**Gate:** `dted.sh`'s `mixed-near` and `mixed-far` legs: the cell at start
and `sf-dem.tif` by `--elevation`, straight down at 5 m and 150 m a pixel.
The new `--expect-terrain-height 550,msl` must find the mesh at the cell's
height both times. On main, `mixed-near` fails (549.9 m, want 517.7 m).
A/B: without the `setElevationSource` call it fails the same way. The
`live` leg still passes, so a cell added while running still rebuilds the
terrain through the cascade's listeners. On CI it failed once in two runs
on this branch (the cell's height read right, the mesh stayed at 0 m),
never on main and never locally (16 runs under load, and with a small
heap); its log now says how many listeners the watcher's report reached,
to tell whether the renderer was among them if it happens again. The
handler's exit crash is trap 3. `elevation.sh`, the other render
checks and the G2 exit run pass.

## #336 as built (`g4/tilt-limit`)

**The fault:** holding an option-drag upward tilted the camera past the
horizon; the imagery disappeared and did not come back on tilting back
down. Found by hand on main (430fef0).

**The cause:** `InputBridge.tiltAt` passed every step to the engine with
no limit. 5.5's `MapTouchController.onScale` clamps each tilt step to
`MapView.getMinMapTilt()` (0) and `getMaxMapTilt()` (75 degrees, or 89
with the perspective camera), and tilts toward the horizon with
`CameraCollision.Abort`, away from it with `AdjustFocus`.

**The fix:** `tiltAt` is that code: the same clamp and the same collision
choice. `GoTo.maxMapTilt()` (already 5.5's `getMaxMapTilt`) is shared, with
`GoTo.MIN_MAP_TILT` for `getMinMapTilt`. With the tilt held below the
horizon, the state where the imagery went is unreachable, as in 5.5; why
the imagery did not come back from past the horizon is not looked into,
since 5.5 never gets there.

**Gate:** `input-bridge.sh`'s new check: 150 one-degree option-drag steps
up must stop at 5.5's maximum, and the same steps down must bring the tilt
back to 0 with ground under the centre. On main it fails (the camera ends
at 150 degrees); with the fix it stops at 75.

## Traps

- **1 — one feature renderer deleted another's still-mapped buffers**
  (#298). `GLBatchGeometryFeatureDataStoreRenderer3` keeps the buffers it
  stops using in one discard list per render context, shared by every
  feature renderer, and `draw()` deletes the whole list after unmapping
  only its own queued buffers (G3 trap 20 and patch 42). With a
  GeoPackage's renderer beside the file overlays', one renderer deleted
  a batch the other had received mapped and not yet drawn; the owner's
  `drawImpl` then unmapped a deleted name: `GL_INVALID_OPERATION`, "Buffer
  is not mapped" on ANGLE (`glUnmapBuffer`, found with
  `MACTAK_GL_DEBUG=2`). It failed CI's GeoPackage renders on frame 3 in 4
  of 5 runs (`geopackage.sh`, `feature-details.sh`); the dev Mac
  reproduced it 2 runs in 3 under full CPU load once, then 0 in 6
  patched and 0 in 6 unpatched, so the local A/B is inconclusive and CI
  is the evidence. Fix: `../g1/patches/featurerenderer-unmapped-discards-only.patch`
  deletes only the listed buffers that aren't mapped (`glIsBuffer`,
  `GL_BUFFER_MAPPED`) and keeps the rest listed until their renderer has
  unmapped them, in `draw()` and `release()`. In 5.5 nothing checks GL
  errors, so it was a silent bad call there.
  `geopackage.sh` now keeps each leg's whole render log beside its image.
- **2 — feature clicks ran before the layers had settled** (2026-12-06).
  `feature-details.sh` failed on CI 2 runs in 3 (main at bdb28c4, #330's
  first run), each time differently: the fence beat the GeoPackage line,
  or the crossing line won clicks up to 60 px from where it is drawn. A
  feature renderer hit-tests the batch of its last feature query, and the
  render smoke's settle waits only for some content to show: on a slow
  runner the file overlays' store hadn't drawn yet (no hits at all) and
  the GeoPackages' renderers still answered from a batch queried before
  the camera settled, though their pixels were already right. Reproduced
  locally with `--settle 0 --frames 1` (3 runs in 3, as CI's main run);
  with 10 s of settle, or in either order of 5.5's deep-query map, the
  hits were all right. Fix: before its clicks, `RenderSmoke` renders until
  every store's raw hits at the points (`FeatureHits.rawHits`, which makes
  no map items, so 5.5's newest-item order is untouched) are unchanged
  for 1.5 s and 3 polls of 4 frames, and fails after 30 s. A/B with
  `--settle 0 --frames 1`: without the wait 7 checks fail; with it the
  gate passes, 5 runs in 5, settling after 120–128 more frames.
- **3 — an elevation-manager listener aborted the JVM at exit**
  (2026-12-07, #335). `ElevationSourcesHandler` is the first macTAK code
  to register an `ElevationSourceManager.OnSourcesChangedListener`. The
  JNI keeps its native forwarder in a static list
  (`jelevationsourcemanager.cpp`, `listeners()`), and at process exit that
  list's destructor runs `CallbackForwarder::~CallbackForwarder`, which
  calls into a JVM that is already gone: SIGABRT, exit 134. Android never
  runs those destructors; a macOS process does, on any `System.exit` that
  skips the handler's `stop()`. `gdal-network.sh`'s hostile-VRT leg exits 1
  on purpose before teardown, so it died with 134 instead: 4 runs in 4
  locally, and on CI. Fix: the handler registers a JVM shutdown hook that
  removes the listener (hooks run before the native destructors), and
  `stop()` takes the hook away again. With it the test passes, 3 runs in 3.
- **4 — terrain hit tests read the list from one update earlier**
  (2026-12-08, #340). `dted.sh` (`live`, `mixed-far`) and `elevation.sh`
  (DTED leg) failed now and then on CI's ANGLE render job: the ray cast
  at the screen centre hit the terrain mesh at 0 m, where the elevation
  source gave 517.73 m. Diagnostics on #344 cleared the terrain service:
  the failing `live` run fetched every tile with data, stamped with the
  current source version, and handed the renderer L11 with the DTED
  heights. The fault is in `GLGlobe::drawTerrain`: on each terrain update
  it locks the new tiles into the write buffer of its two compute
  buffers and points `offscreen.terrainTiles2` at the read buffer, which
  holds the previous list. The cull then swaps the buffers
  (`tileCullFboReadIdx++`), and nothing re-points `terrainTiles2`. With
  `glmapview.surface-rendering-v2` off (macTAK sets 0, as 5.5 does on
  Android), every `RayCast` inverse falls through to
  `intersectWithTerrainTiles(terrainTiles2)`, and
  `getTerrainMeshElevation` reads it too. When the update that brings the
  heights is the last one before the map rests, the lookups stay on the
  old flat tiles until the terrain changes again, so it flakes with
  timing. Fix: `../g1/patches/glglobe-raycast-newest-terrain-list.patch`
  points `terrainTiles2` at the write buffer, the tiles just locked; that
  buffer is only rewritten at the next update, under the same lock.
  Seen while reading it, not changed: on macOS the CPU cull
  (`cullTerrainTiles_cpu`) never marks a buffer processed (only the PBO
  path's `setVisibleTerrainTiles` does, and `__APPLE__` compiles it out),
  so the cull runs on every frame and the drawn tiles alternate between
  the newest and the previous list.
