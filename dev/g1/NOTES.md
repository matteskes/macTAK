# dev/g1 — G1: JVM host + native JNI glue (macOS arm64)

## State (re-pin — 2026-11-11): the baseline is ATAK-CIV 5.5.1.10; JDK 21 only

`src/` is `TAK-Product-Center/atak-civ` @ `9f6893d` (takkernel 8.30.5),
sparse (CONTRIBUTING.md §Setup). `build-native.sh` builds it with the
38-patch 5.5 series (3D Tiles left out), the kernel jars come from
`kernel/build-kernel-jars.sh` instead of the 0.59.1 transplants, commo
is 5.5's with QUIC on ngtcp2 (`fetch-ngtcp2.sh`, `make test-quic`), and
`atak-headless` runs the whole 5.5 stack in one JVM on JDK 21. How it got
here, step by step, with its traps: `dev/spike/g55/NOTES.md`. Sections
below this one describe the 4.6 build they were written for; file paths
and patch names still hold unless g55's §What's here says they moved.
New G1 traps continue this file's numbering.

## State (G1): M1–M4 DONE — G1 exit criteria met: engine + comms in one JVM, CoT in/out persisted to the engine's tracks DB, offline layers open; witnessed on OpenTAKServer (TCP + SSL) and hermetically in CI

`dev/g1/build-native.sh` now produces **two** dylibs:

- `libtakengine.dylib` — the G0 core engine (9.7 MB, no JNI exports)
- `libtakenginejni.dylib` — the JNI glue (`engine/src/main/jni`, 1.2 MB,
  1114 `Java_*` exports + `JNI_OnLoad`)

and proves the G1 premise with canary 3/3 (`dev/g1/smoke/run.sh`): a real
JVM (Zulu 8) does `System.load` on both, then drives
`DatabaseImpl.openOrCreate → CREATE/INSERT/SELECT` through the full stack
Java → JNI glue → C++ Database2 → sqlite → Java and reads back **42**.

```text
[smoke] java 1.8.0_512 (OpenJDK 64-Bit Server VM)
[smoke] libtakengine.dylib loaded (core, no JNI exports)
[smoke] libtakenginejni.dylib loaded (JNI_OnLoad ran)
[smoke] DatabaseImpl.openOrCreate ok (JNI -> C++ Database2 -> sqlite)
[smoke] SELECT 41+1 through the JNI stack = 42
[smoke] PASS: engine loads and runs in-process from the JVM
```

## How the JNI target is built (wrapper, inside build-native.sh's heredoc)

Upstream already ships a macOS JNI build config (`src/main/jni/cmake/
{Common,MacOSSources}.cmake` — the TAKX pattern: glue as a separate
`takenginejni` shared lib linking the core). The wrapper mirrors upstream's
APPLE assembly and then applies the same G0 substitutions:

- sources from upstream lists, minus **`c3dt/`** (3D tiles/GLTF — later
  rung). ~~Minus `vsi_jfile.cpp` + `jvsijfilefilesystemhandler.cpp` (GDAL
  VSI API drift)~~ — `vsi_jfile.cpp` rejoined 2026-11-09 via
  `patches/vsi-jfile-gdal3-api.patch` (G2.4 b.1a, `dev/g2/NOTES.md`); the
  companion TU never existed at the pin.
- defs: upstream macOS (`RTTI_ENABLED`, `TE_GLES_VERSION=3`) minus
  `SQLITE_HAS_CODEC` (SQLCipher rung)
- includes: work-copy `cpp/` + `jni/`, Homebrew, khronos, stl-soft,
  tinygltf overlay, plus **`dev/g1/jni-include`** (pinned javah output)
  and **`dev/g1/jdk-include`** (pinned zulu-8 `jni.h`/`jni_md.h` — keeps
  the native build JDK-free)
- links: `takengine` + GLES stub + **`/opt/homebrew/opt/sqlite/lib/
  libsqlite3.dylib`** (full path — see the sqlite trap below) + gdal +
  minizip (+ libkml→minizip rename defs, same as core)

### Pinned javah headers

The jni TUs `#include` generated headers (`jdatabaseimpl.h`, …) that
upstream's gradle `javah` task emits. They are a **committed, pinned
artifact** here (`dev/g1/jni-include/`, 78 files) generated exactly like
upstream (`gradle/javah.gradle`: `javah -o <header> <classes...>` per
`javah.properties` line, so multi-class entries concatenate):

```bash
dev/g1/gen-jni-headers.sh        # needs zulu-8 + mavenLocal jars
```

Regenerate ONLY at an engine version bump (bump `TAKKERNEL_VER`, publish,
run, commit the diff). This keeps the native build hermetic — no JDK, no
gradle, no mavenLocal in CI's native job.

## Traps found on the way (do not rediscover these)

1. **Two sqlite3 runtimes in one process = SIGSEGV.** Linking bare
   `sqlite3` resolves to `/usr/lib/libsqlite3.dylib` (system), while
   `libspatialite` (which core calls via `Databases_openDatabase →
   spatialite_init_ex` at every db open) is built against Homebrew sqlite.
   The mixed pair crashed in `findElementWithHash` (spatialite registering
   SQL functions on a foreign sqlite handle). Fix: pin
   `/opt/homebrew/opt/sqlite/lib/libsqlite3.dylib` by full path in BOTH
   targets so the whole process shares one runtime. Symptom signature:
   crash on first `DatabaseImpl.open*`, stack
   `spatialite_init_ex → sqlite3_create_function_v2 → findElementWithHash`.
2. **`set -o pipefail` + `grep -q` is flaky**: grep exits on first match,
   nm eats SIGPIPE (141), pipefail turns a passing check into a failure.
   Use `grep ... >/dev/null` in pipeline guards. **Guard (2026-11-11):**
   `dev/check-pipefail-grep.sh` (`make lint`, CI's lint job) fails a
   pipefail script that pipes into `grep -q`/`-m`
   ([g55 trap 3](../spike/g55/NOTES.md)).
3. **`System.load` needs absolute paths**; `run.sh` resolves its dist dir.
4. **rsync flattens `src/main/` into `build/engine/`** (trailing-slash
   copy): the glue lives at `build/engine/jni`, not
   `build/engine/src/main/jni`.
5. **Staging must precede the smoke canary** — run.sh loads from
   `native-dist/`.
6. **`EngineLibrary` is benign at `JNI_OnLoad` time**: the glue's
   `JNI_OnLoad` FindClasses `com/atakmap/map/EngineLibrary` (resolved from
   the engine jar on the smoke classpath); its `<clinit>` catches its own
   native-load failure, so class init never blocks the load. Its lib list
   (`takengine`, `takenginejni` last) is the desktop load order.
7. **Android-only paths in the glue are properly guarded** (`spatialite_init`
   and `__android_log` behind `#ifdef __ANDROID__`) — desktop-safe as-is.

## Smoke runtime contract (dev/g1/smoke/)

`run.sh` needs the takkernel jars that `dev/g1/kernel/build-kernel-jars.sh`
builds from `src/` into `dev/g1/kernel-dist`, put in order by
`dev/g1/kernel/classpath.sh` (`make kernel-jars`). Before the 5.5 re-pin
it took them per jar from mavenLocal first, else the committed 0.59.1
transplants; that order is gone (issue #150). The
android-port jar provides `android.*` stub signatures the engine jar's
signatures reference; the happy path never constructs a stub body (any
engine-side failure would surface as a confusing "Stub!" — stay on the
happy path when diagnosing).

CI: `native-engine` gained only a Zulu-8 setup step (the build needs no
JDK; the smoke does). `build-native.sh` still runs verbatim.

## Follow-ups (after G1.1)

- `atak-headless` CLI skeleton (`--connect`) — landed as G1.2 (below);
  extended by G1.3 (`--layer`) and G1.4 (tracks DB + exit demo). FTS
  round-trip traps (port-role swap 8087/8089, handshake-before-
  registration, restart FTS container between runs) are catalogued in
  `dev/spike/g0/pathway-a.md`.
- c3dt rejoins at the ttp-dist rung (the VSI TU already has, G2.4 b.1a);
  SQLCipher at the encryption
  rung; core install_name stays build-absolute (native-dist is built and
  consumed on the same machine — revisit if dylibs ever ship cross-machine;
  [issue #152](https://github.com/matteskes/macTAK/issues/152)). **Since
  resolved:** the engine's install name is `@rpath/libtakengine.dylib`, and
  the app bundle's natives are relocated as a set (§G1.32).

## G1.2 — atak-headless: CoT round-trip (commoncommo build + streaming iface)

Build: `bash dev/g1/build-commo.sh` stages the comms stack into
`native-dist/` (`libcommoncommo.dylib`, `libcommoncommojni.dylib`,
`jcommoncommo.jar`) from the local commoncommo tree +
`patches/commo/*.patch` (-p1, relative to the copy root — keep separate
from the -p3 engine patches). Runtime: `dev/g1/headless/atak-headless`
(compiles HeadlessCLI.java on the fly, Zulu 8); live round-trip smoke:
`dev/g1/headless/run.sh` (two clients against any plaintext-CoT TAK
server; `TAK_HOST`/`TAK_PORT`, default 127.0.0.1:8087).

### Diagnostics (patches/commo/0001-diag-socketRead-errno.patch)

Five WARNING-level `[commo-diag]` probes in commo: socketRead
(errno + local port), closeSocket (local port; `platform.cpp`'s other
`::close(fd)` is Android-only netlink code, never built here), sendBroadcast
(type + ups), the io-tx queue check (q/blocked/doTx), and the io-tx write
(w/r). Regenerate from the generator repo `g1-commo-gen` (pristine
core/impl + insert.py; patch must be a scoped `git diff -- core/impl`).

### Traps found on the way (do not rediscover these)

Continuing G1.1's numbering (these are traps 8–12):

1. **commo fires `interfaceUp` BEFORE the context enters its sendable
   `upContexts` list** (streamingsocketmanagement.cpp: fireInterfaceChange,
   then insert). A broadcast sent inside the interfaceUp callback iterates
   zero contexts — broadcastCoT returns success while queueing nothing,
   and no byte ever reaches the wire. Diag signature: `sendBroadcast
   type=0 ups=0` and no `io-tx` lines. Fix in HeadlessCLI: never send
   from the callback; a sender thread announces presence on a 2 s
   heartbeat (mirroring ATAK's SA cadence) starting 500 ms after
   iface-up, and the marker rides the first send window.
2. **The generator must own its BASE path**: insert.py once pointed at a
   stale `/tmp/gt` copy while every retry reset the pristine repo —
   inserts piled up on already-patched files (the close-sites assert saw
   4 instead of 2). Keep generator + tree in one repo and
   `git checkout -- core/impl` before each run.
3. **brew protoc ≥27 no longer emits C++11** — pb objects are
   precompiled at -std=c++17 (build-commo.sh) so the 2016 core can stay
   C++11. Related: ld64 records only libs that resolved a symbol, so
   protobuf's absl deps are swept explicitly on the link line.
4. **install_name_tool invalidates the linker signature** — ad-hoc
   codesign after every install_name change (arm64 refuses unsigned
   dylibs).
5. **A TAK server does not reflect a client's own events back to it.**
   The original one-client `run.sh` passed only because FreeTAKServer
   sends a welcome GeoChat (`b-t-f`) and echoes the sender's marker;
   OpenTAKServer does neither (`received=0` → FAIL, while the bytes were
   on the wire and visible to other clients). A round-trip proof needs a
   second client: `run.sh` now runs A (listener) and B (presence +
   marker) and asserts each saw the other.

### Round-trip contract (verified)

`run.sh` passes when: both ifaces up, B's presence + marker tx'd (commo
diag shows full-size `io-tx write w=N r=N`), A logged
`contact-added <B>` and received B's marker (`uid="<B>-m1"`,
`a-f-G-U-C`), B received A's presence (`t-x-a-t-a-k`). Verified against
**OpenTAKServer** (`steintak`, tcp/8088, 2026-11-03): 12 s run → A
`received=7` (6 presence + marker), B `received=7`, each side
`contact-added` the other. Earlier one-client form verified against
FreeTAKServer (container, host network, tcp/8087): received=2 (welcome
chat + echoed marker). Restart the FTS container between sessions for a
clean contact list; OTS needs no reset.

## G1.3 — atak-headless --layer: offline vector layers (engine feature stack)

`atak-headless --layer FILE` is the roadmap's "offline map layer opens"
criterion, minus the GL: the engine's **native OGR feature provider**
parses the file, the **native `PersistentDataSourceFeatureDataStore2`**
persists it (feature-set databases under `--layer-db DIR`, exactly what
ATAK's overlay manager does on Android), and `FeatureDataStore2` cursors
read it back. Runs on the engine stack (`build-native.sh`), not the comms
stack — the launcher picks the entry point from the first flag
(`--layer` → `mactak.headless.LayerCLI`, else `HeadlessCLI`).

```text
dev/g1/headless/atak-headless --layer FILE [--layer FILE ...] [--layer-db DIR]
                              [--expect-features N] [--quiet]
```

Canary (`dev/g1/headless/test/layer.sh`, a `native-engine` CI step after
`build-native.sh`): the committed `test/fixtures/sf-landmarks.geojson`
(3 points, 2 lines, 3 polygons) plus, when `ogr2ogr` is on PATH (it is —
gdal is a build dep), the same features as **GPKG, KML and shapefile**.
All four PASS:

```text
layer sf-landmarks.geojson             8 feature(s) in 41 ms
set 1    OGR    GeoJSON      sf-landmarks.geojson             8 feature(s)  sf-landmarks.geojson
1 feature set(s), 8 feature(s) in store
  fid 4294967297   set 1   Ferry Building               Point              [37.79550 -122.39370 .. 37.79550 -122.39370]
  fid 4294967300   set 1   Golden Gate Bridge           LineString         [37.80600 -122.47880 .. 37.83240 -122.47500]
  fid 4294967302   set 1   Golden Gate Park             Polygon            [37.76400 -122.51070 .. 37.77420 -122.45310]
…
PASS: 8 feature(s) opened through FeatureDataStore2
```

### Design decisions

- **GDAL driver registration is a macTAK JNI shim.** On Android the
  engine's `GdalLibrary.init()` calls `gdal.AllRegister()` through the
  org.gdal SWIG bindings; Homebrew GDAL ships no Java bindings.
  `dev/g1/jni-extra/mactak_gdal.cpp` (compiled into
  `libtakenginejni.dylib` by `build-native.sh`, export checked in its
  canary gate) exposes the engine's own native
  `GdalLibrary::init(gdalDataDir)` as `mactak.headless.NativeGdal.init`.
  The launcher passes `-Dmactak.gdal.data=$(gdal-config --datadir)`
  (override: `GDAL_DATA`).
- **The provider set is the one ATAK registers**: `new
  OgrFeatureDataSource()` (native `OGR_FeatureDataSource2` + KML/GPX/SHP
  `OGRDriverDefinition2` SPIs); any other GDAL vector driver (GeoJSON,
  GPKG, …) falls through to `DefaultDriverDefinition2`. Nothing is
  registered by the C++ library itself — `FeatureDataSourceFactory` is
  empty until Java registers providers.
- **slf4j is on the engine-side classpath.** The `java`-target
  `com.atakmap.coremap.log.Log` logs through slf4j; `slf4j-api` +
  `slf4j-simple` 1.7.30 (upstream's pin, `gradle/versions.gradle`) are
  committed transplants (Maven Central, SHA-1 verified on fetch); default
  level `warn`, `MACTAK_LOG_LEVEL=debug` for engine chatter.
- **Engine-side Java keeps the `mactak.headless` package** (under
  `headless/src/`) because the JNI shim's symbol name is derived from it;
  the comms-side `HeadlessCLI` stays flat in the default package as
  G1.2 left it.

### Traps found on the way (do not rediscover these)

Continuing G1.2's numbering (these are traps 13–15):

1. **No GDAL drivers unless something calls `GDALAllRegister`.** Symptom:
   `ERROR 4: No driver registered` from OGR and
   `PersistentDataSourceFeatureDataStore2.add()` returning `false` with no
   exception. Nothing in `libtakengine` registers drivers on load; the
   shim above must run before the first provider touches GDAL.
2. **Never call `FeatureCursor.get()` / `Feature.getStyle()` on the JVM.**
   Materialising a `Feature` parses its style, and
   `FeatureStyleParser.<clinit>` builds an `android.util.LruCache` — a
   `"Stub!"` in the android-port transplant (the predicted trap from the
   G1.1 smoke contract, now met for real). Read through the cursor's
   `FeatureDefinition` view instead: `getRawGeometry()` +
   `getGeomCoding()` + `GeometryFactory.parseWkb/parseSpatiaLiteBlob`.
3. **The first engine code path that logs needs slf4j on the classpath**
   — `NativeFeatureDataStore2.finalize` threw
   `NoClassDefFoundError: org/slf4j/LoggerFactory` after a run that had
   otherwise succeeded. The G1.1 smoke never logged, so this stayed
   hidden until M3.

### Known-benign noise

- `WARN … Native FeatureDataStore2 leaked` on close: upstream's
  `PersistentDataSourceFeatureDataStore2.dispose()` destructs its own
  pointer and then calls `impl.finalize()`, which only checks the base
  view's (never-zeroed) pointer. Not a leak; the native object is gone.
- `SQLITE [SQL logic error] no such column: definition_12_063` on GPKG:
  GDAL 3.13 probes the optional WKT2 column of `gpkg_spatial_ref_sys`;
  files written without it log once and open fine.

## G1.4 — one JVM, both stacks: tracks DB + the exit demo

`atak-headless` is now a single entry point (`mactak.headless.HeadlessCLI`)
that loads **all four** dylibs into one process — `libtakengine` +
`libtakenginejni` (engine) and `libcommoncommo` + `libcommoncommojni`
(comms) — with `jcommoncommo.jar` and the takkernel jars on one classpath.
`--layer` dispatches to `LayerCLI.run` (G1.3); everything else is the CoT
endpoint (G1.2), which now persists every received `<event>` through the
engine's `DatabaseImpl` JNI (Java → glue → C++ Database2 → sqlite) into a
tracks DB and prints the newest fix per uid on exit — the roadmap's
"streams positions both ways and plots them in-memory":

```text
atak-headless --connect HOST:PORT [--db PATH] [--cert CLIENT.p12 --ca TRUSTSTORE.p12] ...
headless: track uid=g1-rt-m2uehlair-b     type=a-f-G-U-C callsign=G1-RT-M2UEHLAIR-B    lat=0.000000  lon=0.000000   time=… fixes=8
headless: track uid=g1-rt-m2uehlair-b-m1  type=a-f-G-U-C callsign=G1-RT-M2UEHLAIR-B-M1 lat=37.774900 lon=-122.419400 time=… fixes=1
headless: tracks uids=2 fixes=9 db=/tmp/a.sqlite
```

`--db PATH` persists to a file; without it the engine opens a private
temporary database (`DatabaseImpl.openOrCreate(null)` → `sqlite3_open_v2("")`),
so the exit demo always runs. `run.sh` gives each client its own DB and
asserts A's holds B's presence + marker (from the exit demo and, independently,
by reading the file back with the `sqlite3` CLI) and B's holds A's presence.

`--cert` + `--ca` (the two PKCS#12 files in an ATAK data package; passwords
via `MACTAK_CERT_PASS` / `MACTAK_CA_PASS`, default `atakatak`) switch commo's
streaming interface to SSL with a client certificate — OpenTAKServer's 8089.
`run.sh` passes them through as `TAK_CERT` / `TAK_CA`.

Verified 2026-11-04 against **OpenTAKServer** (`steintak`) on **both**
tcp/8088 and ssl/8089 (two distinct data-package certs also tried): A
`received=9 persisted=9`, B `received=8 persisted=8`, PASS. CI
(`cot-roundtrip.yml`) builds both stacks and runs the same `run.sh` against
`fake-cot-server.py`; `ci.yml`'s `native-engine` job now also builds commo
before the layer canary, since the launcher requires both.

### Design decisions

- **`HeadlessCLI` moved into `src/mactak/headless/`** (git rename) so one
  `javac` compiles one tree against one classpath and there is one `main`.
  `LayerCLI.main` became `LayerCLI.run(String[])`; native loading lives only
  in `HeadlessCLI` (`-Dmactak.native.dist`, engine before comms, core before
  glue per stack).
- **`CotEvent` / `TrackStore`** are the G1.2-era pure-Java pieces ported from
  the `archive/g1-m3-on-javatcp` branch: a DOM parser (XXE-hardened: no
  DTDs, no external entities) for `<event>`/`<point>`/`<contact callsign>`,
  and an append-only `tracks` table with a `(uid, id)` index; `latest()` is
  one `MAX(id) GROUP BY uid` join with per-uid counts. `TrackStore` methods
  are synchronized (commo's rx thread vs. main at exit) and `record` is a
  no-op after `close` so a late callback cannot hit a closed handle. Server
  pings (`t-x-c-t`) are not recorded.
- **The presence is a real self-SA** (`a-f-G-U-C` + `<takv>`, `<contact
  endpoint callsign>`, `<uid Droid>`, `<__group>`, `<status>`, `<track>`),
  not the G1.2 `t-x-a-t-a-k` ping, and `stale` is now in the future for both
  presence and marker (G1.2 had `stale == time`). See trap 17.
- **OpenSSL legacy provider shim** `dev/g1/jni-extra/mactak_ssl.cpp`
  (`NativeSsl.loadLegacyProvider`), compiled into `libcommoncommojni` by
  `build-commo.sh` (the jni Makefile globs `*.cpp`); export + single-libcrypto
  checks added to its canary. See traps 19–20.

### Traps found on the way (do not rediscover these)

Continuing G1.3's numbering (these are traps 16–21):

1. **OpenTAKServer registers an EUD only from a self-SA** — a parseable
   `<event>` carrying `uid`, `<contact callsign>` and preferably `<__group>`
   (`EudHandler.parse_device_info`). Until then the per-client RabbitMQ
   consumer is never started: the socket is up, bytes are accepted, nothing
   ever comes back. The G1.2 `t-x-a-t-a-k` ping with no group (and
   `stale == time`) stopped registering after the server was rebuilt; it had
   passed on 2026-11-03 by luck of server state.
2. **OTS declares a durable RabbitMQ queue per EUD uid, bound to its `cot`
   fan-out exchange, and never deletes it.** A fresh uid per `run.sh` run
   (`g1-rt-<epoch>-a/b`) leaked two bound, unconsumed queues per run; every
   CoT was copied into each until the broker alarmed and blocked all fan-out
   for every client. `run.sh` now uses stable per-host uids
   (`g1-rt-<hostname>-a/b`, `TAK_UID_PREFIX` to override). The `auto_delete`
   fix belongs in OTS; any new real device leaks the same way.
3. **OTS drops every CoT from a uid whose callsign is registered to a
   different uid** — silently (the `cot_parser` worker fails before
   `route_cot`; the sender sees nothing, receivers see nothing from it).
   Reusing `G1RT-A/-B` across different uids triggered it. `run.sh` derives
   callsigns from the uids (`G1-RT-<HOST>-A`). Bisected with a raw-socket
   sender while an `atak-headless` listener watched: identical bytes with a
   fresh callsign pass, with the colliding one fail.
4. **Data-package PKCS#12 is RC2-40** (`pbeWithSHA1And40BitRC2-CBC`, the
   OpenSSL ≤1.1 default OTS and TAK Server still emit); OpenSSL 3 decrypts it
   only with its legacy provider, so commo's `PKCS12_parse` fails with
   `Invalid format for client cert`. Java 8's `KeyStore` cannot re-wrap it
   either (its PKCS12 writer is RC2-40-only; the `keystore.pkcs12.*`
   properties are ignored). Fix: `NativeSsl.loadLegacyProvider()` before the
   first `addStreamingInterface` with a cert (loads `legacy` **and**
   `default` — explicitly loading one provider disables the implicit default).
5. **Two OpenSSL runtimes in one process** (the sqlite trap, again).
   `libcommoncommo` was linking **openssl@4** (`/opt/homebrew/lib/libcrypto.dylib`
   follows whichever `openssl@N` brew linked last) while the JNI glue linked
   the shim's openssl@3 — so the legacy provider loaded into a libcrypto commo
   never called. `build-commo.sh` puts `-L$WORK/shim/lib` first in
   `CORE_CXXFLAGS` (the Makefile's `-L$(TAKTHIRDPARTYDIR)/lib` comes after
   `CXXFLAGS` on the link line) and its canary asserts both dylibs resolve
   `openssl@3/lib/libcrypto`.
6. **commo frames on `</event>` and writes `<?xml …?>\n<event…/>` with no
   trailing newline**; the fake server framed on newlines and prefixed its
   own broadcasts with an XML prolog. Relayed events arrived glued to the
   next prolog (`Invalid CoT message received from stream`, pre-existing on
   main), and once that was fixed the leftover `\n` before the server's own
   prolog still broke libxml2 (a declaration must be byte 0).
   `fake-cot-server.py` now frames inbound on `</event>`, drops prologs, and
   sends its own events without one.

### Known-benign noise

- **Old CoT replayed on connect**: OTS's per-uid queue is durable and keeps
  accumulating while the client is away (until `OTS_RABBITMQ_TTL`), so the
  first seconds after connecting deliver whatever arrived since the last
  run. The tracks DB records them with their original `time`.
- `run.sh`'s `nc -z -G` reachability probe is a plain TCP connect, also fine
  for the SSL port.
- `build-commo.sh`'s EXIT trap kills its own process group; a `bash
  build-commo.sh > log` wrapper sees exit 143 even on success (the log ends
  with `comms stack OK`). Pre-existing.

## G1.5 — the `--datapackage` importer

`atak-headless --datapackage FILE.dp` resolves an ATAK data package instead
of hand-feeding flags: `host:port[:proto]` from `preference.pref`'s
`cot_streams` `address0`, the `location_units` callsign, and the PKCS#12
pair (firecrypt `ClientFile`/`CAFile` when present, else the trust-named
file and the other) extracted to a private temp dir. Precedence: explicit
flags > package > defaults; `MACTAK_CERT_PASS` overrides the package's
firecrypt `Password` (default `atakatak` unchanged). Failure → one line +
exit 2.

- `DataPackage.java` (+ `ConnectOptions.java`, the flag/package precedence
  merge described above) is pure JDK (java.util.zip + DOM) — no natives — so
  the canary (`test/datapackage.sh`, a step of the `jvm-tests` CI job)
  compiles them with Zulu 8 and runs javac+java assertions against a
  synthetic package (`test/fixtures/make-datapackage.sh`: openssl
  self-signed p12s + pref XML; the recipe is committed, no binary fixture),
  including every precedence rule. No JUnit, matching the repo idiom.
- The launcher src is compile-gated in the same job (`test/compile-gate.sh`,
  #29): atak-headless's own javac line (`-Xlint:all -Werror`, the same
  mavenLocal-first/transplants-fallback classpath), with the commo API
  classes javac'd from the checkout — CI previously never type-checked
  `HeadlessCLI.java` at all.
- Hardening matches the CoT side's posture: DOCTYPE disallowed and external
  entities off when parsing `preference.pref` (XXE); zip entry names with
  `..`, absolute paths or backslashes are refused before extraction
  (Zip-Slip), and extraction targets are re-verified canonically under the
  temp dir; every entry is size-capped while it is copied (#31) — 16 MiB for
  `preference.pref`, 64 MiB per PKCS#12 — so an oversize fails with a
  one-line `exceeds N bytes` message (exit 2) instead of filling the disk or
  the heap, and a refused cert leaves no partial file in the cert dir; the
  address line (#32) takes a bracketed IPv6 literal and stores it unbracketed
  (what commo's addStreamingInterface takes), range-checks the port to
  1–65535 on both the package and the `--connect` paths, matches the proto
  token exactly (`ssl`/`tls`/`tcp`; `dtls` is refused instead of mislabeled
  ssl), and refuses a client/truststore pair sharing one basename — the cert
  dir keeps one flat file per basename, so the two could not coexist; the
  resolved line never prints the password.
- **The key names are verified against the fixture only, not yet against a
  real OpenTAKServer package** (none existed on this machine). The parser is
  deliberately liberal (`addressN`/`callsign` wherever they appear, firecrypt
  by substring), but the first live-package run must confirm the
  `cot_streams`/`location_units`/`plugin_firecrypt` spellings before this
  replaces flag plumbing at a demo ([issue #143](https://github.com/matteskes/macTAK/issues/143)).

## Follow-ups (G1 done)

- OTS upstream: `auto_delete` per-EUD queues; silent drop on callsign
  collision. Worth filing ([issue #145](https://github.com/matteskes/macTAK/issues/145)).
- The `[commo-diag]` WARNING probes (patch 0001) are loud on every run; demote
  or gate behind `MACTAK_COMMO_DIAG` once the stack has been quiet for a while
  ([issue #144](https://github.com/matteskes/macTAK/issues/144)).

## G1.6 — wave 4: JNI exception hygiene + attrib-location guards (engine C++)

Four patches in `dev/g1/patches/`, cut from the wave-3 audit (F1–F4) after a
line-by-line smell test against the engine sources. Evidence: `make build`,
`make test-render`, `make test-render-window` all PASS with the full set
applied (`build-native.sh` applies `dev/g1/patches/*.patch` to the fresh
engine copy, -p3).

- `jnilayer2-exception-clears.patch` (F1) — `ManagedGLLayer2` clears (report
  once + `ExceptionClear`) a Java exception thrown by `getSubject()`,
  `draw()`, `release()`, `start()` or `stop()`; the ctor also skips its
  marshal/adapt pair while one is pending, leaving `csubject` null. Mirrors
  the draw-only fix the G2 wave already made to `ManagedGLMapRenderable2`.
  Hazard documented, not patched: `getSubject()` returns `Layer2&`
  (`GLLayer2.h`), so a null subject stays unguarded by design — callers of
  `ManagedGLLayer2::getSubject()` must test the `shared_ptr` before use.
- `jnilayerspi2-exception-clears.patch` (F2) — `ManagedGLLayerSpi2::create`
  maps a thrown Java `create()` to `TE_Err` (describe + clear) instead of
  `TE_InvalidArg` with the exception pending. Caller contract proven:
  `GLLayerFactory2.cpp:110` advances to the next SPI on any non-OK, so the
  pending exception used to poison the next SPI's JNI calls. A clean null
  return still keeps `TE_InvalidArg`.
- `attrib-location-guards.patch` (F3) — the two live per-frame bugs are in
  the terrain draws: the planar `TerrainTile*` shader variants declare no
  `aEcefVertCoords` (location -1) and both renderers select planar for
  non-ellipsoid geometry (`GLGlobe.cpp:2902`, `GLMapView2.cpp:3098`), so
  `drawTerrainMeshesImpl`'s unguarded enable/disable of the ECEF attribute
  raised `GL_INVALID_VALUE` on every 2D terrain frame. The
  `GLBatchGeometryRenderer3` AA-lines/point guards in the same patch are
  defensive only: a single cached program uses all 8 queried attributes, so
  -1 fires solely on a compile/link failure. CHANGELOG wording keeps the
  split honest (per-frame bug vs hardening).
- `terraintile-ecef-ge.patch` (F4) — one token: `GLTerrainTile.cpp:508`
  tested `aEcefVertCoords > 0` for the ECEF local frame, rejecting a
  legitimate location 0 while the same file's enable/pointer code (and the
  wave-2 `terraintile-guard` patch at :580) accepts `>= 0`.

Report-only observations (seen in the audit, deliberately not patched):

- `GLBatchGeometryShaders.cpp:179` stores into the wrong function-local —
  a dead store today (readers use the correct local), harmless but a
  foot-gun.
- `GLMapView2.cpp:3250` picks the terrain frame by SRID where `GLGlobe`
  picks by capability — divergent selection logic for the same shader
  family; fragile if a third path grows.
- The reference-returning `getSubject()` pattern (null → deref hazard) is
  endemic across the JNI bridge; wave 4 covers the `ManagedGLLayer2`
  surface only.

## G1.7 — wave 5: JNI bridge hygiene sweep (F5–F13) + two engine fixes

Seven patches in `dev/g1/patches/`, cut from the wave-5 smell test (F5–F13
plus the two wave-4 report-only engine observations, A and B) after a
line-by-line verification pass. Patch mechanics as wave 4: scripted edit of
a pristine tree staged at `/tmp/g1wave5/{a,b}/tmp/takeng-src/`, `diff -u`
with explicit `a/…`/`b/…` labels, applied by `build-native.sh` at -p3 in
glob order. The generator/verifier (`gen_patches.py`) and the roster audit
(`audit_roster.py`) are committed as reference tooling under
`dev/g1/tools/wave5/` — parameterized (`G1_REPO`, `G1_STAGING`) so a fresh
clone plus the pinned `src/` tree (CONTRIBUTING.md) reproduces them; see
that directory's README.

Engine fixes (the two wave-4 report-only items, now closed):

- `glbatchshaders-dead-store.patch` (A) — `GLBatchGeometryShaders.cpp:179`
  stored `aRotation`'s uniform location into `aColor`; the real `aColor`
  attrib lookup overwrote it lines later. Dead store removed, nothing
  else.
- `glmapview2-srid-capability.patch` (B) — `GLMapView2.cpp:3250` picked
  the terrain local frame by `tile.data_proj.srid == state.drawSrid`,
  while `GLGlobe.cpp:3048` picks by the active shader family
  (`shader.aEcefVertCoords >= 0` — the ECEF shaders consume the
  re-projected mesh). In planar mode with elevation data already in the
  draw SRID the planar pass concatenated the projected data's local
  frame. Aligned on capability; `shader` was already in scope and the
  wave-4 attrib guards use the same member three lines up.

JNI guards (F5–F13; the wave-4 house pattern throughout — describe once,
`ExceptionClear`, then a neutral return or a clean continue; the
`jioproviderfactory` sites use that file's own bare-`Clear` template):

- `jglobe-listener-guards.patch` (F5) — the nine `CallbackForwarder`
  dispatches; `onMapMoved` fires per camera frame (the wave-4 F2 poisoning
  pattern). `impl` is a strong global ref, so the missing guard was the
  only defect.
- `jglmapview-forwarder-guards.patch` (F6) — the two
  `CameraChangedForwarder` dispatches returned bare `TE_Ok` past an
  unguarded `CallVoidMethod`; a throw now maps to `TE_Err`. The rest of
  the file (weak-ref + cleared-check discipline) is untouched.
- `managedrendercontext-guards.patch` (F7) — all 16 sites: the scalar
  getters capture, guard and return their neutral value (a throw leaves
  garbage in the JNI call's return register), the dispatch methods map to
  `TE_Err`, the dtor's `destroyChildContext` clears (no return possible),
  `createChildContext` guards both the capability probe and the create
  call, and the `getRenderSurface` helper clears so a throw no longer
  escapes the `NOTHROWS` constructor with the surface left mid-init.
- `projection-math-interop-guards.patch` (F8/F9/F10, F11 riding) —
  `ManagedProjection::forward/inverse` (the per-frame projection marshal
  path) guard before each null check; the shared `Interop_create` GeoPoint
  helper clears its own throw so its null return is clean for every
  caller; core `Interop`'s per-frame `MapSceneModel` export no longer
  returns `TE_Ok` past a failed `NewObject`, and its in-place marshal's
  `init()` dispatch is guarded; the `math/Interop` marshals gain
  null-argument guards (F10 — a null `jobject`/`Rectangle2*` there is a
  JVM crash, not a catchable exception) plus `NewObject` guards; and the
  model resource-map marshal loop is guarded per call (F11, defensive —
  entry-check-gated today).
- `ioproviderfactory-guards-and-filecount.patch` (F13+F12) — `remove` and
  `mkdirs` join the file's canonical `ExceptionCheck → Clear → TE_Err`
  their 11 siblings already had (a `SecurityException` fed garbage into
  the jboolean — coin-flip result, exception pending), as does
  `createTempFile`'s `getAbsolutePath` follow-up (caught by the post-patch
  sweep, same pattern); and `getFileCount`'s second probe is
  `isDirectory`, not a duplicated `isFile` — the directory branch was
  unreachable, so every directory returned `TE_IllegalState` from the
  fall-through (F12, a real logic bug).

Roster validation (`audit_roster.py`, scripted re-sweep — validates, does
not discover): heuristic is JNI `Call*`/`New*Method` sites with no
`ExceptionCheck` in the following 8 lines. Pristine tree: 34 files / 151
sites (the planning pass pinned 18 files with a stricter result-used
filter; every planning-roster file appears here). Post-patch: 27 files /
102 sites, and the eight touched files drain to zero or to the residuals
below — jglobe 9→0, jglmapview 2→0, ManagedRenderContext 16→0, math
Interop 2→0, model Interop 4→0, jioproviderfactory 5→0,
ManagedProjection 9→6, core Interop 5→2. (102 is the wave-5-close
number; wave-6's F15 `ExceptionClear` hygiene in `common.cpp` drained
two more sites, so the same audit on post-wave-6 main prints 27 files /
100 sites — see the committed enumeration below.)

### The defensive roster — committed record (post-wave-6 main)

Re-derived 2026-11-08 with `dev/g1/tools/wave5/audit_roster.py` against
the wave-5
verify staging (pristine + gdal-drift + all 29 committed g1 patches —
`gen_patches.py` stages the verify tree on demand; the full recipe is
`tools/README.md`'s quickstart). 27 files, 100 unguarded sites, the
standing "defensive / not this wave" list:

```text
  interop/formats/quantizedmesh/ManagedQMESourceLayer.cpp: 15
  interop/renderer/ManagedTextFormat2.cpp: 10
  interop/elevation/ManagedElevationChunk.cpp: 9
  interop/elevation/ManagedElevationSource.cpp: 9
  interop/core/ManagedRenderSurface.cpp: 7
  interop/core/ManagedLayer.cpp: 6
  interop/core/ManagedProjection.cpp: 6
  interop/feature/ManagedFeatureDataSource2.cpp: 6
  common.cpp: 4
  interop/feature/Interop.cpp: 4
  interop/core/ManagedMapRenderer2.cpp: 3
  interop/core/Interop.cpp: 2
  interop/java/JNIPrimitive.cpp: 2
  interop/renderer/core/ManagedGLMapRenderable2.cpp: 2
  jgeocalculations.cpp: 2
  vsi_jfile.cpp: 2
  c3dt/jgltf.cpp: 1
  interop/JNINotifyCallback.cpp: 1
  interop/core/ManagedVisibilityListener.cpp: 1
  interop/elevation/Interop.cpp: 1
  interop/java/JNIPair.cpp: 1
  interop/java/JNIRunnable.cpp: 1
  interop/renderer/core/ManagedGLLayer2.cpp: 1
  interop/util/ManagedDataInput2.cpp: 1
  jgllinebatch.cpp: 1
  jnativegllayerspi2.cpp: 1
  jprojectionfactory.cpp: 1
```

Report-only residuals (deliberately not patched this wave):

- `ManagedProjection` scalar getters ×6 (`getSpatialReferenceID`, min/max
  latitude/longitude, `is3D`) — scene-setup cadence, not the per-frame
  marshal path; the F7 capture-and-guard shape applies verbatim when a
  later wave picks them up.
- core `Interop` `Interop_wrap` NativeProjection `NewObject` ×2
  (pristine `Interop.cpp:190`/`:200`) — adapter-construction path, not
  the per-frame export.
- The systemic `*_class_init` failure masking (returns `true`
  unconditionally) — unchanged since the smell test; a failed class init
  turns every later call on those method IDs into undefined behavior.
  Worth its own wave.
- `jnativegllayer3.cpp` remains clean; the `NewWeakGlobalRef` enum
  caching pattern is OK as found.

## G1.8 — wave 6: `*_class_init` failure-masking sweep (F14) + wave-5 residual closures (F15–F18)

Eleven patches in `dev/g1/patches/`, cut from a scripted audit of every
class/init function in the JNI tree (F14) plus the three wave-5
report-only residuals (F15–F18). Patch mechanics as waves 4/5: scripted
edit of the post-wave-5 tree staged at `/tmp/g1wave6/{a,b}/tmp/takeng-src/`,
`diff -u` with explicit `a/…`/`b/…` labels, applied by `build-native.sh`
at -p3 in glob order — patch names chosen so every wave-6 patch that
touches a file a committed patch also touches sorts strictly AFTER it
(e.g. `jglobe-sweep-guards` after `jglobe-listener-guards`,
`projection-sweep-hygiene` after `projection-math-interop-guards`). The
audit/generator/verifier (`class_init_audit.py`, `guard_inits.py`,
`fix_inline.py`, `gen_patches.py`) live in `/tmp/g1wave6/`.

Audit numbers (live desktop TUs; `c3dt/`, `vsi_jfile.cpp` and
`jvsijfilefilesystemhandler.cpp` are compiled out and were skipped) —
canonical, re-derivable with `dev/g1/tools/wave6/class_init_audit.py`
and recorded in `tools/README.md`: pre-sweep tree a — fully masked 42
(lookups present, zero guards, unconditional `return true`) · partial 4
(wave-5 enum-section guards only) · fully guarded 1
(`jgeocalculations.cpp`, the reference shape) · no-lookups 16; 25
`static bool clinit = …` call sites never read their result. Post-sweep
tree b — fully masked 2 · partial 11 · fully guarded 35 · no-lookups
18; unread-result callers 23. The bucket shifts between the trees
(no-lookups 16→18, partial 4→11) are classifier artifacts of the
sweep's own edit shapes, not real lookup changes — the audit counts
guard and lookup lines as they sit in the file, and the macro half
moved lookups inside `SET_METHOD_DEFINITION` while the hoisted-ID
rewrites deleted inline ones. (This paragraph's first draft misquoted
the audit — "46 init functions …, 3 partial …, fully guarded 34";
corrected to the tool's own output.)

- `jni-class-init-guards.patch` (F14, 27 files) — the sweep: every
  `FindClass`/`Get*ID` assignment in every masked init body now guards
  (`if(!x) return false;`, the `jgeocalculations` house shape); inline
  `New*Ref(env.GetStaticObjectField(E, env.GetStaticFieldID(E, …)))`
  chains hoist the field ID into a guarded `jfieldID` local and reuse it.
- The macro half of F14 (8 files) — `SET_METHOD_DEFINITION` /
  `SET_FIELD_DEFINITION` definitions in `ManagedLayer`,
  `ManagedRenderContext`, `ManagedVisibilityListener`, `ManagedGLLayer2`,
  `ManagedGLMapRenderable2`, `jglmapview`, `jglobe` and core `Interop`
  gained the guard lines inside the macro (the generator deliberately
  leaves preprocessor lines to hand edits).
- `common-onload-classloader-guards.patch` (F15) — `JNI_OnLoad` guards
  the `ClassLoader_class.id`/`loadClass` lookups (`return JNI_ERR`) and
  `ATAKMapEngineJNI_equals` guards its `java/lang/Object` lookups
  (`return false`).
- `projection-sweep-hygiene.patch` (F14 for the four files wave-5's
  `projection-math-interop-guards` also touches — core/math/model
  `Interop.cpp` + `ManagedProjection.cpp`; sorts after it by name).
- The entry/getter half of F16/F17 lives in the same file set: core
  `Interop` `GeoPoint_interop_entry`/`NativeProjection_interop_entry`
  become `bool` and all five call sites gate (`Interop_copy` ×2 →
  `TE_IllegalState`, `Interop_create`/`Interop_wrap` ×2 → `NULL`) — the
  wave-5 `NewObject` ×2 residual; the six `ManagedProjection` scalar
  getters bail on a null method ID — doubles `NAN`,
  `getSpatialReferenceID` 0, `is3D` false.
- `textformat2-class-init-consumer-guards.patch` (F18) — the sweep
  showed every lookup in `ManagedTextFormat2_init`/`Factory_init` fails
  on desktop JVMs (com.atakmap.android/`android.graphics` classes are
  absent), so the consumers gate on the method IDs they use:
  `getStringWidth`/`getCharWidth`/`getCharHeight`/`getDescent`/
  `getStringHeight`/`getBaselineSpacing` return 0, `getFontSize` 0,
  `loadGlyph` and `createTextFormat` return `TE_Err` — graceful
  degradation instead of a null-methodID crash if the desktop ever
  routes text through these classes.
- One patch per remaining wave-5-overlapping file, name-sorted safe:
  `jglobe-sweep-guards`, `jglmapview-sweep-guards`,
  `managedrendercontext-sweep-guards`,
  `ioproviderfactory-sweep-init-guards`, `jnilayer2-sweep-guards`,
  `jnilayerspi2-sweep-guards`, `jni-renderable-sweep-guards`.

### Traps found on the way (do not rediscover these)

- **Do not guard `FindClass("com/atakmap/map/EngineLibrary")` in
  `JNI_OnLoad` with an early return.** The first cut of F15 did exactly
  that and failed `make build`'s canary 3/3 deterministically (2/2 with
  the guards, 1/1 without, bisected to the ClassLoader hunk alone): the
  JVM eagerly *links* `EngineLibrary` at that `FindClass`, its
  verification resolves `new BouncyCastleProvider` (g2 NOTES item 4),
  and the g1 smoke classpath carries no bcprov — the guard turns a
  tolerated NULL into a fatal `NoClassDefFoundError` out of
  `System.load`. The Class/EngineLibrary sub-block is failure-tolerant
  by design (`ATAKMapEngineJNI_findClass` null-guards `library`/`runtime`
  downstream); the wave-6 form keeps the original control flow and adds
  `ExceptionClear` hygiene only. The `id`/`loadClass` guards stay — they
  cannot fire on a healthy JVM (the wrapper clears internally, no
  pending exception leaks).
- The generator's first cut kept the inline `GetStaticObjectField`
  statement alongside its hoisted `jfieldID` copy (duplicate lookup);
  `fix_inline.py` rewrites the statement to consume the hoisted ID.
  Verified by re-grepping the tree for the inline shape (0 hits).

### Report-only residuals (deliberately not patched this wave)

- Bare `NewWeakGlobalRef` enum-cache results (`ManagedElevationSource`,
  `ManagedFeatureDataSource2`) — the wave-4/5 house style leaves them
  unguarded (null only on OOM); kept consistent.
- 23 `clinit` results still unread at their call sites (25 pre-sweep;
  the sweep's own F16/F17 entry gates closed 2 — the `GeoPoint` and
  `NativeProjection` clinit locals in core `Interop` are read now).
  Gating the remaining consumers is the wave-7 item now that the init
  bodies themselves report failure honestly ([issue #142](https://github.com/matteskes/macTAK/issues/142);
  on 5.5 the count is 29, and wave 7 works through it by area: §G1.21,
  §G1.22, §G1.23, §G1.24, §G1.25; wave 7 is complete).
- F-1, recorded 2026-11-08, deliberately untouched: `MapRenderer3_init`
  binds the `setFocusPointOffset` slot from `GetMethodID(…, "isAnimating",
  "(FF)V")` (`jni-class-init-guards.patch` line 51; pristine
  `ManagedMapRenderer2.cpp:179`). No Java side has that method —
  `isAnimating` exists only as `()Z` (inherited from `MapRenderer2`);
  `(FF)V` is the signature of the inherited
  `setFocusPointOffset(float,float)` — so the lookup fails at runtime by
  construction. Dead twice over: the member is declared and bound but
  never consumed anywhere. The wave-6 guard wraps the failing lookup, so
  the init reports failure honestly — harmless while nothing drives the
  modern `MapRenderer3` path, a guaranteed hard-fail of `MapRenderer3_init`
  the moment G2/G4 wires it. Wave-7 fix: delete the slot (struct member +
  binding + guard), or bind `"setFocusPointOffset" "(FF)V"` instead if
  that path turns out to need it ([issue #141](https://github.com/matteskes/macTAK/issues/141)).
  **Fixed in wave 7, batch 4 (§G1.24):** F-1 was one of 14 dead lookups
  in that init; all are bound to their 5.5 members now.
- The wave-5 residuals list shrinks by three: scalar getters ×6 (done),
  `Interop_wrap` `NewObject` ×2 (done), systemic class-init masking
  (done); `jnativegllayer3` stays clean.

Evidence: `make build` PASS (stub + JVM smoke 3/3 + commo smoke),
`make build-angle` PASS, `make test-render` PASS (bare + GeoJSON +
MBTiles basemap), `make test-render-window` PASS (bare + layer,
`glErrors=0`). The patch verifier replays gdal-drift + the 18 committed
patches + the 11 wave-6 patches onto a pristine engine copy in glob
order and asserts the JNI tree equals the edited tree byte-for-byte.

## G1.9 — the JNI guards on a real desktop JVM (`make test-jni`, canary 3/4)

Waves 4–6 verified the JNI hygiene work statically (audits, patch
replay, byte-compare). G1.9 points GTest at a live desktop JVM so the
guards are exercised, not just read: `dev/g1/jni-tests/` compiles four
test TUs into TWO products (both staged to `native-dist/` by
`build-native.sh`, whose canary list grew 2→4):

- **Guards mode** — the standalone binary boots a JVM in-process from
  `libjli` (`jni_test_env.hpp`, probe order from `jni_boot.c`) with an
  EMPTY classpath (`run.sh` enforces `env -u`). 7 pins: the wave-5/6
  class-init guards bail neutrally on the missing classes
  (createTextFormat→TE_Err, its 8 consumers→0/0.f, loadGlyph→TE_Err,
  Matrix/Rect interop marshal→TE_IllegalState) and `JNI_OnLoad` fails
  with `JNI_ERR` leaving a pristine JNIEnv instead of dying on a
  pending exception.
- **Kernel mode** — the same TUs as a shared library
  (`libtakengine-jni-tests.dylib`) loaded by `JniTestsMain` UNDER THE
  JAVA LAUNCHER, with the takkernel jars (mavenLocal-else-committed,
  the smoke's rule). JNI_OnLoad runs in the healthy launcher context,
  then 6 pins drive the Java-backed IOProviderFactory proxy over real
  files: getFileCount directory=2 / file=1 / missing=TE_InvalidArg,
  createTempFile on a bad dir→TE_Err, delete of a missing path→TE_Err,
  DatabaseFactory_create on a bad URI→TE_Err — the last two asserting a
  pristine JNIEnv after the failure (the wave-5 ExceptionClear guard).

Desktop-reachable vs deferred/audit-only: the guards suite covers every
class-init failure reachable with an empty classpath (interop/render
text + marshal + onload families); guards whose lookups only fail on
Android (GL surface/listener classes the desktop jars always provide)
stay audit-covered from waves 5/6 and are not desktop-reachable; the
IOProviderFactory family is the one branch a desktop JVM can exercise
with real Java behavior, which is what kernel mode pins. `run.sh`
exits 0 without a JDK 8 (the native build itself needs none); CI's
native job installs Zulu 8 first and uploads
`takengine-jni-guards.xml` + `takengine-jni-kernel.xml`.

Traps found on the way (do not rediscover these):

- **Kernel mode must run under the launcher, not a raw in-process
  boot.** On Zulu 8 aarch64, when the VM itself invokes `JNI_OnLoad`
  (`System.load`), the first `ATAKMapEngineJNI_findClass` call dies
  inside hotspot's `jni_FindClass` — `java_lang_Class::as_Klass(NULL)`
  at `common.cpp` 157 (hs_err + `atos` on the staged dylib). The SAME
  boot is fine when our own code calls `JNI_OnLoad` via dlsym (guards
  mode does exactly that), and the same library is clean under the
  `java` launcher — the smoke's boot. Hence the shared-library suite:
  `JniTestsMain` (Java) System.loads core + glue (JNI_OnLoad runs
  there) + the tests dylib, then hands gtest argv to
  `Java_JniTestsMain_takengineJniTestsMain` (module_main.cpp), which
  stashes the JNIEnv for the fixture (`takengine_jni_tests_env` —
  linked into both products; ld64 refuses undefined weak imports in
  executables). `-Djava.library.path` via `JNI_CreateJavaVM` also
  proved unreliable (searched but not honored) — moot under the
  launcher, which sets it normally.
- **`FindClass("com/atakmap/map/EngineLibrary")` fails by design on
  this classpath** — its verification resolves
  `new BouncyCastleProvider` and the smoke's jar set carries no bcprov;
  the NULL is tolerated (`ClassLoader_class.library` stays NULL, the
  findClass classloader fallback skips it), which is exactly what the
  guards-mode onload pin asserts. See §G1.8's trap: no early-return
  guard, no extra jars.
- **`IOProviderFactoryProxy::listFiles` dropped every child** —
  `STLVectorAdapter contents_w;` default-constructs the adapter onto
  its own private store; the java `list(File)` call returned correctly
  (instrumented: absPath right, array len=2) but the caller's vector
  stayed empty, so `getFileCount(dir)` reported `TE_Ok`/0 and
  `length(dir)` 0. Fixed by
  `patches/ioproviderfactory-listfiles-adapter-bind.patch` — both call
  sites (getFileCount's dir branch AND length's, same latent bug) now
  bind `contents_w(contents)`. The pin caught it as designed: kernel
  3/6 on the first healthy-boot run, 6/6 after.
- The JNI export must be `extern "C"` — without it `System.load`
  succeeds but the first native call throws UnsatisfiedLinkError.

Evidence: `make build` PASS — canaries 4/4 (dlopen; engine 33/33;
jni-tests guards 7/7 + kernel 6/6; JVM in-process smoke) + commo
smoke; `make lint` PASS (0 issues).

## G1.10 — correctness audit (2026-11-09, branch `audit/g1-correctness`)

A bugs-and-correctness pass over everything under `dev/g1/` plus the
engine code its patches touch. Fixed on the branch:

- `stlvectoradapter-bind-contents.patch` (new) — the same unbound
  `STLVectorAdapter` bug G1.9's `ioproviderfactory-listfiles-adapter-bind.patch`
  fixed in the jni proxy, at its two core-engine sites:
  `atakmap::util::getDirContents` (IO.cpp) and the filtered `IO_listFiles`
  (IO2.cpp). Each default-constructed `contents_w`, handed it to
  `listFiles`, then looped over a separate, never-filled `std::vector
  contents`, so every directory came back empty. The fix binds the
  adapter: `contents_w(contents)`. The jni hunks were dropped from this
  patch in favour of G1.9's; the series applies at `--fuzz=0` with or
  without it.
- `megatexture-sharetile-comma-operator.patch` regenerated — its hunk
  header claimed 6 lines for a 7-line hunk, so it only ever applied with
  fuzz 1. `build-native.sh`/`build-commo.sh` now patch with `--fuzz=0`,
  so context drift fails the build instead of landing "close enough".
- `build-native.sh`/`build-commo.sh` EXIT trap — `kill -- -$$` signalled
  the script's whole process group. Run from a terminal, the script leads
  its group, so it SIGTERMed itself: exit 143 after a successful build,
  and the rest of the trap was skipped. Under `make` it was a no-op. It
  now kills only the script's own background jobs (`jobs -p`).
- `HeadlessCLI` — uid/callsign are XML-escaped in the presence/marker
  CoT (a callsign like `O'BRIEN` made every send unparseable); the
  `--send-marker` pair must be finite and in range, and is normalized to
  plain decimal before it reaches the XML; `--duration` must be >= 1.
- `ConnectOptions` — when the address comes from the package, its proto
  must agree with the cert pair. An `:ssl` address with no certs would
  connect in plaintext; a plaintext address with shipped certs would open
  TLS. Both are refused (exit 2) instead of failing at connect.
- `DataPackage` — a same-basename pair split by a `trust` directory
  (`certs/ca.p12` + `certs/trust/ca.p12`) classified as one of each and
  extracted both to one file, the truststore overwriting the client.
  It's now refused like any same-basename pair. The `ClientFile` hint,
  read but never used before, now outranks the "trust" substring. An
  `addressN` index past int range no longer escapes `open()` as an
  unchecked `NumberFormatException`.
- `CotEvent` — `<point>` and `<detail><contact>` are read as direct
  children. The document-wide `getElementsByTagName` could pick a nested
  `<contact>` (inside `<link>`, chat) or a `<point>` inside `<detail>`.
- `LayerStore.bounds()` — the union now covers Z as well as X/Y.
- `test/layer.sh` — it promised "exactly N" features but
  `--expect-features` is a floor. It now also matches LayerCLI's PASS
  count exactly, so a duplicated import fails.

`DataPackageSelfTest` gains seven assertions for the above. Run against
the pre-audit `DataPackage`/`ConnectOptions`, they fail (A/B checked).

## G1.11 — correctness audit, pass 2 (2026-11-09, branch `g1/audit-pass-2`, PR #75)

Covers the `dev/g1/` files §G1.10 didn't reach: `TrackStore`, `LayerCLI`,
`CotXml` (split out by the CoT canary), `run.sh`, the `atak-headless`
launcher, `fake-cot-server.py`, `smoke/`, `jni-tests/run.sh`, `jni-extra/`,
`gen-jni-headers.sh` and the test scripts. Every fix is in
`dev/g1/headless/`; no engine patch changed.

Traps found on the way (do not rediscover these):

- **sqlite keeps `"NaN"` as text in a REAL column, and a numeric read of
  it is 0.0.** The engine's `DatabaseImpl` binds Strings only, so
  `TrackStore.record` bound `Double.toString(NaN)`. A CoT `<point>` with
  no `lat`/`lon` parsed as NaN and read back from the tracks DB as 0,0;
  an absent `hae` read back as 0.0 m. Witness, Python's sqlite3 on the
  same column types: `('NaN', 'text', … , 0.0)`. **Guard:**
  `CotEvent.parse` refuses a `<point>` without a finite, in-range
  lat/lon (`<point> has no lat`, `… is out of range`); `TrackStore` binds
  an unknown `hae` through `NULLIF(?, '')` (SQL NULL) and reads NULL back
  as NaN. Pinned by `CotEventSelfTest` (9 `<point>` assertions).
- **`Double.parseDouble` is not a CoT number parser.** It also takes
  `45f`, `12d`, `0x1p5`, padded `" 1 "` and `Infinity`, which no other
  CoT parser reads. §G1.10 normalized these on the send side
  (`CotXml.coordinate`); the receive side still took them. **Guard:**
  `CotEvent` matches a plain decimal grammar before parsing
  (`<point> lat=45f is not a number`); only hae/ce/le may also be the
  literal `NaN` (unknown).
- **Escaping `& < > ' "` doesn't make a string safe for XML 1.0.** Any
  other C0 control character can't appear in a document at all, even
  as a character reference. One BEL in a callsign made every presence
  and marker unparseable: `An invalid XML character (Unicode: 0x7) was
  found in the value of attribute "callsign"`. Tab/LF/CR are legal but
  a parser normalizes them to spaces inside an attribute. **Guard:**
  `CotXml.xmlEscape` writes tab/LF/CR as `&#9;`/`&#10;`/`&#13;` and
  replaces other C0 controls, U+FFFE/U+FFFF and unpaired surrogates with
  U+FFFD; `CotEventSelfTest` round-trips a control-character callsign
  through `CotXml.presence` → `CotEvent.parse`.
- **`System.exit` inside a `try` skips its `finally`.** `HeadlessCLI`
  exited from the `try` and from both `catch` blocks, so the `finally`
  that closes the tracks DB never ran on a failure path; it was dead
  code. **Guard:** the exit code is computed in the `try`/`catch` and
  `System.exit` runs once, after the `finally`. Pinned on the success
  path: the hermetic round-trip asserts both clients exit 0 through
  that single exit (`run.sh` fails on `rc_a`/`rc_b` ≠ 0). Not pinned:
  the DB close on a failure exit. That path needs a commo or engine
  failure mid-run, which no CI job injects; the fix's structure is the
  only guard there.
- **`run.sh` couldn't tell a dead client A from a slow one.** It
  polled A's log for `iface-up` for the full 90 s even when A had
  already exited (connect refused, bad cert, native load). **Guard:**
  each poll also checks `kill -0 "$pid_a"`, and a dead A that never
  logged `iface-up` fails at once with A's exit code.

Reviewed, no change needed: `LayerCLI`/`LayerStore` argument handling;
the smoke and jni-tests runners; the `jni-extra` shims (null-checked
UTF chars, each OpenSSL provider loaded once); `gen-jni-headers.sh`.
`fake-cot-server.py` has one test-fixture-only quirk: a non-blocking
`sendall` that hits a full peer buffer drops that client.

Evidence (this box, JDK 21, then CI on #75's head `adddefd`):

```text
$ bash dev/g1/headless/test/cot.sh
PASS: missing lat refused: <point> has no lat
PASS: Java-only number forms (45f, 0x1p5) refused: <point> lat=45f is not a number
cot-selftest: ALL PASS

# A/B: the same CotEventSelfTest against main's CotEvent/CotXml
FAIL: missing lat refused: null
FAIL: xmlEscape replaces characters XML 1.0 cannot carry
[Fatal Error] :2:4: An invalid XML character (Unicode: 0x7) was found in the value of attribute "callsign" and element is "contact".
```

12 of the 13 new assertions fail against main. The 13th, inclusive
range bounds, passes on both, so the new checks don't over-reject.
Compile gate: the launcher's file set under `-source 8 -Xlint:all
-Werror` (plus `-Xlint:-options` on JDK 21) compiled 22 classes against
commo's API from the pin and the transplant jars. `datapackage.sh`:
`datapackage-selftest: ALL PASS`. shellcheck and markdownlint: 0 issues.

CI (`cot-roundtrip.yml` and `ci.yml` on `adddefd`). The hermetic
round-trip runs `TrackStore` and the `HeadlessCLI` exit path end to
end, and `layer.sh` passed in `native-engine` (ci.yml run 42724482488):

```text
headless: summary received=15 persisted=15 ifaceUpSeen=true presenceSent=8 markerSent=1
headless: track uid=fake-cot-001 type=a-f-G-U-C callsign=- lat=37.774900 lon=-122.419400 time=2026-11-10T00:05:11.481Z fixes=8
[g1-roundtrip] sqlite3 …/roundtrip-a.sqlite: 15 fix(es), 1 for B's marker
[g1-roundtrip] PASS — both ifaces up, B's presence+marker relayed to A, A's presence relayed to B, both persisted in the tracks DBs
```

## G1.12 — GDAL 3 axis order on the C++ OGR path (2026-11-10, branch `g1/ogr-axis-order`, PR #76; residual of G2 trap #48)

Found in audit pass 3. G2.4b b.2 pinned `OAMS_TRADITIONAL_GIS_ORDER` on
the Java SRSes (`GdalLibrary.EPSG_4326`, `GdalDatasetProjection2`); the
engine's C++ builds its own. `OGR_Content2::getLayerTransform`, the
offline-layer path behind `atak-headless --layer` and G2's
`--layer` render, transforms any layer whose SRS isn't EPSG:4326 to a
plain `importFromEPSG(4326)`. On GDAL ≥ 3 that target is lat,lon by
authority order, and the engine reads x as longitude. The same shape is in
`OGRFeatureDataStore`, `OSRProjectionSpi`, `GdalDatasetProjection`,
`jgdallibrary.cpp` and `josrutils.cpp`.

```sh
bash dev/g1/headless/test/layer.sh   # CI: native-engine + render-angle
```

### The patch

`dev/g1/patches/gdal3-axis-order-cpp-default.patch` sets
`OSR_DEFAULT_AXIS_MAPPING_STRATEGY=TRADITIONAL_GIS_ORDER` as the first
statement of the engine's native `GdalLibrary::initImpl`, before
`GDALAllRegister`. GDAL ≥ 3.5 reads it whenever an `OGRSpatialReference`
is constructed, so every C++ SRS from then on is lon,lat, exactly what
GDAL 2.4 gave the engine. One line covers all the sites above, plus any
not yet reached. Per-site `SetAxisMappingStrategy` calls would have to
find every SRS the engine builds. CI's Homebrew GDAL is 3.13.3.

Every OGR layer path reaches `initImpl` first: `LayerStore`'s
constructor calls `NativeGdal.init` before it registers the provider, and
G2's `RenderSmoke`/`WindowApp` open layers through `LayerStore`.

Traps found on the way (do not rediscover these):

- **The engine's C++ OGR transforms swapped lat/lon on GDAL 3** for any
  layer in a projected CRS. Witness, a GDAL 3.8 program mirroring
  `getLayerTransform` on files `layer.sh` now builds:
  `u.shp layer auth=32610 engine-transform x=37.7955 y=-122.3937`. That's
  Ferry Building's latitude in the longitude slot. EPSG:4326 layers skip
  the transform, which is why every committed fixture passed. **Guard:**
  the patch above; `layer.sh` opens a UTM 10N shapefile and an EPSG:3857
  GeoPackage built from the fixture and checks Ferry Building's position.
- **A feature-count canary can't see swapped axes.** `layer.sh` passed
  with every coordinate flipped, because the counts still matched.
  **Guard:** every fixture-derived leg now checks Ferry Building's
  envelope (37.7955, −122.3937, within 1e-4°) as `LayerCLI` prints it.

Evidence (CI, `ci.yml`, `native-engine` job). Before: a dispatch run on
the guard-only commit `fb844ba` (run 42724928764). The EPSG:4326 legs
pass and both projected legs fail with the axes swapped. Note the
count-only `PASS` line under the flipped envelope: the old canary
passed this layer.

```text
[layer-test] ok   sf-points.shp (3 feature(s))
[layer-test] FAIL sf-points-utm10n.shp: Ferry Building at lat/lon -122.39370 37.79550, expected 37.7955 -122.3937
      fid 4294967297   set 1   Ferry Building               Point              [-122.39370 37.79550 .. -122.39370 37.79550]
    PASS: 3 feature(s) opened through FeatureDataStore2
[layer-test] FAIL sf-landmarks-3857.gpkg: Ferry Building at lat/lon -122.39370 37.79550, expected 37.7955 -122.3937
[layer-test] FAIL
```

After: PR #76's run with the patch (head `3738696`, run 42726706344):

```text
[layer-test] ok   sf-points-utm10n.shp (3 feature(s))
      fid 4294967297   set 1   Ferry Building               Point              [37.79550 -122.39370 .. 37.79550 -122.39370]
[layer-test] ok   sf-landmarks-3857.gpkg (8 feature(s))
      fid 4294967297   set 1   Ferry Building               Point              [37.79550 -122.39370 .. 37.79550 -122.39370]
[layer-test] PASS: offline layer(s) opened through FeatureDataStore2
```

`render-angle` shows the same pair: it fails on `fb844ba` and passes on
`3738696`. That run also keeps the Java path green: its "Engine GDAL
georeferencing on GDAL 3" step (`make test-gdal-projection`) passes with
the process-wide option set. The GPKG legs' `no such column:
definition_12_063` line shows up before and after, and on main's
EPSG:4326 leg too. It's G1.3's known-benign noise, unrelated to this
change.

## G1.13 — correctness audit, pass 3: the rest of `dev/g1` (2026-11-10, branch `g1/jni-tests-hygiene`)

Pass 3 covered what §G1.10/§G1.11 didn't reach: the engine patches'
behaviour (applied to the pinned source), `jni-tests/`, the fixtures and
`tools/`, now with the `clean-code` skills' audit procedure (smells
first, then topic rules). Its one engine bug became §G1.12 (PR #76).
Reviewed, no change needed:

- **The whole patch series** applies at `--fuzz=0` against
  ATAK-CIV `889eee2`, the new `gdal3-axis-order-cpp-default.patch`
  included.
- **`vsi-jfile-gdal3-api.patch`** ports exactly GDAL 3's VSI
  interface: byte-count `Read`/`Write`, `ClearErr`/`Error` backed by
  `m_error`, `VSIVirtualHandleUniquePtr`, `shared_ptr` install. Three
  quirks came from upstream unchanged: a 32-bit `jsize` read length,
  `Tell()`'s `-1` feeding `SEEK_CUR`, and `Eof()` true at
  position == size rather than after a short read. None is reachable on
  the G2 GeoTIFF path. Changing them would mean editing upstream lines
  this patch doesn't own.
- **`cpp17-legacy-headers.patch`** is mechanical: it drops the
  dynamic exception specifications C++17 removed. No behaviour change.
- **`tools/wave5`, `tools/wave6`** are one-off generators. Their
  output is the committed patches, which the `--fuzz=0` apply gates;
  all eight compile (`python3 -I -m py_compile`).
- **`jni_test_env.hpp`** boots the JVM correctly, sizes its option
  array exactly (classpath + 8), and turns a failed filesystem install
  into a failure for every later test in the process.

Traps found on the way (do not rediscover these):

- **`remove()` on a non-empty directory fails, and the failure was
  ignored.** The kernel-mode filesystem pins cleaned up with
  `remove(dir)`, which returns `ENOTEMPTY` for a directory holding the
  touched files. Every `make test-jni` leaked a `/tmp/takjni-kernel-*`
  directory. Witness, the same calls in a C program: `before:
  remove(dir) = -1 (Directory not empty); dir still exists: yes`.
  **Guard:** `remove_flat_dir` unlinks the entries, then `rmdir`s with
  an `EXPECT_EQ(…, 0)`, so a leak now fails the pin.
- **A gtest pin that depends on test order passes vacuously when run
  alone.** `JniGuardsOnLoad.LeavesTheEnvClean` checked for a pending
  exception only because the test before it had called `JNI_OnLoad`.
  Under `--gtest_filter=…LeavesTheEnvClean` or `--gtest_shuffle` it
  checked an untouched env and passed. **Guard:** the pin calls
  `JNI_OnLoad` itself. A repeat call only reassigns OnLoad's globals,
  which is safe in a test process. The guards count stays 7.
- **`jni_test_env.hpp` described a weak import that doesn't exist.**
  Its comment said `takengine_jni_tests_env` was weak-imported and NULL
  in the guards binary. But `module_main.cpp` links into both products
  (ld64 refuses undefined weak imports in executables, §G1.9), so the
  null check on the function's address was always true. clang said so
  once per including TU (`warning: address of function
  'takengine_jni_tests_env' will always evaluate to 'true'`; 6 in a CI
  build). Behaviour was right, because the function returns NULL until
  kernel mode stashes an env. **Guard:** the dead check is gone and the
  comment states the real linkage. `-Wpointer-bool-conversion` on
  `onload_guards_test.cpp` goes from 1 warning to 0.
- **`make-datapackage.sh` with no arguments died on `set -u`'s bare
  "unbound variable"** instead of saying how to call it. **Guard:** an
  argument-count check prints `usage: make-datapackage.sh OUT.dp
  [CALLSIGN]` and exits 2.

Evidence: CI `native-engine` on `e74e487` (ci.yml run 42737701801),
canary 3/4. The rewritten pins pass, `LeavesTheEnvClean` with its own
`JNI_OnLoad`, and the kernel filesystem pins with the `rmdir` check
(no leak):

```text
[g1] canary 3/4: JNI guard/behavior unit tests (real desktop JVM)
[ RUN      ] JniGuardsOnLoad.LeavesTheEnvClean
[       OK ] JniGuardsOnLoad.LeavesTheEnvClean (0 ms)
[  PASSED  ] 7 tests.
[ RUN      ] JniKernelFilesystem.GetFileCountOfADirectory
[       OK ] JniKernelFilesystem.GetFileCountOfADirectory (3 ms)
[ RUN      ] JniKernelFilesystem.GetFileCountOfAFile
[       OK ] JniKernelFilesystem.GetFileCountOfAFile (0 ms)
[  PASSED  ] 6 tests.
[g1] jni-tests OK — guards + kernel pins green
```

The same build printed the `-Wpointer-bool-conversion` warning above
for each test TU; the `jni_test_env.hpp` fix came after that run.

## G1.14 — security audit (2026-11-10, branch `ci/transplant-integrity` and follow-ups)

A security pass over `dev/g1`, following the untrusted input in: ATAK
data packages (zip + PKCS#12 + XML), CoT from a TAK server or peers,
and offline layer files (GDAL/OGR). The secrets are the PKCS#12 pair
and its password. Six findings; each lands as its own focused PR.

| # | Severity | Finding | Status |
|---|---|---|---|
| 1 | High | commo accepts any server cert that chains to the truststore CA: no TLS-server purpose check, and no hostname check (deliberate upstream, per ATAK) | **Fixed** (branch `g1/commo-tls-server-purpose`): `patches/commo/0002-sslcertchecker-require-server-purpose.patch`, guarded by `test/tls-purpose.sh` |
| 2 | Medium | Transplant jars not fully integrity-checked: slf4j jars unlisted, CI never verified hashes | **Fixed here** |
| 3 | Low | Inbound CoT printed raw to the terminal: escape-sequence injection, and forged `headless:` lines | **Fixed** (branch `g1/sanitize-inbound-log`): `CotXml.printable`, guarded by `CotEventSelfTest` |
| 4 | Low (dormant) | commo's curl paths (file transfer, mission packages, URL requests) skip the hostname check always, and the chain check when the caller passes no CA or the transfer is peer-hosted | **Settled** (2026-11-13, §G1.20): given a CA, commo now really verifies (before, the CA crashed it: [issue #157](https://github.com/matteskes/macTAK/issues/157)); with none it accepts anything, so callers must pass one; host names are checked only where commo offers it; guarded by `test/commo-https.sh`; [issue #146](https://github.com/matteskes/macTAK/issues/146) |
| 5 | Note | `NativeSsl` loads OpenSSL's legacy provider process-wide, not only for the RC2-40 PKCS#12 read | Recorded; [issue #149](https://github.com/matteskes/macTAK/issues/149) |
| 6 | Note | Reviewed, no issue: data-package importer (Zip-Slip, size caps, XXE, no password in logs, 0700 cert dir), `CotEvent` (XXE + §G1.11 validation), `TrackStore` (bound parameters), fake server (loopback only); deep pass: commo's stream framing (fixed 64 KiB buffer, protobuf length capped at it, overflow discards rather than overruns), its XML parse (`XML_PARSE_NONET`, no entity substitution or external DTD), and no listening socket (the mission-package web server starts only after `setupMissionPackageIO`, which atak-headless never calls); native-code read: the 34 engine patches, 2 commo patches and `jni-extra` add only null/exception guards, GL attribute guards and three upstream memory-bug fixes, and touch no buffer except `vsi_jfile` Read/Write, which keeps upstream's 32-bit length (a read over 2 GB comes back short, never past the buffer); CI workflow pass: every workflow is `contents: read`, triggers on `pull_request` (never `pull_request_target`), uses no repository secrets, pins every action and the upstream checkout by commit, and passes PR-controlled values to scripts through `env`, never inline | — |
| 7 | Low | `--db` tracks DB created under the default umask (0644 on macOS): other local accounts can read every received position | **Fixed** (pass 2, branch `g1/security-audit-pass-2`): `TrackStore` creates it 0600, guarded by `run.sh` |
| 8 | Note | `TrackStore` appends one row per received CoT with no cap or retention: a chatty or hostile server grows the file for as long as the client runs | Recorded; atak-headless runs bounded by `--duration`, G6 needs retention; [issue #148](https://github.com/matteskes/macTAK/issues/148) |
| 9 | Note | The launcher prefers `~/.m2` kernel jars over the hash-checked transplants, so `check-transplants` vouches only for the fallback | **Fixed** (2026-11-11, by the 5.5 re-pin, `5169342`): the kernel jars are built from `src/` into `dev/g1/kernel-dist` against a private Maven repo, and `dev/g1/kernel/classpath.sh` reads only that directory, so `~/.m2` is never read; an override (`MACTAK_KERNEL_DIST`) is logged; [issue #150](https://github.com/matteskes/macTAK/issues/150) |
| 10 | Low today, Medium for G6 | Opening a layer file can make GDAL fetch remote URLs: the engine opens it with every driver registered, and some drivers follow references in the file | **Fixed** (2026-11-13, branch `g1/gdal-open-allowlist`): `patches/ogr-open-driver-allowlist.patch`, guarded by `test/gdal-network.sh` (§G1.19); [issue #147](https://github.com/matteskes/macTAK/issues/147). Rasters: **fixed** (2026-11-14), GDAL kept offline for the whole process, guarded by `dev/g2/render/test/gdal-network.sh` (§G1.26); [issue #155](https://github.com/matteskes/macTAK/issues/155). GDAL's HTTP client (a GeoJSON `crs` link): **fixed** (2026-11-14, §G1.27); [issue #167](https://github.com/matteskes/macTAK/issues/167) |
| 11 | Note | Native dependencies (GDAL, OpenSSL, libxml2, protobuf, curl) are Homebrew's, linked at run time from `/opt/homebrew`: CI always builds on the latest, a developer machine is as current as its last `brew upgrade` | **Fixed** (2026-11-16, §G1.33): GDAL, PROJ and libspatialite built from pinned sources (§G1.30); every Homebrew package the builds use and the app ships pinned in `Brewfile.lock.json` and checked by each build (`dev/deps/brew-pins.py`); [issue #151](https://github.com/matteskes/macTAK/issues/151) |
| 12 | Low | CI: 14 of the 16 checkouts in `ci.yml`, `cot-roundtrip.yml` and `docs.yml` left the job token in `.git/config` while build scripts and Homebrew-installed tools ran | **Fixed** (CI workflow pass, branch `ci/checkout-persist-credentials`): `persist-credentials: false` on each; the two `changes` jobs keep the token for their `git fetch` |

Trust model: a data package chooses the server you connect to, so a
`.dp` is trusted configuration, not hostile input. Its parser is still
hardened against a malformed or hostile one.

Traps found on the way (do not rediscover these):

- **`shasum -c SHA256SUMS` only checks the files the manifest lists.**
  `dev/g1/transplants/` shipped two slf4j jars the manifest never
  named, so the pre-commit hook passed them unread, and CI ran no hash
  check at all. Witness, the new check against the old manifest:
  `[check-transplants] FAIL dev/g1/transplants/slf4j-api-1.7.30.jar:
  not listed in SHA256SUMS` (same for `slf4j-simple`). Both jars match
  Maven Central's published SHA-1 (`b5a4b6d…`, `e606eac…`), so nothing
  was swapped. **Guard:** `dev/check-transplants.sh` fails on a
  mismatch or an unlisted jar. It is the single check behind the hook,
  `make check-transplants` and an unconditional CI lint step. A
  one-byte flip in a copy fails it with `slf4j-api-1.7.30.jar: FAILED`.
- **commo trusted any certificate its CA had signed, client certs
  included.** `SSLCertChecker::checkCert` verified the server's chain
  with `X509_verify_cert` and no purpose, and commo skips the hostname
  check by design (ATAK parity). TAK deployments issue client and server
  certificates from one CA, so a `clientAuth`-only certificate (any
  enrolled user's, or a leaked data package's) passed as the server.
  Proven end to end on unpatched commo (before, below): the impostor
  leg connects. **Guard:**
  `patches/commo/0002-sslcertchecker-require-server-purpose.patch`
  sets `X509_PURPOSE_SSL_SERVER` on the store context. It also adds
  `#include "openssl/x509v3.h"`: the file's existing OpenSSL headers
  don't declare the constant, so the bare one-liner would not have
  compiled. OpenSSL's server purpose accepts a leaf with `serverAuth` or
  with no extendedKeyUsage at all (TAK Server's
  `serverAuth,clientAuth` included) and rejects a `clientAuth`-only leaf
  with `X509_V_ERR_INVALID_PURPOSE` (26). `test/tls-purpose.sh` pins it
  in CI: one throwaway CA, three leaves presented by
  `fake-cot-server.py --tls` to an atak-headless SSL client.
  OpenTAKServer's own profiles confirm both sides
  (`opentakserver/ca_config.py`, upstream master): its server
  certificate is `[ server ]`, `extendedKeyUsage = critical, clientAuth,
  serverAuth`, which passes; every user certificate is `[ client ]`,
  `extendedKeyUsage = critical, clientAuth`, which is exactly the
  impostor. Certificates signed with those two sections, `critical`
  flags and keyUsage included, run through commo's `checkCert` logic
  (OpenSSL 3): `ots-server` ACCEPT before and after; `ots-client` ACCEPT
  before, REJECT (26) after. So on a stock OpenTAKServer the attack
  worked before the patch, and the real server stays reachable after it.
  CI now proves the same through real commo: `tls-purpose.sh` signs two
  more leaves with those profiles, read from
  `test/fixtures/ots-cert-profiles.cnf`, and requires `ots-server` to
  connect and `ots-client` to be refused. The copy can go stale, so
  `dev/check-ots-profiles.py` compares it with upstream's `ca_config.py`
  (every `[ client ]` and `[ server ]` occurrence; the server template's
  `subjectAltName` is ignored because commo never checks the hostname).
  It runs nightly in `ots-profile-drift.yml`, not as a PR gate: a red
  run means upstream changed. It reads one text file and runs nothing of
  OpenTAKServer's. A live run against an OpenTAKServer is still worth
  doing when one is next stood up, for the handshake as a whole; no
  server was available on 2026-11-10.
- **atak-headless printed server-supplied text raw.** `headless:
  cot-received` collapsed only whitespace, so ESC, BEL and C1 sequences
  from a hostile server reached the terminal, where they can rewrite
  earlier output or retitle the window. Worse, `CotEvent.toString` (the
  track summary) printed parsed attributes, and XML lets an attribute
  carry a real newline (`&#10;`) or a C1 control. On main, a callsign
  `EVIL&#10;headless: track uid=forged …` prints a second, forged
  `headless: track` line, and those are the lines `run.sh` greps as test
  evidence:

  ```text
  headless: track uid=u-1 type=t callsign=EVIL
  headless: track uid=forged type=a-f-G-U-C callsign=FORGED lat=0 lon=0 lat=1.000000 lon=2.000000 time= fixes=1
  ```

  **Guard:** `CotXml.printable` turns C0 controls, DEL and C1
  (U+0080–U+009F, including the 8-bit CSI) into a visible `\xNN` and
  leaves other text, non-ASCII included, alone. `HeadlessCLI` runs it
  on `cot-received` (after the whitespace collapse), contact uids and
  `cot-unparsed` messages; `CotEvent.toString` runs it per field, so a
  track stays on one line. Escaping per field is deliberate: escaping
  the whole summary and restoring its line breaks would let a callsign
  holding the literal text `\x0a` forge a line all over again.
  `CotEventSelfTest` pins six cases, among them that exact callsign:
  `callsign=EVIL\x0aheadless: track uid=forged\x9b31m`, one line.
- **commo's HTTP paths can turn TLS verification off** (dormant):
  ATAK-CIV's `simplefileiomanager.cpp`, `missionpackagemanager.cpp` and
  `urlrequestmanager.cpp` set `CURLOPT_SSL_VERIFYHOST` to 0 on every
  https request (the streaming path skips the hostname check too, by
  design). (Corrected in §G1.20: `urlrequestmanager.cpp` checks the host
  name when its caller asks, as enrollment's `verifyHost` does.) `CURLOPT_SSL_VERIFYPEER` goes to 0 only when the caller
  passes no CA certs (`if (!ioCtx->caCerts)`, "accepts any cert from
  server") and for peer-hosted mission-package downloads. Given CA
  certs, `sslCtxSetup` installs them as the `SSL_CTX` store and curl
  verifies through libssl, which already applies the TLS-server
  purpose, so finding #1's patch is not needed there. (§G1.20: on macOS
  this was never true until 2026-11-13. commo linked Apple's libcurl,
  whose LibreSSL crashed on commo's OpenSSL 3 store; it holds now.) Pass 2 corrected
  the first reading ("patch these first"): the fix is a caller rule,
  not a commo patch, and patching `VERIFYPEER` on would break
  peer-hosted transfers. atak-headless calls none of them today.
  **Guard** (2026-11-13, §G1.20): `test/commo-https.sh` proves that a
  CA is verified, that another CA, a wrong host name and a client-only
  certificate are refused, and that no CA accepts anything. The caller
  rule stands: whoever wires data-package or mission sync (G3.4, G6
  rung 5) must always pass the truststore's CA certs to these calls
  ([issue #146](https://github.com/matteskes/macTAK/issues/146)).
- **The tracks DB was readable by every local account** (pass 2, #7).
  `--db` handed the path to the engine's sqlite open, which created the
  file under the default umask: 0644 on macOS. The file holds every
  position received from other users. **Guard:** `TrackStore` creates a
  new file 0600 before the open (sqlite reads an empty file as a new
  database and gives its `-journal`/`-wal` files the database's mode); an
  existing file keeps its mode. `run.sh` fails unless both clients' DBs
  are 600. A `null` path is the engine's `:memory:` database, so no file.
- **A layer file can make GDAL reach the network** (deep pass, #10).
  `OGR_Content2` calls `GDALOpenEx` with no allowed-driver list, so any
  registered driver may claim the file, and some follow references in
  it. Two were proven against a loopback listener (GDAL 3.8.4, Linux
  `ogrinfo -ro -al -so`, evidence below): an OGR VRT whose
  `SrcDataSource` is `/vsicurl/http://…` fetches that URL (HEAD and
  ranged GETs), and a GML file whose `xsi:schemaLocation` names a WFS
  `DescribeFeatureType` URL downloads it (`GML_DOWNLOAD_WFS_SCHEMA`
  defaults to YES). An OGR VRT can also point at another local file
  (`CSV:/path`). Impact: a hostile file reveals the client's address and
  the moment it was opened, and sends GETs to hosts the client can
  reach, such as services on localhost or the LAN. Today `LayerCLI`
  opens only files the user names. GDAL has no single switch that turns
  its network access off. Recorded without a fix by the owner's call on
  2026-11-10, which planned to deregister the other vector drivers in
  `dev/g1/jni-extra/mactak_gdal.cpp`. **Guard** (2026-11-13,
  [issue #147](https://github.com/matteskes/macTAK/issues/147)): the
  engine's layer opens pass GDAL an allowlist of drivers instead, and
  `test/gdal-network.sh` proves it against a loopback listener; §G1.19
  says why the allowlist went in the open call.

Evidence for #1 (CI, `cot-roundtrip.yml` dispatch runs). Before: the
test alone on `8b38d91`, unpatched commo (run 42741415679):

```text
[tls-test] ok   server-eku: accept
[tls-test] ok   server-noeku: accept
[tls-test] FAIL impostor: expected refuse
    headless: connecting 127.0.0.1:18091 ssl cert=client.p12 uid=tls-test-impostor callsign=TLS-impostor
    headless: iface-up
```

After: with the patch, on `237d36d` (run 42743222107):

```text
[g1-commo]   applied 0002-sslcertchecker-require-server-purpose.patch
[tls-test] ok   server-eku: accept
[tls-test] ok   server-noeku: accept
[tls-test] ok   impostor: refuse
    headless: iface-error CONN_SSL_PEER_CERT_NOT_TRUSTED
[tls-test] PASS: server certs accepted, client-only impostor refused
[g1-roundtrip] PASS — both ifaces up, B's presence+marker relayed to A, A's presence relayed to B, both persisted in the tracks DBs
```

The same rule, checked in C against commo's `checkCert` logic on
OpenSSL 3, for a TAK-style `serverAuth,clientAuth` leaf as well:
`server-eku`, `server-noeku`, `server-both` ACCEPT before and after;
`client-only` ACCEPT before, REJECT (26 invalid purpose) after.

OpenTAKServer's pinned profiles through real commo, on `ba7cef6`
(dispatch run 42851764473):

```text
[tls-test] ok   ots-server: accept
    headless: iface-up
[tls-test] ok   ots-client: refuse
    commo[ERROR] Error trying to make network connection for ssl:127.0.0.1:18093 - will retry (server certificate failed verification - check truststore)
    headless: iface-error CONN_SSL_PEER_CERT_NOT_TRUSTED
[tls-test] PASS: server certs accepted, client-only impostors refused (OpenTAKServer profiles included)
```

The drift check, same day: `[check-ots-profiles] OK: upstream [ client ]
and [ server ] match the pinned profiles` (this box and the PR's
`ots-profile-drift` job); exit 1 with `DRIFT [ server ]` on a copy of
upstream with `clientAuth` removed from the server profile.

Evidence for #2 (this box): `make check-transplants` →
`[check-transplants] OK: every transplant jar is listed and matches`;
shellcheck and `actionlint` clean; the hook end to end with the
manifest staged → `[pre-commit] OK`.

Evidence for #7 (CI, `cot-roundtrip.yml`). Before: the `run.sh` guard
alone on `239d51c` (dispatch run 42758526452):

```text
[g1-roundtrip] sqlite3 …/roundtrip-a.sqlite: 16 fix(es), 1 for B's marker
[g1-roundtrip] FAIL: roundtrip-a.sqlite has mode 644, want 600 (owner-only)
[g1-roundtrip] FAIL: roundtrip-b.sqlite has mode 644, want 600 (owner-only)
```

After: with the `TrackStore` fix, on `c6238ca` (run 42758809720):

```text
[g1-roundtrip] sqlite3 …/roundtrip-a.sqlite: 15 fix(es), 1 for B's marker
[g1-roundtrip] PASS — both ifaces up, B's presence+marker relayed to A, A's presence relayed to B, both persisted in the tracks DBs
```

Evidence for #10 (this box, GDAL 3.8.4, `ogrinfo -ro -al -so` on each
file; a Python listener on 127.0.0.1 logged the request paths):

```text
beacon.vrt   <SrcDataSource>/vsicurl/http://127.0.0.1:18555/beacon.geojson</SrcDataSource>
schema.gml   xsi:schemaLocation="… http://127.0.0.1:18555/gml-schema?SERVICE=WFS&REQUEST=DescribeFeatureType&TYPENAME=a"

listener:
/beacon.geojson
/beacon.geojson
/
/beacon.geojso1
/beacon.geojso1
/gml-schema?SERVICE=WFS&REQUEST=DescribeFeatureType&TYPENAME=a
```

## G1.15 — takkernel's `:shared` tests on 5.5 (2026-11-11, branch `g1/kernel-shared-tests`)

At the re-pin `make test-kernel` ran `:port` only: `:shared` does not
compile from public sources at 5.5 (`dev/spike/g55/NOTES.md` trap 11). Its
desktop MIL-STD-2525 glue (`gov.tak.platform.symbology.milstd2525`, under
`src/jre`) is written against a desktop `armyc2.c5isr` renderer that only
the TAK artifactory serves; the public build resolves one whose types are
Android `Bitmap`s, and `MilStd2525dInterop` / `RenderContextWrapper` fail
to compile. With that package left out, `shared` compiles and runs 297
tests, 43 failing. Every failure traces to the TAK-artifactory-only
pieces; none is a defect in code macTAK runs.

**Correction (2026-11-18, `../g3/NOTES.md` §G3.7, trap 14):** the 2525
glue doesn't need an artifactory-only renderer. android-port carries
Android-typed copies of the public renderer's `armyc2.c5isr` classes that
shadow it; with missioncommand's jars first, `:shared` compiles whole.

| Tests | Failures | Cause |
|---|---|---|
| `MilStd2525*Test` (7 classes, 67 tests) | 34 | They test the left-out package. Run without it, they resolve those classes from the android-port substitute's dex2jar'd Android ones (`Unknown Source` frames), whose symbol tables never initialize: `Cannot invoke "java.util.Map.size()" because "<local3>" is null` in `MilStd2525cSymbolTable.getAllSymbolDefs`, wrong defaults (`expected:<Point> but was:<LineString>`), one `UnsatisfiedLinkError` from GDAL's JNI |
| `ToolbarItemTest` (10 tests) | 9 | `gov.tak.api.commons.graphics.Bitmap.<init>` → `RuntimeException: Stub!`, as `:port`'s `BitmapTest` |

`dev/g1/kernel/kernel-tests.gradle` (was `port-tests.gradle`) leaves the
2525 package out of `:shared`'s main source set and its tests out of the
run, and excludes `ToolbarItemTest` by name, beside `:port`'s
`JavaResourceManagerTest` and `BitmapTest(s)`. It is an init script, so
upstream's build files stay untouched. `test-kernel.sh` runs
`:port:test :shared:test` with `--continue`:

```text
[g1-kernel-tests] PASS: :port:test :shared:test (artifactory-only code and tests excluded: kernel-tests.gradle)
port: 26 run, 0 failures, 0 errors, 0 skipped
shared: 220 run, 0 failures, 0 errors, 1 skipped
```

297 − 77 excluded (67 + 10) = 220. The one skip is upstream's own
`assumeTrue` in `Dt2FileTest.Dt2File_construction`. 4.6's `shared` needed
G0's `gradle-shared-test-deps.patch` (commons-math3, and
`ConfigMapMenuWidgetControllerTest` excluded); 5.5's needs neither, and
`ConfigMapMenuWidgetControllerTest` passes.

## G1.16 — commo names a QUIC failure's cause (2026-11-11, branch `g1/commo-quic-error-cause`)

`dev/spike/g55/NOTES.md` trap 8: a failed QUIC handshake reached commo's
log as `quic IO error during handshake` and nothing more. Two layers lost
the cause. `UdpSocket::sendto` and `recvfrom` threw a bare
`SocketException()` ("An unknown error occurred") on any error other than
would-block, so the errno was gone at the socket; and
`StreamingSocketManagement::QuicConnectionContext::connectionDoPost`
caught that exception and rethrew a fixed message, so even the bare text
was dropped. Spike 2 found `EISCONN` only with a throwaway errno probe.

`patches/commo/0006-quic-socket-error-cause.patch`:

- `netsocket.cpp`: a `socketErrorWhat(call)` helper reads `errno` right
  after the failed call (`WSAGetLastError()` on Windows, which upstream
  builds too) and both throws carry it, e.g. `recvfrom failed: Connection
  refused (errno 61)`. The error code stays `ERR_OTHER`.
- `streamingsocketmanagement.cpp`: the handshake's rethrow keeps
  `ERR_CONN_OTHER` and appends the caught message.

The guard is a third `make test-quic` leg, `cause`: a QUIC connection to a
loopback port with no listener. commo's socket is a connected UDP socket,
so the port-unreachable reply makes the next read fail with
`ECONNREFUSED`. `QuicStreamingTest` records every commo log line and
requires the interface error `CONN_OTHER` and the cause in the logged
failure. Same leg, before and after the patch:

```text
FAIL: commo logs the handshake failure's cause: Error trying to make network connection for quic:127.0.0.1:18192 - will retry (quic IO error during handshake)
PASS: commo logs the handshake failure's cause: Error trying to make network connection for quic:127.0.0.1:18192 - will retry (quic IO error during handshake: recvfrom failed: Connection refused (errno 61))
```

The accept and refuse legs, `make test-tls` and the hermetic CoT
round-trip stay green with the patch.

## G1.17 — `ManagedFeatureDefinition` consumer guards and pins for the 5.5 JNI patches (2026-11-12, branch `g1/managed-feature-definition-guards`)

Carried forward from `dev/spike/g55/NOTES.md` §JNI glue: the 5.5 guard
patches `jni-class-inits-new-in-55` and `common-managedlogger-guards`
had no test, and `ManagedFeatureDefinition`'s consumers still called
through the method IDs a failed `FeatureDefinition2_class_init` left
NULL, as `ManagedTextFormat2`'s did before
`textformat2-class-init-consumer-guards`.

`patches/managedfeaturedefinition-consumer-guards.patch` (the series is
now 39): `getRawGeometry`, `getName`, `getRawStyle` and `getAttributes`
return `TE_Err` when a method ID they call is NULL; `getGeomCoding` and
`getStyleCoding` return upstream's own fallbacks (`GeomGeometry`,
`StyleStyle`). The version-gated consumers (`getTimestamp`,
`getAltitudeMode`, `getExtrude`, `getTraits`) need nothing: the
constructor returns before the `IsInstanceOf` checks on a failed init,
so `version` stays 1.

The pins, in `make test-jni`:

- **Guards mode**, `featuredefinition_guards_test.cpp` (4 tests): a
  `ManagedFeatureDefinition` around a live Java `String` on the empty
  classpath. The constructor returns; every Java-backed consumer bails;
  `get()` fails at `Feature_create`'s raw-geometry read; the
  version-gated consumers return their defaults; the JNIEnv stays clean.
- **noslf4j mode**, a new third `run.sh` leg (`managedlogger_noslf4j_test.cpp`,
  2 tests): `JniTestsMain` under the java launcher with the kernel
  classpath minus `slf4j-api`, so `com.atakmap.coremap.log.Log`'s class
  init fails. One test checks that this is the case (slf4j and `Log`
  missing, `Pointer` present), so the leg can't pass by accident; the
  other logs at every level and checks the JNIEnv is clean. Reaching the
  tests at all means `System.load` survived `JNI_OnLoad`.

A/B on the dev Mac, each patch taken out alone:

| Without | Result |
|---|---|
| `managedfeaturedefinition-consumer-guards` | guards mode SIGSEGV in `jni_CallIntMethodV` from `ManagedFeatureDefinition::getRawGeometry` (`JavaBackedConsumersBailOut`) |
| the constructor hunk of `jni-class-inits-new-in-55` | guards mode SIGSEGV in `jni_IsInstanceOf` from the `ManagedFeatureDefinition` constructor (`ConstructorSurvivesFailedInit`) |
| `common-managedlogger-guards` | noslf4j leg fails: `System.load` throws `NoClassDefFoundError: Could not initialize class com.atakmap.coremap.log.Log` and the glue never loads |

The last differs from the spike's record (a SIGSEGV and an `hs_err`
file, through the smoke): under JDK 21 and `JniTestsMain` the pending
error escapes `JNI_OnLoad` instead. Either way the glue does not load
without the patch.

Not pinned: the `HeightmapStrategy`/`HeightmapParams` hunk of
`jni-class-inits-new-in-55`. Its lookups follow
`NativeElevationSource`'s in the same init, which fails first on any
classpath without the kernel, and all three classes ship in
`takkernel-engine`, so no real classpath reaches the new lookups with
them missing. The elevation consumers already go through `checkInit`
upstream, so they need no consumer guards.

## G1.18 — peer-to-peer QUIC, tested (2026-11-12, branch `g1/quic-peer`)

Carried forward from `dev/spike/g55/NOTES.md` §Commo: peer-to-peer QUIC
was untested and reported blocked on macOS, with commo's interface
scanner reading `lo0` as `127.51.68.120`. That does not reproduce on
`main` (5.5 commo, the six `patches/commo` patches). A probe of two
commo instances in one JVM found the scanner right and peer QUIC working
in all three shapes:

| Interface | Address mode | Scanner | Discovery | QUIC delivery |
|---|---|---|---|---|
| `lo0` | NAME | `UP 127.0.0.1` | yes | yes, to `127.0.0.1:4243` |
| `en0` | NAME | `UP 10.0.0.242` | yes | yes |
| `en0` | PHYS_ADDR (its MAC) | `UP 10.0.0.242` | yes | yes |

The spike's probe is not in the history, so its setup cannot be
replayed. `hwifscanner.cpp` and the macOS branch of
`InterfaceEnumerator::rescanInterfaces` are unchanged here.

The guard is a fourth `make test-quic` leg, `peer`
(`headless/test/QuicPeerTest.java`): A and B in NAME mode on `lo0`, no
server. A multicasts its SA to `239.2.3.1`; B adds A as a contact and
sends it a marker; the leg requires that B send to A's advertised QUIC
endpoint and that A receive the marker on its QUIC inbound. A/B: with
`patches/commo/0005-udpsocket-connected-sendto-macos` taken out, the leg
fails, B logging `Quic Tx socket init failed sendto failed: Socket is
already connected (errno 56)` and A receiving nothing; with it, all four
legs pass.

### Traps found on the way (do not rediscover these)

1. **commo advertises peer QUIC on 4243 whatever port the inbound
   listens on.** `CoTMessage::endpointForType` writes `<ip>:4243:quic`
   (ATAK's port); with A's QUIC inbound on 4245, B still sent to
   `127.0.0.1:4243` and nothing arrived. The test's receiving peer
   listens on 4243.

## G1.19 — layer files can't reach the network (2026-11-13, branch `g1/gdal-open-allowlist`, issue 147)

Security finding 10 (§G1.14): the engine opened a layer file with
`GDALOpenEx` and no list of allowed drivers, so any registered driver
could claim it, and some fetch what the file names. Reproduced on this
Mac's GDAL 3.13.3 through `atak-headless --layer`, the engine's own
import path: an OGR VRT whose `SrcDataSource` is `/vsicurl/http://…`
sent a HEAD to the listener, and a GML file whose `xsi:schemaLocation`
names a WFS `DescribeFeatureType` URL sent the GET. The GML driver also
wrote a `.gfs` schema file next to the input: opening a file wrote into
the user's folder.

### The fix: an allowlist in the open call

`patches/ogr-open-driver-allowlist.patch` (the series is now 43) passes
`GDALOpenEx` a list of allowed drivers at the engine's two unrestricted
vector opens:

- `OGR_Content2` (every layer `LayerStore` imports): GeoJSON, GPKG, KML,
  LIBKML, ESRI Shapefile, GPX and FlatGeobuf, chosen as formats that never
  follow references in a file. **That held for all but GeoJSON**, which
  fetches the URL in a legacy `crs` link (§Formats: ATAK 5.5 parity,
  below; [issue #167](https://github.com/matteskes/macTAK/issues/167),
  fixed in §G1.27).
  They cover what the engine was built to open:
  it attaches styles only to KML, GPX and Shapefile
  (`OgrFeatureDataSource.registerDrivers`), and `layer.sh` proves
  GeoJSON, GPKG, KML and Shapefile. A zipped Shapefile still opens: the
  driver list applies to the file inside the `/vsizip/` path.
- `OGDIFeatureDataSource`: only the OGDI driver, the one it exists for.
  The host doesn't register this source today.

The plan recorded in §G1.14 was to deregister every other vector driver
in `mactak_gdal.cpp`, with no engine patch. Two things made that the
weaker choice. First, the drivers come back: GDAL keeps one driver list
per process, and G2's imagery path calls `gdal.AllRegister()` through
the Java bindings (`GdalLibrary.init()`), so whichever of the two inits
ran last decided the list. Second, many drivers handle both rasters and
vectors, and the imagery and elevation paths need the raster ones.
A list in the open call has neither problem and touches nothing else.

### The guard

`test/gdal-network.sh` (`make test-gdal-network`, CI's native-engine
job) writes the two hostile files, pointed at `test/http-witness.py`, a
loopback listener that records every request.

- **The control:** stock `ogrinfo`, with every driver, must make the
  listener see a request for each file. That proves the files are
  hostile on this GDAL.
- **The engine:** `atak-headless --layer` must open each file without a
  single request, and must leave no `.gfs` behind.

A/B on the dev Mac:

| Engine | Control | `hostile.vrt` | `hostile.gml` | Canary |
|---|---|---|---|---|
| without the patch (42 patches) | both fetched | `HEAD /vrt-source.geojson` | `GET /wfs?…DescribeFeatureType…`, and wrote `hostile.gfs` | FAIL |
| with the patch (43) | both fetched | refused, no request (exit 1) | refused, no request (exit 1) | PASS |

With the patch, `layer.sh` passes all six legs (GeoJSON, two GPKG, KML,
two Shapefiles) and `make test-render` passes every gate.

### What it doesn't cover

- **Raster opens.** `GdalTileReader` (through the Java bindings),
  `GdalBitmapReader` and `GdalDatasetProjection2` opened rasters with every
  raster driver, and a raster VRT can name a `/vsicurl/` source too.
  **Fixed in §G1.26**, not with an allowlist in those open calls: GDAL
  opens a raster's `.ovr` with every driver, so the fix keeps GDAL offline
  for the whole process ([issue #155](https://github.com/matteskes/macTAK/issues/155)).
- **A layer format outside the list** (CSV, DXF, MapInfo, GeoJSONSeq and
  others) is now refused. The decision is ATAK 5.5's formats only
  ([issue #156](https://github.com/matteskes/macTAK/issues/156); see
  the next section).

### Formats: ATAK 5.5 parity (2026-11-13, issue 156)

**What ATAK 5.5 imports.** The app's vector overlay importers, at the pin
(`atak-civ` `9f6893d`, `atak/ATAK/app/…/importfiles/sort`, read from git
objects; the sparse `src/` leaves the app out):

- KML and KMZ;
- GPX;
- Shapefile, plain and zipped;
- **GeoJSON**, plain and zipped (`ImportGeoJsonSort`, `ImportGeoJsonZSort`,
  new since 4.6);
- **GML**, plain and zipped;
- GeoPackage.

GeoJSON and GML go through the engine's `ogr` provider (`GeoJSONSpatialDb`,
`GMLSpatialDb`). MVT tiles and ATAK's own DRW and LPT files have importers
of their own, outside this allowlist. Nothing in the 5.5 app imports
FlatGeobuf, CSV as an overlay (its CSVs are a contacts list and the track
export), DXF, MapInfo, TopoJSON, GeoJSONSeq or ESRIJSON.

**The decision:** parity as close as possible.

| Format | Decision | State |
|---|---|---|
| KML/KMZ, GPX, Shapefile, GPKG | keep | allowed |
| GeoJSON | keep: ATAK 5.5 imports it | allowed. Its `crs` link fetch is blocked (§G1.27, [#167](https://github.com/matteskes/macTAK/issues/167)) |
| FlatGeobuf | drop: no ATAK importer | dropped in G4.2a: not built, not allowed ([#156](https://github.com/matteskes/macTAK/issues/156)) |
| GML | add back: ATAK 5.5 imports it | allowed since G4.2a, opened by the GML driver alone with schema downloads, xlink resolution and `.gfs` writing off ([#168](https://github.com/matteskes/macTAK/issues/168)) |
| CSV, DXF, MapInfo, TopoJSON, GeoJSONSeq, ESRIJSON | stay out | refused |

Issue #156 also keeps a usability item: the refusal names the file's
format when GDAL can identify it. No code has changed yet.

**The probe.** Run on GDAL 3.13.3, the library the engine links. Each
hostile file was opened with stock `ogrinfo -if <driver>`, with the
engine's `LIBKML_RESOLVE_STYLE=YES`. Each file pointed at:

- `test/http-witness.py` on loopback, for network fetches;
- a FIFO outside its folder, whose blocked writer logs any open, for
  local reads of paths the file names.

| Driver | File | Requests | Opens outside the folder |
|---|---|---|---|
| KML, LIBKML | `NetworkLink` (http and path), external `styleUrl` and `schemaUrl` (http and path), icon `href` | 0 | 0 |
| LIBKML | the same file as a KMZ | 0 | 0 |
| **GeoJSON** | `crs` `link` with an http `href` | **1** (`GET /crs.wkt`) | 0 |
| GeoJSON | `crs` `link` with a local path; `crs` `name` set to a URL | 0 | 0 |
| TopoJSON | `crs` `link` with an http `href` | **1** | 0 |
| ESRIJSON | `spatialReference.wkt` set to a URL, `exceededTransferLimit` set | 0 | 0 |
| GeoJSONSeq, GPX (link hrefs), DXF | plain files | 0 | 0 |
| ESRI Shapefile | `.prj` holding a URL | 0 | 0 |
| CSV | `.csvt` and a `.prj` holding a URL; a WKT column | 0 | 0 |
| MapInfo | MIF/MID | 0 | 0 |
| MapInfo | a "view" TAB naming tables outside the folder | not settled: GDAL didn't recognise the test file | |

The GeoJSON fetch also happens through the engine's own import path:
`atak-headless --layer` imported the feature, and the witness logged
`GET /crs.wkt`. `test/gdal-network.sh` didn't catch it, because its
hostile files were a VRT and a GML file only. §G1.27 (#167) adds a
GeoJSON leg.

## G1.20 — commo's https paths verify, and don't crash (2026-11-13, branch `g1/commo-static-curl`, issues 157 and 146)

Started as security finding 4 (§G1.14, issue 146), which held that
commo's https paths (enrollment, FTPS file transfers, mission packages)
verify a server whenever the caller passes a CA. Running the real path
showed that, on macOS, they never had.

### What was wrong ([issue #157](https://github.com/matteskes/macTAK/issues/157))

commo checks a server by giving curl a callback
(`CURLOPT_SSL_CTX_FUNCTION`), which puts commo's CA into curl's
`SSL_CTX` with OpenSSL calls of its own (`X509_STORE_new`,
`SSL_CTX_set_cert_store`). That only works when curl's TLS library is
the very OpenSSL commo links. In our build it wasn't:

- **`libcommoncommo`** linked Apple's `/usr/lib/libcurl` (LibreSSL).
  `build-commo.sh` passed `-L$HB/lib -lcurl`, but Homebrew's curl is
  keg-only, so the linker took the SDK's.
- **`libcommoncommojni`** linked Homebrew's libcurl, through
  `curl-config --libs`, and that curl links `openssl@4`.
- commo itself uses `openssl@3`.

A commo process loaded three TLS libraries. Given a CA, commo put an
`openssl@3` certificate store into a LibreSSL `SSL_CTX`, and the JVM
died in LibreSSL's `SSL_CTX_free` (`EXC_BAD_ACCESS`), or the request
hung until curl timed out. With no CA, any certificate was accepted.
The Java binding's `curl_global_init` initialized the JNI library's
curl, not the core's. Canary 3 checked for a second OpenSSL among the
libraries' direct dependencies, so it never saw the OpenSSL behind a
shared libcurl. It's the same family as G1.4's trap 5 (two OpenSSL
runtimes in one process).

### The fix: one curl, static, on commo's OpenSSL

- **`dev/g1/fetch-curl.sh`** builds the curl release that Homebrew pins
  (8.23.0, same tarball and checksum) against `openssl@3`: static, HTTP,
  HTTPS, FTP and FTPS only, and no default CA bundle (commo always
  passes its own CA or turns verification off). Built as
  `fetch-ngtcp2.sh` builds ngtcp2, in about 30 s, and cached per curl and
  OpenSSL version.
- **Symbol hiding is off** in that build. curl's configure builds with
  `-fvisibility=hidden`, which in a static build leaves even
  `curl_easy_init` private to whatever links it. `libcommoncommo` must
  export curl's API, because the JNI library calls `curl_global_init`
  and has to reach that copy.
- **`build-commo.sh`** puts `libcurl.a` in its shim, so the core links
  it, plus curl's static dependencies (zlib, CoreFoundation,
  CoreServices, SystemConfiguration). It hands the JNI Makefile a
  `curl-config` that adds nothing, so the JNI library takes curl from
  `libcommoncommo`.
- **Canary 3** now fails if either library links any shared libcurl, or
  if `libcommoncommo` lacks curl or curl's OpenSSL backend.
- **Homebrew's curl** left the preflight, CI's install lines, the
  `Brewfile` and its lock: one Homebrew dependency fewer (issue 151).

### The guard: `test/commo-https.sh`

`make test-commo-https`, in CI's comms job. Certificate enrollment's
first request (`CommoHttpsTest`) against loopback HTTPS servers that
record each request (`http-witness.py --tls`), with a throwaway PKI:

| Leg | CA, host check, server | Result |
|---|---|---|
| trusted | CA 1, off, named 127.0.0.1 | connects; the request arrives |
| untrusted | CA 2, off, named | `SSL_UNTRUSTED_SERVER` (unable to get local issuer certificate), no request |
| host-match | CA 1, on, named | connects |
| host-wrong | CA 1, on, named 10.255.255.1 | `SSL_UNTRUSTED_SERVER` (no subject name matches 127.0.0.1), no request |
| client-only | CA 1, off, clientAuth-only certificate | `SSL_UNTRUSTED_SERVER` (unsuitable certificate purpose), no request |
| no-ca | none | connects: commo accepts any certificate |

A/B on the dev Mac: with `main`'s `build-commo.sh` (Apple's curl), the
five legs that pass a CA all crashed the JVM (exit 134), and only no-ca
"worked". With the fix, all six pass. `make test-quic`, `make test-tls`,
`make test-gdal-network`, `make test-app-comms` and the hermetic
round trip (`run.sh` against `fake-cot-server.py`) pass on the new
commo.

### Finding 4, settled ([issue #146](https://github.com/matteskes/macTAK/issues/146))

- **Given a CA, commo verifies:** the chain, and the TLS-server purpose
  (finding 1's rule), as the audit assumed. That's now true and proven.
- **Given none, commo accepts any certificate.** This is upstream's
  documented behaviour, and peer-hosted mission packages rely on it.
  So the rule stays a rule for callers: **every call macTAK makes to
  enrollment, file transfer, mission packages or cloud IO passes the
  truststore's CA.** macTAK makes none today. The first will be the
  Swift app's (G3.4 data packages and enrollment, G6 sync), through
  `CCommoShim`, which should refuse such a call without a CA.
- **Host names:** enrollment checks the host name when its caller sets
  `verifyHost`, as the host-match and host-wrong legs prove; macTAK's
  enrollment should set it. File transfers and mission packages never
  check, as in ATAK, whose TAK server certificates often don't name the
  address clients use. Accepted, as upstream's design, and recorded
  here.
- **Corrections to the audit:** `urlrequestmanager.cpp` does check host
  names when asked (§G1.14 said "every https request"), and the
  "verifies through libssl" sentence didn't hold on macOS until this
  fix.

## G1.21 — wave 7, batch 1: the feature wrappers' class inits (2026-11-13, branch `g1/wave7-feature-guards`, issue 142)

Wave 6 (§G1.8) left about 23 call sites that run a class init and never
read its result. Wave 7 guards their consumers, one area per PR
([issue #142](https://github.com/matteskes/macTAK/issues/142)).

### The audit on 5.5

`dev/g1/tools/wave6/class_init_audit.py dev/g1/build/engine/jni` (the
tree `build-native.sh` patches) finds **29** unread call sites, not 23:
the 5.5 re-pin added wrappers wave 6 never saw. Three don't count: the two
in `formats/c3dt` (3D Tiles isn't built) and `ManagedTextFormat2`, whose
consumers wave 6 guarded (F18). That leaves 23 files, about 300 JNI call
sites through the IDs those inits set, done in five batches by area:
feature (this one), db, elevation, core and renderer (with F-1, issue
141), then the rest.

### What batch 1 found

Reading the four feature wrappers turned up more than unread results:

- **Inits with no guards at all.** `ManagedFeatureCursor`,
  `ManagedFeatureSetCursor`, `ManagedFeatureDataStore2` and
  `feature/Interop.cpp`'s `Feature_interop_init` (8 of 80 lookups
  guarded) are 5.5 code outside wave 6's reach. A failed `findClass` went
  straight into `GetMethodID` on a NULL class, so the init itself
  crashed, before any consumer could.
- **`checkInit`'s result ignored.** `feature/Interop.cpp` initializes
  lazily through `checkInit()`; 16 of its marshals called it and went on
  regardless, into `NewObject` on NULL IDs.
- **A marshal that never initializes.** `Interop_marshal(…,
  FeatureSetQueryParameters)` doesn't call `checkInit` at all. As the
  first feature interop call in a process it crashed in `NewObject` even
  on a healthy JVM; some other call usually initialized the file first.
- **Two wrong method IDs** in `FeatureDataStore2_init`, on a healthy JVM:
  the `setFeatureSetsVisible` lookup was stored in
  `setFeatureSetVisible`'s slot, so the singular call reached the plural
  method with a `jlong` where Java expects an object (a crash in the GC's
  barrier), and the plural call went through a NULL ID; and
  `queryFeaturesCount()` without parameters called
  `queryFeatureSetsCount`, returning the feature-set count.

### The patches

- **`managedfeature-class-init-guards.patch`** (sorts after
  `jni-class-init-guards`, which touches `ManagedFeatureDataSource2`):
  every lookup in the four unguarded inits gets the house guard (`if(!x)
  return false;`; 132 lookups, 8 of them guarded already); constructors that call through the IDs
  return early on a failed init (`ManagedFeatureDataStore2`'s
  `IsInstanceOf`, `NewObject` and listener registration;
  `ManagedFeatureDataSource2`'s `getName`); each consumer bails before a
  NULL method ID (`TE_Err`, 39 of them; `parseVersion` returns 0;
  `ManagedFeatureDataSource2::parse` also checks the last `Content`
  lookup, since it is the only way to a `ManagedContent`); and every
  `checkInit` call in `feature/Interop.cpp` returns `TE_IllegalState` on
  a failed init, the marshal that skipped it included.
- **`managedfeaturedatastore2-method-ids.patch`**: the two upstream
  method-ID bugs.

The house guard makes one missing lookup disable a whole wrapper, so
before adding it, `dev/g1/tools/wave7/check_lookups.py` checked every
member lookup in the four inits against the 5.5 kernel jars, walking
superclasses and interfaces (`FeatureDataStore2.dispose` is inherited from
`gov.tak.api.util.Disposable`): 61 of 61, 38 of 38, 3 of 3 and 6 of 6
resolve. `ManagedFeatureDataSource2`'s init was guarded in wave 6.

### The guard: `jni-tests/feature_guards_test.cpp`

In `make test-jni` (`build-native.sh` canary 3), both modes:

| Mode | Pin | Without the patches |
|---|---|---|
| guards | each wrapper's constructor survives a failed init (wrapping a `String`) | SIGSEGV |
| guards | `ManagedFeatureDataStore2`'s consumers bail `TE_Err`, JNIEnv clean | SIGSEGV |
| guards | both cursors' consumers bail | SIGSEGV |
| guards | `ManagedFeatureDataSource2::parse` bails, `parseVersion` is 0 | SIGSEGV |
| guards | both query-parameter marshals return `TE_IllegalState` | SIGSEGV |
| kernel | `queryFeaturesCount()` over a recording `FeatureDataStore2` proxy returns the feature count | returns 3, the feature-set count |
| kernel | `setFeatureSetVisible` and `setFeatureSetsVisible` each reach their own Java method | SIGSEGV |

The kernel pins wrap `JniTestsMain.RecordingFeatureDataStore`, a
`java.lang.reflect.Proxy` over `FeatureDataStore2` that records each call
and returns different counts for the two count methods. With the
patches: guards mode 16 of 16, kernel 8 of 8, noslf4j 2 of 2; `layer.sh`,
`make test-gdal-network` and every `make test-render` gate pass.

### Traps

- **A kernel-mode test gets its JNIEnv from `jnitest::launcher_env()`.**
  `jni_env()` boots a JVM of its own and is NULL under the launcher; the
  first kernel pins failed on it before reaching any code.
- **A guarded init can still crash a pin through another file.** The
  query-parameter marshal pin crashed in `Feature_interop_init`, which
  the marshal's new `checkInit` guard reached first; that is how the
  unguarded 80-lookup init came to light. Pin each fix by calling it, not
  only the wrapper above it.

## G1.22 — wave 7, batch 2: the db wrappers (2026-11-13, branch `g1/wave7-db-guards`, issue 142)

The second of §G1.21's five batches: `ManagedDatabase2`,
`ManagedDatabaseProvider`, `ManagedQuery` and `ManagedStatement`, plus
`db/Interop.cpp`, whose `RowIterator_*` and `Bindable_*` helpers the
query and statement wrappers call.

### What batch 2 found

- **The inits were already honest.** Unlike batch 1's 5.5 wrappers, all
  five db inits predate 5.5 and got the house guard in wave 6
  (`jni-class-init-guards.patch`); `db/Interop.cpp`'s helpers already
  bail `TE_IllegalState` on a failed `checkInit`. What was left is the
  four constructors' unread `clinit` and the consumers behind them: 23
  methods and two destructors called through the IDs regardless.
- **`ManagedDatabaseProvider`'s init failed on every JVM.** It looks up a
  `DatabaseInformation(Uri, ProviderChangeRequestedListener)`
  constructor; 5.5 has only `(Uri)` and `(Uri, int)` (in both
  `takkernel-engine` and `android-port`). `create()` passed `null` for the
  listener anyway. On a healthy JVM the init returned false with its
  `NoSuchMethodError` still pending, and `create()` tripped over that at
  its first `ExceptionCheck`, returning `TE_Err` before reaching Java; had
  anything cleared the exception in between, `NewObject` went through the
  NULL constructor ID. Nothing in 5.5's JNI constructs this wrapper, so
  it never showed.
- **`RowIterator_isClosed` asked `moveToNext`.** Asking whether a cursor
  was closed advanced it a row (and answered whether there was one). It
  has no callers in 5.5's JNI either.

### The patches

- **`manageddb-consumer-guards.patch`** (sorts after
  `jni-class-init-guards`, which touches all five files): every consumer
  bails `TE_Err` before a NULL method ID (11 in `ManagedDatabase2`, 10 in
  `ManagedQuery`, 1 each in `ManagedStatement` and
  `ManagedDatabaseProvider::create`, which checks its three IDs); the
  `ManagedDatabase2` and `ManagedStatement` destructors skip `close` when
  its ID is NULL. `ManagedQuery::getType` also waits for the init to have
  read `CursorIface`'s `FIELD_TYPE_*` constants (`fieldTypesRead`, set
  last); before, a failure after the method lookups left them all 0, so
  a NULL column read as a blob and every other type as `TE_IllegalState`.
- **`manageddb-wrong-members.patch`**: the `(Uri)` constructor, and
  `isClosed` for `RowIterator_isClosed`.

`dev/g1/tools/wave7/check_lookups.py` now reads `env->` lookups, inits at
any indentation and calls split over lines (`ManagedDatabaseProvider`'s);
that is how it found the missing constructor. On the patched tree every
member lookup resolves: `DBIface` 12 of 12, `JDatabaseProvider` 4 of 4,
`QueryIface` 17 of 17, `JStatement` 2 of 2, `db/Interop` 10 of 10.

The constructors keep their unread `clinit` (none calls through an ID),
so `class_init_audit.py` still lists the four, as it does batch 1's
cursors; the consumers are the guard.

### The guard: `jni-tests/db_guards_test.cpp`

In `make test-jni`, both modes:

| Mode | Pin | Without the patches |
|---|---|---|
| guards | `ManagedDatabase2`'s 11 consumers bail `TE_Err`; its destructor survives | SIGSEGV |
| guards | `ManagedQuery`'s 10 getters bail `TE_Err` (moves and binds `TE_IllegalState`) | SIGSEGV |
| guards | `ManagedStatement::execute` bails; its destructor survives | SIGSEGV |
| guards | `ManagedDatabaseProvider::create` bails | SIGSEGV |
| kernel | `ManagedDatabaseProvider::create` reaches `IOProvider.createDatabase` with its URI, and the result's destructor reaches `close` | `TE_Err`, Java never reached |
| kernel | `RowIterator_isClosed` asks `isClosed` | asks `moveToNext`; reads false |

The kernel pins use `JniTestsMain.RecordingDb`: a recording proxy for
`RowIterator` and `DatabaseIface`, and an `IOProvider` subclass (an
abstract class, so no proxy) whose `createDatabase` records the URI.

### Traps

- **`android.net.Uri` is a `Stub!` in kernel mode** (G2 trap 16, met
  again): `ManagedDatabaseProvider::create` calls `Uri.parse`. Kernel
  mode now compiles G2's runtime `Uri`
  (`dev/g2/render/src/android/net/Uri.java`) into
  `native-dist/launcher-shims` and puts it ahead of the kernel jars, as
  the app's classpath does. The other kernel pins still pass;
  `CreateOnABadUriBailsClean`'s Java side (`DefaultIOProvider
  .createDatabase`) now gets past `Uri` and, in a plain JVM, still throws
  `Stub!` further in, so it still pins a Java failure surfacing as a
  clean `TE_Err`.
- **A failed member lookup leaves its `NoSuchMethodError` pending.** The
  house guard returns false without clearing it, so the next JNI call in
  the caller runs with an exception pending (`-Xcheck:jni` names it).
  Here it masked the NULL-ID `NewObject`; it is the same in every
  guarded init, and only matters when a lookup fails on a healthy JVM,
  which `check_lookups.py` rules out batch by batch
  ([issue #161](https://github.com/matteskes/macTAK/issues/161), fixed in
  §G1.28).

## G1.23 — wave 7, batch 3: the elevation wrappers (2026-11-13, branch `g1/wave7-elevation-guards`, issue 142)

The third of §G1.21's five batches: `ManagedElevationChunk` and
`ManagedElevationSource`, with the chunk cursor that `query()` returns.
The engine wraps any Java `ElevationSource` it is handed in a
`ManagedElevationSource` (`elevation/Interop.cpp`'s `Interop_adapt`);
that file's own lazy init and `checkInit` callers were already guarded.

### What batch 3 found

- **Both constructors call through the IDs.** `ManagedElevationChunk`
  reads `getType`, `getUri` and `getBounds`; `ManagedElevationSource`
  reads `getName`. On a failed init that is a NULL-ID call before any
  consumer runs.
- **The consumers called through the IDs regardless**, including six
  getters that return plain values (`double`, `bool`, `unsigned int`)
  and so have no error code to return.
- **The cursor's `getType` stored the type in the URI's member.** The
  string it returned was overwritten, or freed, by the next `getUri`, so
  a caller holding both read the URI twice. On a healthy JVM.
- **`QueryParameters`' constructor was looked up on `ElevationSource`.**
  `query()` built its `QueryParameters` with `NewObject(QueryParameters,
  ElevationSource.<init>)`, running the abstract base's constructor on an
  object of another class, which JNI doesn't allow. In 5.5 nothing shows:
  that constructor only calls `Object.<init>`, and `query()` sets every
  field `QueryParameters`' own constructor would have (the NaN defaults
  included). Fixed as hygiene, without a pin of its own.

### The patches

- **`managedelevation-consumer-guards.patch`** (sorts after
  `jni-class-init-guards`, which touches both files):
  - both constructors return early on a failed init, so the chunk has no
    type, URI or bounds and the source no name (all NULL);
  - the chunk's consumers bail before a NULL ID: `createData` and both
    `sample`s with `TE_Err`, `getResolution`, `getCE` and `getLE` with
    NaN, `isAuthoritative` with false, `getFlags` with 0; its destructor
    skips `dispose`;
  - `ManagedElevationSource::query` bails `TE_Err` unless every ID that
    it and the cursor it returns call through resolved (`queryResolved`:
    the init sets them in order, so a failure part way leaves the later
    ones NULL); `getBounds` returns NaN bounds;
  - `addOnContentChangedListener` registers a listener only when its
    removal can go through too (`listenersResolved`), so `remove` and
    the destructor's unbinding never meet a NULL ID.
- **`managedelevation-wrong-members.patch`**: the cursor's `getType`
  uses its own member, and `QueryParameters`' constructor is looked up on
  `QueryParameters`.

`check_lookups.py` passes on the patched tree: `ElevationChunk` 16 of 16,
`ElevationSource` 33 of 33, `elevation/Interop` 7 of 7. As with the
cursor-level guards in batch 1, the chunk cursor's getters take no guard
of their own: `query()` is their only way in, and it checks their IDs.

### The guard: `jni-tests/elevation_guards_test.cpp`

In `make test-jni`, both modes:

| Mode | Pin | Without the patches |
|---|---|---|
| guards | `ManagedElevationChunk`'s constructor survives; its consumers bail (`TE_Err`, NaN, false, 0); its destructor survives | SIGSEGV |
| guards | `ManagedElevationSource`'s constructor survives; `query` bails, `getBounds` is NaN, a listener isn't registered | SIGSEGV |
| kernel | the cursor's `getType` string survives a later `getUri` | reads the URI |

The kernel pin uses `JniTestsMain.RecordingElevation`, an
`ElevationSource` subclass whose `query` returns a one-row `Cursor`
proxy.

### Traps

- **`Port::String` keeps strings under 23 characters inline.** The first
  version of the kernel pin used a long URI and passed without the fix:
  the type sat in the `uri` member's inline buffer, and the long URI went
  to the heap, leaving those bytes alone. With both strings short, the
  upstream `getUri` overwrites the type in place, so the pin fails
  deterministically, without reading freed memory.

## G1.24 — wave 7, batch 4: the core and renderer wrappers (2026-11-13, branch `g1/wave7-core-renderer-guards`, issues 142 and 141)

The fourth of §G1.21's five batches: eight wrappers.

- **Core:** `ManagedLayer`, `ManagedVisibilityListener`, `ManagedProjection`,
  `ManagedRenderSurface`, `ManagedMapRenderer3` (in
  `ManagedMapRenderer2.cpp`).
- **Renderer (the GL wrappers G2's render path runs through):**
  `ManagedGLLayer2`, `ManagedGLLayerSpi2`, `ManagedGLMapRenderable2`.

### What batch 4 found

- **Three constructors call through the IDs:** `ManagedLayer`
  (`getName`), `ManagedGLLayer2` (`getSubject`, then `IsInstanceOf` on
  the GLLayer3 class) and `ManagedRenderSurface` (`IsInstanceOf` on the
  RenderSurface2 class).
- **Most consumers called through the IDs without checking them.** The
  exceptions are `ManagedProjection`'s six getters, guarded in wave 6;
  its `forward` and `inverse` weren't.
- **`MapRenderer3_init` failed on every JVM, at its second lookup.** F-1
  (issue 141) was one of **14** of its 19 lookups that name members 5.5
  doesn't have:
  - `GeoPoint` is in `com/atakmap/coremap/maps/coords`, not
    `coremap/coords`;
  - `IMapRendererEnums` is in `gov/tak/api/engine/map`, not
    `gov/tak/api/map`;
  - the focus-point getters are `getFocusPointOffsetX` and
    `getFocusPointOffsetY`;
  - the camera listener is `MapRenderer2$OnCameraChangedListener2`, and
    both of its signatures were missing their `;`;
  - `setFocusPointOffset` was looked up as `"isAnimating"` (F-1).

  Nothing in 5.5's JNI constructs `ManagedMapRenderer3`, so this never
  showed.
- **`getDisplayMode` and `getDisplayOrigin` inverted their success test.**
  `Interop_marshal` returns `TE_Ok` (0) on success. The getters used that
  as a bool, so on success they returned the default (`Globe`,
  `LowerLeft`), and on failure an uninitialized value.
- **`ManagedRenderSurface` kept one `isRenderSurface2` flag for the whole
  file.** Each new surface set it for all of them, so an older
  `RenderSurface2` asked the plain `getWidth` and `getHeight` once a plain
  surface had been made. A plain surface made before a `RenderSurface2`
  was then asked `getSurfaceWidth`, which it doesn't implement.
  `ManagedRenderContext` makes these surfaces, so this is a live path.
- **`ManagedMapRenderer2.h` reused `ManagedLayer.h`'s include guard.** A
  file that includes both headers loses whichever comes second. The batch
  4 test hit this first.

### The patches

- **`wave7-core-renderer-consumer-guards.patch`.** It is named `wave7-` so
  it sorts after every patch that touches these files (`projection-*`,
  `jnilayer2-*`, `jnilayerspi2-*`, `jni-renderable-*`,
  `jni-class-init-guards`).
  - The three constructors return early on a failed init. `ManagedGLLayer2`
    also sets `gllayer3` to false, which upstream left uninitialized on
    that path.
  - Each consumer bails before a NULL ID: `TE_Err`, or a neutral value
    (false, NaN, 0, `Globe`, `LowerLeft`), or nothing for `void`s.
  - The GL draw paths also check the `GLMapView` sync IDs they use.
  - A layer-visibility or surface-size listener is registered only when
    its removal can also go through.
- **`wave7-core-renderer-wrong-members.patch`:**
  - the 14 `MapRenderer3` lookups;
  - the two inverted success tests;
  - `isRenderSurface2` as a member of each surface (in the header);
  - `ManagedMapRenderer2.h`'s own include guard.

`check_lookups.py` now also reads the `SET_METHOD_DEFINITION` macro used
by four of these inits. On the patched tree every member lookup resolves:

| Init | Resolved |
|---|---|
| `Layer` | 5 of 5 |
| `OnLayerVisibleChangedListener` | 1 of 1 |
| `Projection` | 8 of 8 |
| `RenderSurface` | 8 of 8 |
| `MapRenderer3` | 19 of 19 (5 of 19 before) |
| `GLLayer2` | 8 of 8 |
| `GLLayerSpi2` | 1 of 1 |
| `GLMapRenderable2` | 6 of 6 |

### The guard: `jni-tests/core_renderer_guards_test.cpp`

In `make test-jni`, both modes:

| Mode | Pin | Without the patches |
|---|---|---|
| guards | `ManagedLayer` and `ManagedVisibilityListener` bail; no listener is registered | SIGSEGV (`CallObjectMethod`, the constructor's `getName`) |
| guards | `ManagedProjection`'s `forward` and `inverse` bail | SIGSEGV (`NewObject`) |
| guards | `ManagedRenderSurface` bails (NaN dpi, 0×0); no listener is registered | SIGSEGV (`IsInstanceOf`) |
| guards | `ManagedMapRenderer3` bails (false, `TE_Err`, `Globe`, `LowerLeft`) | SIGSEGV (`CallBooleanMethod`) |
| guards | `ManagedGLMapRenderable2`'s `release`/`getRenderPass`, and `ManagedGLLayer2`'s `start`/`stop`/`release` | SIGSEGV (`CallVoidMethod`) |
| kernel | `MapRenderer3_init` succeeds: `isAnimating` reaches Java | init fails; `isAnimating` reads false; Java is never reached |
| kernel | `getDisplayMode` and `getDisplayOrigin` return Java's `Flat` and `UpperLeft` | `Globe` and `LowerLeft` |
| kernel | a `RenderSurface2` made before a plain surface still reads 640×480 | 1×1 (the plain getters) |

- **Not pinned:** the GL draw paths and `ManagedGLLayerSpi2::create`,
  which need a GL view. Every `make test-render` gate runs them on a
  healthy JVM.
- **The kernel pins** use `JniTestsMain.RecordingCoreRenderer`, recording
  proxies for `MapRenderer3`, `RenderSurface` and `RenderSurface2`.
- **The "without the patches" column for kernel mode** was taken with
  only the guards patch applied, so it shows the upstream bugs and not
  the crashes.

### Traps

- **A guards pin run alone needs the `JniGuardsOnLoad` tests in front of
  it.**
  - `LocalJNIEnv` reads the global `JavaVM` that `JNI_OnLoad` stores
    before it fails. In the full suite, `onload_guards_test.cpp` runs
    first and sets it.
  - `--gtest_filter=<pin>` alone skips those tests, so every wrapper
    destructor crashes, **patched or not**. The batch 2 and 3 A/B runs
    were taken that way, so their "SIGSEGV unpatched" rows had no
    evidence behind them.
  - Batch 4 reran every wave 7 guards pin (batches 1 to 4, 16 pins) with
    `--gtest_filter='JniGuardsOnLoad.*:<pin>'`:
    - in a build without wave 7's eight patches, each one crashes in the
      NULL-ID JNI call it targets;
    - in the patched build, each one passes.

    The tables in §G1.21 to §G1.23 hold on that evidence.
  - Kernel-mode pins don't have this problem: under the launcher,
    `System.load` runs `JNI_OnLoad`.
- **A test that includes both `ManagedLayer.h` and `ManagedMapRenderer2.h`
  needs the header fix.** So the A/B builds carry the include-guard fix
  alone, in a throwaway patch, in place of the wrong-members patch.

## G1.25 — wave 7, batch 5: the rest (2026-11-13, branch `g1/wave7-rest-guards`, issue 142)

The last of §G1.21's five batches. It covers five files:

- `ManagedQMESourceLayer`, which has three inits: the layer, `TileExtents`
  and `File`/`List`/`Iterator`;
- `ManagedGeometryModel`;
- `jglbitmaploader.cpp`'s protocol handler;
- `jioproviderfactory.cpp`'s `IOProviderFactoryProxy`, which is the
  engine's filesystem once Java installs it;
- `jprojectionfactory.cpp`'s `ManagedProjectionSpi`.

### What batch 5 found

- **Every consumer called through the IDs without checking them:** 13 in
  the quantized-mesh layer, `intersect`, `handleURI`, 12 proxy methods
  and the SPI's `create`.
- **`AbstractInputStreamLoaderSpi_init` checked nothing.** It doesn't
  test `findClass` or `GetMethodID`, and returns true unconditionally.
  So a failed class lookup went straight into `GetMethodID` on a NULL
  class, inside the handler's constructor. Wave 6's audit counts this as
  a "fully masked" init, but the file was never patched.
- **`ManagedProjectionSpi::create` left a Java exception pending.** A
  Java SPI that throws returned `TE_InvalidArg` with its exception still
  pending. `ProjectionFactory3_create` then asked the next SPI, and
  returned to its caller, with the exception in flight. This is G2's
  `GLLayerSpi2` bug (G2 notes) in another factory, on a healthy JVM.

### The patches

- **`wave7-rest-consumer-guards.patch`.** It sorts after
  `jni-class-init-guards` and the three `ioproviderfactory-*` patches.
  - Each consumer bails with `TE_Err` (`intersect` with false) before a
    NULL ID, including the helper IDs it uses:
    - `File.getAbsolutePath`, the `List` iterator and the `TileExtents`
      getters in the quantized-mesh layer;
    - `File`'s constructor in the proxy;
    - `PointD`'s constructor in `intersect`.
  - The bitmap loader's init gets the house guard.
- **`wave7-rest-projectionspi-exception.patch`:** `create` reports and
  clears a Java exception and returns `TE_Err`, as G2's `GLLayerSpi2` fix
  does.

All seven inits resolve on the kernel jars (`check_lookups.py`): 13 of
13, 5 of 5, 4 of 4, 3 of 3, 1 of 1, 16 of 16 and 1 of 1.

### The guard: `jni-tests/rest_guards_test.cpp`

| Mode | Pin | Without the patches |
|---|---|---|
| guards | `ManagedQMESourceLayer`'s 13 consumers bail | SIGSEGV (`CallIntMethod`) |
| guards | `ManagedGeometryModel::intersect` is false | SIGSEGV (`NewObject`) |
| guards | `GLBitmapLoader.registerProtocolHandler` (the JNI entry) survives its handler's init | SIGSEGV (`GetMethodID` on a NULL class) |
| guards | the `IOProviderFactory` proxy, installed through its JNI entry, answers `TE_Err`; after the uninstall the default filesystem answers again | SIGSEGV (`NewObject`) |
| kernel | a Java `ProjectionSpi` whose `create` throws leaves the JNIEnv clean after `ProjectionFactory3_create` | the exception is still pending |

The A/B ran each guards pin with the `JniGuardsOnLoad` tests in front of
it (§G1.24, Traps).

- **Not pinned in guards mode:**
  - `handleURI` needs `AsyncBitmapLoader2` to drive it;
  - the projection SPI's guard would leave a registered SPI behind in the
    guards process. The kernel pin runs its `create` on a healthy JVM.
- **The kernel pin** uses `JniTestsMain.ThrowingProjectionSpi`, a
  `ProjectionSpi` proxy whose every call throws. It registers and
  unregisters through `ProjectionFactory`'s JNI entries.

### Wave 7, done

All 23 files from §G1.21's audit are guarded. `class_init_audit.py`
still lists 22 unread `clinit` locals. That is by design: those
constructors don't call through the IDs, so the guard is in their
consumers. The three constructors that did call through them now return
early.

Wave 7 also fixed upstream bugs on the way, several of them on a healthy
JVM:

- the `FeatureDataStore2` method IDs (§G1.21);
- the `DatabaseInformation` constructor and `RowIterator_isClosed`
  (§G1.22);
- the elevation cursor's `getType` and the `QueryParameters` constructor
  (§G1.23);
- `MapRenderer3_init`'s 14 lookups (F-1), the inverted display getters,
  the shared `isRenderSurface2` flag and the reused include guard
  (§G1.24);
- the projection SPI's pending exception (here).

Follow-ups:

- **Pending lookup exceptions:**
  [issue #161](https://github.com/matteskes/macTAK/issues/161), fixed in
  §G1.28.
- **`IOProviderFactoryProxy` ignores the error from `isFile` and
  `isDirectory`**, in `getFileCount`, `listFiles` and `length`. After a
  failed `isFile`, `b` still holds `exists`'s true, so a path whose
  `isFile` threw counts as one file. This is outside wave 7's class-init
  scope, so it is recorded here and not fixed
  ([issue #164](https://github.com/matteskes/macTAK/issues/164), fixed in
  §G1.29).

## G1.26 — imagery and elevation can't reach the network (2026-11-14, branch `g1/issue-155-raster-driver-allowlist`, issue 155)

Issue #155, the raster half of security finding 10 (§G1.19 left it
open). The engine opened imagery and elevation with every GDAL raster
driver, and some drivers fetch what a file names.

### Reproduced through the engine

On GDAL 3.13.3, `dev/g2/render/run.sh` opening a hostile file the way the
app does:

| File | As a basemap (`GdalLayerInfo` → `GdalTileReader`) | As elevation (`GdalElevationChunk`) |
|---|---|---|
| a raster VRT whose source is `/vsicurl/http://…` | `HEAD /vrt-source.tif` | `HEAD /vrt-source.tif` |
| a valid GeoTIFF beside a `.ovr` that is really such a VRT | `HEAD /ovr-source.tif` | no request |
| a `GDAL_WMS` service description | no request | 1,757 `GET /wms?…GetMap…` in one run |

Importing the VRT as a basemap also made `MobacMapSourceFactory` try to
parse it. MOBAC XML map sources are online tile definitions, so they are
a network path of their own, outside GDAL; ATAK has them by design.

### Why not a driver list in each open

The issue planned what §G1.19 did for vectors: a driver allowlist in each
raster open (`GdalLibrary.openImpl` in Java, `GDALOpen` in
`GdalBitmapReader` and `GdalDatasetProjection2`). A probe with stock GDAL
restricted to one driver (`-if`) showed that this can't work. For each
candidate driver it wrote a valid file and one hostile sidecar beside it,
then read the file and its smallest overview:

| Driver | `.ovr` is a VRT → `/vsicurl/` | `.msk` is such a VRT | `.aux.xml` with a URL as its SRS | `.aux.xml` naming a remote overview |
|---|---|---|---|---|
| GTiff, NITF, DTED, PNG, JPEG, JP2OpenJPEG, SRTMHGT | **fetched** | 0 | 0 | 0 |
| GPKG | 0 | 0 | 0 | 0 |

GDAL opens a raster's external overview with every registered driver,
whatever the main open allowed. So a driver list in the open call doesn't
cover the `.ovr` beside any allowed format. Two more probes found nothing:
a JPEG 2000 whose GMLJP2 `srsName` is a URL (0 requests), and a PAM
`<SRS>` holding a URL (0; PAM parses it with network access off).

### The fix: keep GDAL offline for the whole process

`keepOffline()` in `dev/g1/jni-extra/mactak_gdal.cpp` (macTAK's own code,
not a patch) runs right after each GDAL init registers the drivers: the
native one (`NativeGdal.init`, atak-headless and G2's `--layer`) and the
Java one, through `patches/gdal-offline-only.patch` (series of 54), which
makes `GdalLibrary.initImpl` call it after `gdal.AllRegister()`. It does
two things, because each misses what the other catches (stock
`gdal_translate`/`gdalinfo`, same hostile files):

| Setting | `.ovr` VRT → `/vsicurl` | `/vsicurl/<url>` opened directly | `GDAL_WMS` file |
|---|---|---|---|
| none | fetched | fetched | fetched |
| `GDAL_SKIP` = every driver outside the allowlist | 0 | **fetched** | 0 |
| `CPL_VSIL_CURL_ALLOWED_FILENAME=none` | 0 | 0 | **fetched** |
| both | 0 | 0 | 0 |

- **`GDAL_SKIP`** lists every registered driver outside one allowlist,
  appended to what it already holds (upstream's Java init skips MBTiles
  and GPKG). Every later `GDALAllRegister`, whichever init runs it, honours
  the option, so the drivers can't come back (§G1.19 found that the two
  inits re-register each other's drivers). It is comma-separated because
  driver names can contain spaces. The allowlist:
  - imagery and elevation, as the engine's `ImageryFileType` names them:
    GTiff, NITF (CADRG and CIB frames are NITF too), DTED, SRTMHGT,
    JP2OpenJPEG. MrSID and ECW are in that list too, but this GDAL
    doesn't have them;
  - PNG, JPEG and GIF, for the images in KMZ overlays (the engine decodes
    them itself, not through the KMLSUPEROVERLAY driver) and GeoPackage
    tiles;
  - MEM, which the engine creates by name (`BitmapFactory2`,
    `GriddedCoverage`);
  - the layer formats of `patches/ogr-open-driver-allowlist.patch`:
    GeoJSON, GPKG, KML, LIBKML, ESRI Shapefile, GPX, GML, OGDI.
    The two lists must change together (G4.2a dropped FlatGeobuf, #156,
    and brought GML back, #168).
- **`CPL_VSIL_CURL_ALLOWED_FILENAME=none`** admits only a path named
  `none`, compared against the whole `/vsicurl/…` name, so every curl file
  system refuses every path: `/vsicurl`, `/vsicurl_streaming`,
  `/vsicurl?url=`, `/vsizip` over curl, `/vsis3` and `/vsiaz` each fetched
  without it and made no request with it. `CPL_VSIL_CURL_ALLOWED_EXTENSIONS`
  would not do, because a URL can end in any extension: a URL ending in the
  allowed one fetched.

The existing vector allowlist in the open calls stays as a second layer.

### The guard

`dev/g2/render/test/gdal-network.sh`, in `make test-render` (CI's render
job): the three hostile files above, each opened first by stock
`gdal_translate` (the control, which must fetch), then by the engine in
the four pairings that fetched before the fix. A/B on the dev Mac:

| Engine | Control | VRT as basemap | VRT as elevation | `.ovr` as basemap | WMS as elevation | Canary |
|---|---|---|---|---|---|---|
| without the patch | all 3 fetched | `HEAD /vrt-source.tif` | `HEAD /vrt-source.tif` | `HEAD /ovr-source.tif` | 1,757 GETs | FAIL |
| with the patch | all 3 fetched | 0 | 0 | 0 | 0 | PASS |

With the fix, `make test-render` (the GeoTIFF and elevation gates among
it), `layer.sh`'s six legs, `make test-gdal-network` and
`make test-gdal-projection` all pass.

### What it doesn't cover

- **GeoJSON's `crs` link** ([issue #167](https://github.com/matteskes/macTAK/issues/167))
  still fetched: `atak-headless --layer` sent `GET /crs.wkt` with this fix
  in. OGR resolves the link with GDAL's own HTTP client (`CPLHTTPFetch`),
  not a curl file system, and GeoJSON is an allowed driver. **Fixed in
  §G1.27.**
- **MOBAC map sources** reach the network through the engine's own Java
  tile client, by design. When imagery arrives from other people (G6),
  which map sources may load needs a decision of its own.

## G1.27 — GDAL's HTTP client refuses every request (2026-11-14, branch `g1/issue-167-gdal-http-fetch`, issue 167)

**The bug.** A GeoJSON file with a legacy `crs` link
(`"crs": {"type": "link", "properties": {"href": "http://…"}}`) made
the engine fetch the `href` when the file was imported. GeoJSON is an
allowed layer driver (§G1.19), and §G1.26's lockdown didn't stop it:
OGR resolves the link through GDAL's own HTTP client, `CPLHTTPFetch`,
not a curl file system, so `CPL_VSIL_CURL_ALLOWED_FILENAME` doesn't
apply.

**The reference.** ATAK 5.5 (`atak-civ` @ `9f6893d`) sets no option that
limits GDAL's network use: its `GdalLibrary` inits set `GDAL_SKIP`,
`GDAL_DATA`, logging and `GDAL_DISABLE_READDIR_ON_OPEN`, and its GDAL
build (`takthirdparty/mk/gdal.mk`) links curl. So ATAK fetches the link
too. macTAK closes it, as it did #147 and #155.

**The fix.** `keepOffline()` (`jni-extra/mactak_gdal.cpp`), which both
GDAL inits call, now also installs a process-wide fetch callback with
`CPLHTTPSetFetchCallback`. The callback refuses every request: it raises
a GDAL error naming the URL and returns a failed result. The GDAL 3.13.3
source (`port/cpl_http.cpp`) set three constraints:

- **The callback can't return null.** `CPLHTTPFetchEx` falls through to
  curl when the global callback returns null. So it returns a
  `CPLHTTPResult` with `nStatus` 1 and an error message, which callers
  free with `CPLHTTPDestroyResult`. A `CLOSE_PERSISTENT` call gets one
  too, and GDAL frees it.
- **It has to be the global callback.** The push and pop stack
  (`CPLHTTPPushFetchCallback`) is per thread, so it would cover only the
  thread that pushed it.
- **`CPLHTTPMultiFetch` doesn't use callbacks.** No GDAL code calls it
  (it's an API entry point only), so the callback covers every
  `CPLHTTPFetch` caller. Besides the GeoJSON driver, that includes OSR's
  URL resolution, the GML and GMLAS schema and xlink fetches, and the
  web-service drivers, which `GDAL_SKIP` already removes.

**The result.** The import still works: the feature is stored at the
right coordinates, and with no CRS read the file falls back to GeoJSON's
default, WGS 84. The engine logs
`ERROR 1: macTAK keeps GDAL offline: refused http://…/crs.wkt`.

### The guard

`test/gdal-network.sh` (`make test-gdal-network`, CI's native-engine
job) gains a third hostile file, `hostile.geojson`, whose `crs` link
names the witness. A/B on the dev Mac:

| Engine | Control (`ogrinfo`) | `hostile.vrt` | `hostile.gml` | `hostile.geojson` | Canary |
|---|---|---|---|---|---|
| without the callback | all 3 fetched | 0 | 0 | `GET /crs.wkt` | FAIL |
| with the callback | all 3 fetched | 0 | 0 | 0 | PASS |

With the fix, `layer.sh`, `make test-gdal-projection`, and the render
tests `gdal-network.sh`, `geotiff.sh` and `elevation.sh` pass.

## G1.28 — a failed class init leaves the JNIEnv clean (2026-11-14, branch `g1/issue-161-class-init-clears-exception`, issue 161)

**The bug.** Every guarded JNI class init returns false as soon as a
member lookup fails. A failed `GetMethodID`, `GetStaticMethodID`,
`GetFieldID` or `GetStaticFieldID` leaves `NoSuchMethodError` or
`NoSuchFieldError` pending, and nothing cleared it. The init's caller
then made its next JNI calls with an exception pending, which JNI
doesn't allow. §G1.22 found it on `ManagedDatabaseProvider`, where it
hid a NULL-ID `NewObject`.

**The reference.** Upstream's inits (`atak-civ` @ `9f6893d`) don't check
their lookups at all, so the same failure there runs on into calls
through NULL IDs. There is nothing to follow; this completes the house
guard that waves 5–7 added.

**Where the fix goes.** About 570 lookups are guarded across the patch
series, but they all sit in 65 init functions, and the survey of the
patched tree found every one of them called from exactly one kind of
place: a `static bool` initializer, which runs the init once and caches
the result (69 sites in 61 files; some chain inits with `&&`). So the fix
is at those 69 sites, not the 570 lookups:

- `common.h`/`common.cpp` gain
  `ATAKMapEngineJNI_clearClassInitException(env, initialized)`. If an
  exception is pending, it reports it (`ExceptionDescribe`) and clears
  it, then returns `initialized`. Each site becomes
  `static bool clinit = ATAKMapEngineJNI_clearClassInitException(env, X_init(env));`.
- It clears whatever the init left, whether the init returned false or
  not. It runs once per init, so a failure is reported once, with the
  missing member's name.
- **It takes a null `JNIEnv*`.** With no JVM attached, `LocalJNIEnv`
  holds null; `ATAKMapEngineJNI_findClass` returns NULL for it and the
  init fails cleanly. The first version dereferenced it and crashed
  guards mode in `JniGuardsTextFormat2.FactoryCreateTextFormatBailsOut`.
  Sites that held a pointer (`*env`) pass the pointer, so a null never
  arrives as a reference, whose address the compiler may assume is
  non-null.
- The patch is `wave7-sweep-class-init-clears-exception.patch`, named to
  sort last, because its hunks sit beside the other wave 7 patches'.
  It was generated by script over the patched tree, keeping each file's
  line endings (eight `tilematrix`, `renderer` and `jnativecontrol` files
  are CRLF; the first attempt rewrote them as LF and failed to apply).

**Not covered.** `interop/JNINotifyCallback.cpp`'s `init()` takes no
`JNIEnv` (it makes its own `LocalJNIEnv`) and has no guards; it is on
§The defensive roster's "not this wave" list. Its caller returns early
on a pending exception.

### The guard

A fourth `jni-tests/run.sh` leg, **missing-member mode**
(`missing_member_test.cpp`, 2 tests). `JniTestsMain` runs under the java
launcher with `jni-tests/missing-member/android/net/Uri.java`, a `Uri`
without `parse(String)`, ahead of the kernel jars. Every class loads, but
`ManagedDatabaseProvider`'s init fails its `Uri.parse` lookup, a failure a
healthy JVM never shows.

- `TheVectorIsInPlace` checks that `Uri` loads and `Uri.parse` doesn't, so
  the leg can't pass by accident.
- `FailedProviderInitLeavesTheEnvClean` constructs the provider and checks
  the JNIEnv is clean, then that `create()` bails `TE_Err` and leaves it
  clean.

A/B on the dev Mac:

| Engine | `TheVectorIsInPlace` | `FailedProviderInitLeavesTheEnvClean` |
|---|---|---|
| without the patch | ok | FAIL: `NoSuchMethodError: parse` pending after the constructor |
| with the patch | ok | ok; the error is reported once and cleared |

With the patch, all four `run.sh` legs pass (guards 31, kernel 15,
noslf4j 2, missing-member 2), as do `layer.sh`, `make test-gdal-network`,
`make test-gdal-projection` and `make test-render`. No
`NoSuchMethodError` or `NoSuchFieldError` appears in the render log, so
on a healthy JVM the helper has nothing to report.

## G1.29 — the filesystem proxy fails when a query fails (2026-11-14, branch `g1/issue-164-ioprovider-query-errors`, issue 164)

**The bug.** `IOProviderFactoryProxy` (`jioproviderfactory.cpp`) is the
engine's filesystem once Java's `IOProviderFactory.installFactory` runs.
Its `getFileCount`, `listFiles` and `length` each ask `exists`, then
`isFile`, then `isDirectory`, into one flag `b`, and checked only
`exists`' result. A failed `isFile` left `b` at `exists`' true, so the
path read as a file:

- `getFileCount` counted it as one file, with `TE_Ok`;
- `length` called Java's `length` on it and returned that, with `TE_Ok`;
- `listFiles` refused it with `TE_InvalidArg`, as a file.

A failed `isDirectory` after `isFile` said "not a file" left `b` false,
and each method returned `TE_IllegalState`, which names the wrong cause.

**The reference.** Upstream (`atak-civ` @ `9f6893d`) has the same code;
§G1.25 found it and left it out of wave 7's scope.

**The fix.** `wave7-rest-ioprovider-query-errors.patch` checks the code
after each of the six `isFile` and `isDirectory` calls
(`TE_CHECKRETURN_CODE`), so each method returns `TE_Err` when a query
fails. It sorts after `wave7-rest-consumer-guards.patch` and the three
`ioproviderfactory-*` patches, whose code it edits.

### The guard

Six kernel-mode tests, `JniKernelFilesystemQueryFails` in
`ioprovider_kernel_test.cpp`, one per unchecked call. They run the proxy
over `JniTestsMain$ScriptedIsDirectory`, a Java `IOProvider` whose
`exists` is always true and whose `isDirectory` answers from a script
(true, false, or throw). Java's `IOProviderFactory.isFile` is
`exists && !isDirectory`, so the script picks which of the proxy's
queries fails. The `IO_` entry points ask some of these queries
themselves first: `IO_listFiles` needs a directory and `IO_length` a
non-directory before they reach the proxy.

`registerProvider` works once per process, so the fixture swaps
`IOProviderFactory`'s private `ioProvider` field by reflection and puts
it back in `TearDown`; the other kernel tests run unchanged.

A/B on the dev Mac (`TAKErr` values):

| Test | `isDirectory` answers | Without the patch | With it |
|---|---|---|---|
| `GetFileCountWhenIsFileFails` | throw | `TE_Ok`, count 1 | `TE_Err` |
| `GetFileCountWhenIsDirectoryFails` | true, throw | `TE_IllegalState` | `TE_Err` |
| `ListFilesWhenIsFileFails` | true, throw | `TE_InvalidArg` | `TE_Err` |
| `ListFilesWhenIsDirectoryFails` | true, true, throw | `TE_IllegalState` | `TE_Err` |
| `LengthWhenIsFileFails` | false, throw | `TE_Ok` (Java's length) | `TE_Err` |
| `LengthWhenIsDirectoryFails` | false, true, throw | `TE_IllegalState` | `TE_Err` |

Each test also checks the JNIEnv is clean. With the patch, kernel mode
passes 21 of 21 and the other `run.sh` legs pass, as do `layer.sh`,
`make test-gdal-network`, `make test-gdal-projection` and
`make test-render`.

**Trap.** `IOProvider` is abstract down to `createDatabase`; the first
build of the scripted provider failed in `javac` inside
`build-native.sh`'s canary. Compiling `JniTestsMain.java` against
`mactak_kernel_classpath` first takes seconds, a full build minutes.

## G1.30 — macTAK builds its own GDAL and PROJ (2026-11-14, branch `deps/own-gdal-proj`, bundling plan PR A)

The first of four PRs toward a bundled, OpenSSL-3-only runtime (for
issues #151 and #152). The owner's decisions: build GDAL and PROJ from pinned sources with
only the drivers macTAK allows, stage them by script with CI caching it, and
land the work as phased PRs. `dev/deps/README.md` is the reference; this
section records what was found on the way.

**What the inventory found.**

- **Homebrew moved its own builds to OpenSSL 4.** Its GDAL links OpenSSL 4
  directly and through libpq, thrift and Homebrew's curl, and curl reaches
  PROJ, poppler, netcdf, cfitsio and xerces-c. The engine process loaded
  OpenSSL 3 (commo, the JNI glue) and OpenSSL 4 (GDAL) together.
- **Homebrew's GDAL closure is 86 packages, 221 dylibs, 196 MB.**

**What changed.** `dev/deps/build-deps.sh` builds PROJ 9.9.0, GDAL 3.13.3 and
libspatialite 5.1.0, the versions Homebrew ships, from `dev/deps/deps.lock`:
no curl, no TLS, 25 GDAL drivers, 35 MB. `build-native.sh` runs it and puts
its `include/` and `lib/` ahead of Homebrew's on all five targets.
`fetch-gdal-java.sh` builds the Java bindings from the same pin, which
retires its per-version checksum table. The run scripts, `atak-headless` and
`app/bundle.sh` take GDAL's data from it. Homebrew's `gdal` stays installed,
for the test controls (an `ogrinfo` that can fetch) and the fixture scripts.

**Result.** The engine, JNI glue, commo and GDAL Java bindings load no
OpenSSL 4, and one libgdal and one libproj. Homebrew packages loaded at
runtime: 30, down from 86. GnuTLS and its dependencies, through commo's
libmicrohttpd, are PR B's.

### Traps

- **GDAL 3.13 registers VRT even with `GDAL_ENABLE_DRIVER_VRT=OFF`.** Its
  CMake builds VRT as a built-in driver, which defines `FRMT_vrt` anyway.
  VRT is on `gdal-drivers.txt` as always built; `keepOffline()` skips it.
- **libspatialite 5.1.0 doesn't build against libxml2 2.15**, which removed
  the nanoHTTP API its WFS client calls (Homebrew carries a Debian patch).
  Built with `--disable-libxml2`: the engine uses neither its XmlBLOB
  functions nor its WFS client.
- **A blanket `-I$(brew --prefix)/include` puts Homebrew's installed
  spatialite headers ahead of the tarball's.** Include paths are per
  package.
- **Homebrew's libgeotiff links Homebrew's PROJ**, a second PROJ in the
  process. GDAL uses its internal libgeotiff (symbols renamed).
- **No copy of the libraries next to the engine.** GDAL's Java bindings and
  the engine both reach libgdal through an rpath to `dev/deps/dist/lib`;
  a copy in `native-dist` would have been a second libgdal instance.
- **GNM is off**, so the Java bindings drop `org.gdal.gnm`; only the
  android-port transplant jar's GDAL 2.4-era classes name it.
- **Ninja reuses objects across pins** when the build directory survives;
  `build-deps.sh` wipes it each time.

### The guards

`make check-deps` (`dev/deps/check.sh`), in CI's native and render jobs:

| Guard | Fails on | Checked against |
|---|---|---|
| `check-gdal-drivers.sh` | any registered driver not in `gdal-drivers.txt`, or one missing | the 25 drivers |
| `check-closure.py` | OpenSSL 4, Homebrew curl or libpq, Homebrew GDAL/PROJ/libspatialite, a second libgdal or libproj | Homebrew's own `libgdal`: FAIL (OpenSSL 4, libpq, Homebrew PROJ and libspatialite); this build: PASS |

With the build, every suite passes on the dev Mac: the engine's four canary
suites, `layer.sh`, `make test-gdal-network` (with #167's GeoJSON leg),
`make test-gdal-projection`, `make test`, `make test-render`,
`make test-shell`, `make app`, and an exit run whose datum check reads
54.692 m and 215.059 m, as before.

## G1.31 — one TLS stack: OpenSSL 3 (2026-11-14, branch `deps/openssl3-only`, bundling plan PR B)

After §G1.30 the process still held two TLS stacks besides OpenSSL 3:
GnuTLS, through Homebrew's libmicrohttpd (commo), and LibreSSL, through
Apple's `/usr/lib/libcurl` (the engine).

**commo's web server.** commo serves mission packages from libmicrohttpd,
started without TLS (`missionpackagemanager.cpp`). Its local HTTPS port is
commo's own OpenSSL proxy in front of that plain server (`httpsproxy.cpp`),
so libmicrohttpd's HTTPS code was never used. Homebrew's build linked
GnuTLS anyway, and with it nettle, gmp, p11-kit, libtasn1, libidn2 and
libunistring. `dev/g1/fetch-microhttpd.sh` builds the same release
(1.0.10, Homebrew's checksum) static with `--disable-https`, cached like
`fetch-curl.sh`; `build-commo.sh` links that archive. Homebrew's
`libmicrohttpd` leaves the Brewfile and every workflow.

**The engine's curl.** Three engine sources call curl: `HttpProtocolHandler`,
`URIOfflineCache` and `jlibcurlhttpclientbuilder.cpp`. They linked Apple's
libcurl, whose TLS is LibreSSL. `HttpProtocolHandler` sets
`CURLOPT_SSL_CTX_FUNCTION` and edits the `SSL_CTX` with OpenSSL calls
(`X509_STORE`, its own trust store): the mix that crashed commo in #157,
latent here because nothing in macTAK reaches it yet (ATAK registers Java
protocol handlers, and the engine's default HTTP client is OkHttp).
`build-native.sh` now runs `fetch-curl.sh` and links its static OpenSSL 3
curl into `libtakengine`, which exports curl's API; the JNI glue links no
curl, and its calls bind to `libtakengine`'s copy (`nm -m`: "from
libtakengine"), as commo's JNI library binds to `libcommoncommo`'s. The
process holds two copies of that curl, the engine's and commo's, on the
one OpenSSL 3.

**Not decided here.** `fetch-curl.sh`'s curl has no CA bundle, by design
(commo always passes its CA). `LibcurlHttpClientBuilder` sets a CA path on
Android only, so over HTTPS on macOS it now fails verification rather
than trusting the system roots through Apple's curl. Nothing uses it yet;
when G3 does, it needs a CA decision (for example the system roots through
`CURLSSLOPT_NATIVE_CA`).

### The guards

- `check-closure.py` now also fails on GnuTLS and on Apple's
  `/usr/lib/libcurl`. A/B: the engine as built before this change fails
  (`libtakengine` and `libtakenginejni` load `/usr/lib/libcurl.4.dylib`), and
  Homebrew's `libmicrohttpd` fails (GnuTLS). This build passes: 151
  libraries, one TLS stack.
- `make test-mp-server` (new, `test/mp-server.sh`, CI's comms job):
  `MissionPackageServerTest` starts commo's web server on its plain port and
  its HTTPS port, and a GET for an unknown transfer must come back 404 from
  both, so the server behind the proxy is pinned. It's a guard, not a bug
  test: nothing tested this server before.

Homebrew packages loaded at runtime: 22 (30 after §G1.30, 86 before it).

With the change, these pass on the dev Mac: the engine's four canary
suites, `make test-tls`, `make test-commo-https`, `make test-quic`,
`make test-mp-server`, the hermetic round trip (`run.sh 15` against
`fake-cot-server.py`), `layer.sh`, `make test-gdal-network`,
`make test-gdal-projection`, `make test`, `make test-render`,
`make test-shell` and `make app`.

## G1.32 — the app bundle carries its own natives (2026-11-16, branch `deps/bundle-rpath`, bundling plan PR C, issue 152)

**The problem.** `make app` copied `native-dist` into the bundle as it was.
The engine still found GDAL, PROJ and libspatialite through an absolute
rpath to `dev/deps/dist/lib`, the Homebrew libraries through
`/opt/homebrew/...` paths and an `/opt/homebrew/lib` rpath, ANGLE through
`dev/g2/angle-dist`, and GDAL's and PROJ's data through absolute paths in
`launch.json` and in PROJ's build. On any other Mac it would load nothing.

**What changed.**

- **`dev/deps/stage-runtime.py`** walks the closure of the engine, its JNI
  glue, ANGLE, GDAL's Java bindings and commo, with `check-closure.py`'s
  resolver, and copies all 134 libraries into one directory. Each gets the
  install name `@rpath/<name>`, every reference to another becomes
  `@rpath/<name>`, its rpaths are replaced by `@loader_path`, and it is
  ad-hoc signed again. A manifest records each one's source and SHA-256.
- **`app/bundle.sh`** stages into `Contents/Frameworks` (87 MB) and copies
  GDAL's data and PROJ's `proj.db` into `Resources/engine/gdal` and
  `proj` (11 MB). `launch.json` names them relative to the engine
  directory, including a new `environment` map, `GDAL_DATA` and
  `PROJ_DATA`, which the app sets before the JVM starts
  (`LaunchConfig.applyEnvironment`): GDAL and PROJ read them in place of
  the build tree's paths. The `MacTAK` executable carries the
  `@executable_path/../Frameworks` rpath.
- **commo** is named `@rpath/libcommoncommo.dylib` at the source
  (`build-commo.sh`), with an `@loader_path` rpath on its JNI library, so
  the Swift package links `native-dist`'s commo directly and
  `app/stage-commo.sh` is retired (G3 trap 2). The engine was already
  `@rpath/libtakengine.dylib`; the issue's note on it was out of date.

### The guards

| Guard | Where | Checks | A/B |
|---|---|---|---|
| `check-bundle.py` | end of `app/bundle.sh`; `make check-runtime` in CI's render job | every Mach-O file: no absolute dependency outside `/usr/lib` and `/System`, no absolute rpath, every `@rpath` reference resolves inside the bundle with the file's own rpaths | the bundle `make app` built before: FAIL (absolute rpaths into `dev/deps/dist`, `angle-dist` and `/opt/homebrew/lib`); now: PASS, 135 files |
| `make test-app-bundle` (`app/check-bundle-runtime.sh`) | dev Mac (the app needs the macOS 27 SDK) | RenderSmoke from the bundle's classes, jars, Frameworks and data, with `DYLD_PRINT_LIBRARIES=1` and `dev/deps/dist` moved aside: the UTM GeoTIFF reprojected through the bundle's PROJ (three ground points), then the GeoJSON layer; dyld must load nothing from outside the bundle, `/usr/lib`, `/System` and the JDK | PASS: 33 Frameworks libraries, nothing outside |

The app itself, launched from `build/MacTAK.app/Contents/MacOS/MacTAK`
with `dev/deps/dist` moved aside, ran past 12 s, presented frames with no
GL error, and loaded 33 libraries from `Frameworks` and nothing from
outside the bundle, macOS and the JDK.

### Traps

- **A Java class file starts with `0xCAFEBABE`, a fat Mach-O's magic.** The
  first `check-bundle.py` counted 133 `.class` files as Mach-O. The next
  four bytes tell them apart: a fat file's architecture count is small, a
  class file's version is at least 45.
- **`codesign` treats every file in `Contents/Frameworks` as code**, so the
  staging manifest moves to `Resources/engine/`.
- **The classpath order matters.** The runtime test first globbed the jars
  alphabetically, which put android-port's classes ahead of the kernel's
  (`IncompatibleClassChangeError` on `GLMapSurface`); it takes
  `launch.json`'s order, as the app does.
- **dyld on macOS 27 prints `dyld[PID]: <UUID> PATH`**, and lines naming no
  path (`move loaded to delayed: ...`).

### What #152 still asks

The bundle launching on a second Mac, or a clean macOS 27 VM, that has
never built macTAK. That needs a JDK 21 there: the app still starts the
JDK that `/usr/libexec/java_home` finds (bundling a JRE is G5's).

With the change, these pass on the dev Mac: `make app` (with the bundle
guard), `make test-app-bundle`, `make check-runtime`, the real app's launch
above, `make test-app`, `make test-app-comms`, the commo suites
(`test-tls`, `test-commo-https`, `test-mp-server`, `test-quic`, the hermetic
round trip), `layer.sh`, `make test-gdal-network` and `make check-deps`.

## G1.33 — the Homebrew versions are pinned and checked (2026-11-16, branch `deps/brew-pins`, bundling plan PR D, issue 151)

G1.14's finding 11: nothing pinned the native dependencies. §G1.30 took
GDAL, PROJ and libspatialite off Homebrew (pinned in `dev/deps/deps.lock`).
This section pins the rest.

**What was found.**

- **Seven packages the engine loads, and the app now ships, were in no
  pin at all:** abseil, gettext, jpeg-turbo, pcre2, webp, xz and zstd.
- **`Brewfile.lock.json` recorded versions, but nothing compared them with
  what a build used.** The supply-chain workflow regenerated it only when a
  workflow or the Brewfile changed.
- **Four Brewfile entries were dead:** `rsync` (this Mac never had
  Homebrew's; every build used macOS's), `laszip` (nothing links it; LAS is
  compiled out), and Homebrew's `proj` and `libspatialite`, which §G1.30
  replaced (Homebrew's `gdal`, kept as a test tool, still pulls them in).

**What changed.**

- **`dev/deps/brew-pins.py`** compares each formula's
  `/opt/homebrew/opt` link (the copy the builds link and the bundle ships)
  with the lock. It checks a list of formulas, every Homebrew package a set
  of dylibs loads (`--closure`, which also fails on a package missing from
  the Brewfile), or a bundle's `RUNTIME-MANIFEST.txt` (`--manifest`), and
  writes the lock (`--write`). `MACTAK_BREW_PINS=warn` reports without
  failing, for a deliberate upgrade.
- **Every build checks the formulas it uses before it starts:**
  `build-deps.sh` (16), `build-native.sh` (14), `build-commo.sh` (5).
  `app/bundle.sh` checks what it ships, and `make check-deps` checks the
  runtime closure (22), in CI's native and render jobs.
- **The supply-chain workflow** regenerates the lock with `--print`, the
  same code, so the lock it checks is the one the builds check.
- **The Brewfile** lists the 22 runtime packages and 7 build and test tools,
  grouped and commented, and drops the four dead entries; the workflows'
  install lines follow. The procedure for moving a pin is in CONTRIBUTING
  ("Moving a Homebrew pin").

### Traps

- **CI's Homebrew version depended on the runner image** (2026-11-16, the
  first push to main after this section). Every install step set
  `HOMEBREW_NO_AUTO_UPDATE=1`, so a runner installed whatever its image's
  Homebrew snapshot knew, and GitHub rolls new images out gradually. On
  `7cb6395` the native job (image `macos-26-arm64` 20261102) poured
  assimp 6.0.5 and minizip 1.3.2_1 and passed; the CoT round-trip job
  (image 20261112) poured 6.0.6 and 1.4, and the pin check failed it. No
  lock could match both. Every install step is now preceded by
  `brew update`, so each job installs Homebrew's current versions, and the
  pins moved to them (assimp 6.0.6, minizip 1.4, cmake 4.5.0, gdal
  3.13.3_7) after the suites passed on them. A Homebrew release now fails
  every job the same way until its pin moves.
- **`dev/deps/build-deps.sh`'s stamp now covers `Brewfile.lock.json`**, so a
  moved pin rebuilds GDAL/PROJ/libspatialite against the new library, as
  CI's cache key already did.

### The guards

| Check | A | B |
|---|---|---|
| `brew-pins.py --closure` on the engine, JNI glue, commo and GDAL's Java bindings | before the Brewfile change: FAIL, the seven unlisted packages | PASS, 22 packages |
| `brew-pins.py` over the whole Brewfile | before: FAIL, `rsync` not installed | PASS, 29 packages |
| a pin changed by hand (geos 3.15.0 pinned as 3.14.1) | FAIL, "geos is 3.15.0, pinned 3.14.1", with the fix | `MACTAK_BREW_PINS=warn`: the same report, exit 0 |
| `--print` against the committed lock | | identical |

With the change, these pass on the dev Mac: the deps build, the ANGLE
engine build with its canaries, `build-commo.sh`, `make gdal-java`,
`make check-deps`, `make test-app-bundle` (with the manifest check),
`make check-runtime`, `layer.sh` and `make test-render`.

## G1.34 — crypto floor a: one TLS floor for every commo TLS context (2026-12-03, branch `g1/crypto-floor-tls`, issue 315)

The first item of ADR 0001 (`docs/adr/0001-crypto-floor.md`, umbrella
issue 314): an explicit TLS 1.2 minimum (A1) and pinned TLS 1.3 groups
with the hybrid post-quantum group first (A3). Patch
`patches/commo/0011-crypto-floor-tls.patch`.

**What 5.5's commo did.** No context set its groups, so all of them took
OpenSSL 3.5's default list. Only the HTTPS proxy set a minimum version
(TLS 1.2); the rest relied on OpenSSL's default security level, which
already refuses TLS 1.1. Reading the contexts also corrected the plan: the
streaming connection to a server sets no cipher list (OpenSSL's
`DEFAULT`), and 5.5's `DEFAULT:!ECDH` is set only in
`configSSLForConnection`, which serves that server's mission-package
transfers over curl. Both lists are item A2's (#316).

**The change.** `InternalUtils::applyTlsFloor(SSL_CTX *)` raises the
minimum to TLS 1.2, never lowering a higher one, and sets the groups
`*X25519MLKEM768:*X25519:secp256r1:secp384r1:SecP384r1MLKEM1024:ffdhe3072:ffdhe2048`.
Two key shares go out, the hybrid and X25519 (ATAK 5.5's quictls and Java
TAK Servers have no ML-KEM). Every other group is reached with a
HelloRetryRequest, which keeps the ClientHello smaller than a third share
would. FFDHE stays reachable, as in OpenSSL's default. Every TLS context
commo makes goes through it:

- the streaming client context (`streamingsocketmanagement.cpp`): no
  floor, no SSL, with the existing "Cannot create SSL Context!" error;
- curl's context for a server's mission-package transfers
  (`configSSLForConnection`);
- curl's simple file IO and URL requests (enrollment), whose
  `sslCtxSetup` returns `CURLE_SSL_CONNECT_ERROR` if the floor fails;
- QUIC, client and server: `configureTls13Only` (patch 0003) applies the
  floor's groups, then raises the minimum to its TLS 1.3 pin;
- the HTTPS proxy, a server: the floor replaces its TLS 1.2 minimum.

On the wire this changes one thing for today's peers: a server that offers
only SecP384r1MLKEM1024 is now reachable.

### Traps

- **`openssl s_server` in the background exits at once** unless it runs
  with `-www`. Without it, it reads stdin, sees EOF, and shuts down
  ("DONE", "shutting down SSL") before the client's handshake: every probe
  looked like a refused group. `tls-floor.sh` runs every leg with `-www`,
  and its header says why.
- **`openssl s_client -brief` names the group only for the hybrid
  groups** ("Negotiated TLS1.3 group: X25519MLKEM768"); for X25519, P-256,
  P-384 and FFDHE it prints "Peer Temp Key" instead, so a probe that greps
  for the group line misreads a classical success as a failure. The canary
  doesn't parse the group: each leg's server offers a single group, so a
  connection (`headless: iface-up`) proves which one was negotiated.

### The guards

`make test-tls-floor` (new, `headless/test/tls-floor.sh`, CI's CoT
round-trip job): eight legs, each an atak-headless SSL client against
openssl@3's `s_server` limited to one protocol version or one group.

| Leg | Before 0011 | With 0011 |
|---|---|---|
| TLS 1.1-only server | refused ("tlsv1 alert protocol version") | refused |
| TLS 1.2, ECDHE P-256 | connects | connects |
| TLS 1.3, X25519MLKEM768 | connects | connects |
| TLS 1.3, SecP384r1MLKEM1024 | **FAIL**: "ssl/tls alert handshake failure" | connects |
| TLS 1.3, X25519 | connects | connects |
| TLS 1.3, P-256 | connects | connects |
| TLS 1.3, P-384 | connects | connects |
| TLS 1.3, ffdhe2048 | connects | connects |

The run with 0011:

```text
[tls-floor] ok   tls11-only: refuse
    commo[ERROR] Error making SSL connection: error:0A00042E:SSL routines::tlsv1 alert protocol version
[tls-floor] ok   tls12-ecdhe: accept
[tls-floor] ok   x25519mlkem768: accept
[tls-floor] ok   secp384r1mlkem1024: accept
[tls-floor] ok   x25519: accept
[tls-floor] ok   p256: accept
[tls-floor] ok   p384: accept
[tls-floor] ok   ffdhe2048: accept
[tls-floor] PASS: TLS 1.1 refused; every TLS 1.3 group reached, hybrid post-quantum included
```

`build-commo.sh` applies the patch and passes its four canaries ("G1.2
comms stack OK"). With the change, these pass on the dev Mac:

```text
[tls-test] PASS: server certs accepted, client-only impostors refused (OpenTAKServer profiles included)
[quic-test] PASS: commo streams over QUIC, refuses a clientAuth-only server certificate, names a failed handshake's cause, and delivers peer to peer over QUIC
[commo-https] PASS: commo's https path verifies the CA it is given; refuses another CA, a wrong host name and a client-only certificate; doesn't crash
[mp-server] PASS: commo's mission-package web server answers on its plain port and through its HTTPS proxy
[g1-roundtrip] PASS — both ifaces up, B's presence+marker relayed to A, A's presence relayed to B, both persisted in the tracks DBs
Executed 433 tests, with 1 test skipped and 0 failures (0 unexpected) in 226.850 (226.903) seconds
```

The last line is `make test-app`: the app's mutual TLS, QUIC and enrollment
legs on the patched commo.

## G1.35 — crypto floor b1: forward-secret TLS 1.2 suites and the legacy TLS switch in commo (2026-12-04, branch `g1/crypto-floor-suites`, part of issue 316)

ADR 0001's item A2, commo's half. Patch
`patches/commo/0012-crypto-floor-suites-legacy-tls.patch`, on top of
0011. The app's setting (shim, `CommoClient`, the server's details) is b2.

**The suites.** `applyTlsFloor` now also sets the TLS 1.2 cipher list
`MACTAK_TLS12_CIPHERS`: ECDHE-ECDSA and ECDHE-RSA with AES-256-GCM,
ChaCha20-Poly1305 and AES-128-GCM, then DHE-RSA with AES-256-GCM and
AES-128-GCM. No static RSA key exchange, no CBC, no SHA-1 MAC, no PSK or
SRP. `SSL_CTX_set_cipher_list` doesn't touch TLS 1.3's suites
(`SSL_CTX_set_ciphersuites`), which stay at OpenSSL's. Every context 0011
reaches gets the list, so it replaces 5.5's OpenSSL `DEFAULT` on the
streaming connection and on curl's URL and file requests, and its
`DEFAULT:!ECDH` in `configSSLForConnection` (mission-package transfers).

**The switch.** Legacy TLS compatibility is a new overload of
`Commo::addStreamingInterface` and `Commo::enrollmentInit`, in C++ and
Java, ending in `bool legacyTls`. The old signatures stay and pass false.
It brings back 5.5's lists for one server:

- streaming: the `SSL_CTX` is every server's, so the list goes on that
  connection's `SSL` (`SSL_set_cipher_list(ssl, "DEFAULT")`) right after
  `SSL_new`. The flag lives in the interface's `SSLConfiguration`;
- that server's mission-package transfers: `configSSLForConnection` reads
  the same flag and sets `DEFAULT:!ECDH`, 5.5's list there;
- enrollment: `EnrollmentRequest` passes it to each `URLRequest`, whose
  `sslCtxSetup` sets `DEFAULT`.

The TLS 1.2 minimum and the groups stay as the floor sets them. For QUIC
(TLS 1.3 only) the switch reaches only the server's transfers, and TCP
ignores it.

commo logs it at WARNING. Once when the interface is added ("legacy TLS
compatibility is on"). On every TLS 1.2 handshake that used it, naming the
version and suite. On every transfer or enrollment request that used it.
Without the switch, a handshake that fails with a handshake-failure alert
gets a second ERROR line naming the switch, since that is what a server
with only older suites sends. `atak-headless --legacy-tls` sets it for
the canary.

### Traps

- **A defaulted parameter on commo's public API is an ABI break.** The
  first cut added `bool legacyTls = false` to the existing
  `addStreamingInterface` and `enrollmentInit`. The canaries passed, but
  `make test-app` failed to link: "Undefined symbols ...
  Commo::enrollmentInit(int*, char const*, ...)", referenced from
  `_mactak_commo_enroll_init`. The shim compiles against the unpatched
  `src/commoncommo/core/include` (`app/Package.swift`), and a default
  argument changes the mangled name. Until 0012 no commo patch touched a
  public header. 0012 adds overloads instead and keeps the old symbols.
  b2's shim call needs the patched header, so it must stage it (done in
  §G1.36).
- **patches/commo/0001's `[commo-diag]` lines are WARNINGs.** A leg that
  printed every `commo[WARNING]` line to show the legacy log buried it
  under the I/O diagnostics. `tls-floor.sh` drops lines with
  `[commo-diag]`.
- **The switch doesn't apply to TLS 1.3, so its log shouldn't claim it
  did.** The first build logged "connected with legacy TLS compatibility:
  TLSv1.3, TLS_AES_256_GCM_SHA384" on the TLS 1.3 legs with the switch
  on. It now logs only when the handshake negotiated TLS 1.2
  (`SSL_version(ssl) < TLS1_3_VERSION`), and the TLS 1.3 legacy legs check
  that the line is absent.
- **The render side compiles `HeadlessCLI` too, against 5.5's commo
  API.** `dev/g2/render/env.sh` javacs `dev/g1/headless/src` for the
  `--layer` option. On its classpath, `com.atakmap.commoncommo.Commo`
  came only from `android-port-3.1.0-g55.jar`, which carries 5.5's
  unpatched commo API. CI's render job failed at `make test-gdal-projection`:
  "HeadlessCLI.java:343: error: no suitable method found for
  addStreamingInterface(...,boolean)". `env.sh` now compiles that pass
  with `native-dist/jcommoncommo.jar` ahead of the kernel jars, as
  `atak-headless` does, and stops if the jar is missing. The jar stays
  off `CP`, so `app/bundle.sh` doesn't ship it. Without the change the
  dev Mac reproduces CI's error; with it, `make test-gdal-projection`
  ("gdal-projection-smoke: PASS"), `make test-render` and
  `make test-app-bundle` pass, and the bundle still carries 59 jars, none
  of them commo's.

### The guards

`make test-tls-floor` gains eight legs. Each TLS 1.2 server offers one
suite, so a connection proves that suite was negotiated:

| Leg | Before 0012 | With 0012 |
|---|---|---|
| TLS 1.2, ECDHE-RSA-AES128-GCM-SHA256 | connects | connects |
| TLS 1.2, ECDHE-RSA-CHACHA20-POLY1305 | connects | connects |
| TLS 1.2, DHE-RSA-AES256-GCM-SHA384 | connects | connects |
| TLS 1.2, AES128-GCM-SHA256 (static RSA) | **connects** | refused, log names the switch |
| TLS 1.2, ECDHE-RSA-AES128-SHA (CBC-SHA1) | **connects** | refused, log names the switch |
| the same two, `--legacy-tls` | — | connect, log says so |
| TLS 1.3, both hybrid groups, `--legacy-tls` | — | connect, no legacy line |

The "before" column for the two below-floor servers is the main checkout's
commo (no 0012) through its own atak-headless: both came up
(`headless: iface-up`).

CI's JVM compile gate javac'd the commo API from the unpatched checkout,
so `HeadlessCLI`'s `--legacy-tls` call would fail to compile there. The
step now applies `dev/g1/patches/commo` to a copy first, as
`build-commo.sh` does.

`make test-commo-https` gains three legs through enrollment's first
request. `http-witness.py --tls12-ciphers LIST` serves TLS 1.2 with just
LIST. `floor-gcm` (ECDHE-RSA-AES128-GCM-SHA256) reaches the server,
`floor-rsa` (AES128-GCM-SHA256) is refused before any request, and
`legacy-rsa` (the same server, `CommoHttpsTest ... legacy-tls`) reaches it
and commo logs the switch.

The run with 0012:

```text
[tls-floor] ok   tls12-static-rsa: refuse (floor)
    commo[ERROR] Error making SSL connection: error:0A000410:SSL routines::ssl/tls alert handshake failure
    commo[ERROR] Streaming interface ssl:127.0.0.1:18193 refused the handshake: it may only offer TLS 1.2 cipher suites below the crypto floor (no forward secrecy, or CBC). Its legacy TLS compatibility switch reaches it (ADR 0001)
[tls-floor] ok   tls12-static-rsa: accept (legacy)
    commo[WARNING] Streaming interface ssl:127.0.0.1:18195: legacy TLS compatibility is on; its TLS 1.2 connections and transfers may use ATAK 5.5's cipher lists, below the crypto floor (ADR 0001)
    commo[WARNING] Streaming interface ssl:127.0.0.1:18195 connected with legacy TLS compatibility: TLSv1.2, AES128-GCM-SHA256
[tls-floor] ok   tls12-cbc-sha1: accept (legacy)
    commo[WARNING] Streaming interface ssl:127.0.0.1:18196 connected with legacy TLS compatibility: TLSv1.2, ECDHE-RSA-AES128-SHA
[tls-floor] PASS: TLS 1.1 refused; TLS 1.2 forward-secret AEAD only, older suites behind the legacy switch; every TLS 1.3 group reached, hybrid post-quantum included
[commo-https] ok   floor-gcm: the request reached the server (URL_NO_RESOURCE null)
[commo-https] ok   floor-rsa: refused before any request (SSL_OTHER_ERROR TLS connect error: error:0A000410:SSL routines::ssl/tls alert handshake failure)
[commo-https] ok   legacy-rsa: the request reached the server (URL_NO_RESOURCE null)
```

`build-commo.sh` applies the patch and passes its four canaries ("G1.2
comms stack OK"). With the change, these pass on the dev Mac:

```text
[tls-test] PASS: server certs accepted, client-only impostors refused (OpenTAKServer profiles included)
[quic-test] PASS: commo streams over QUIC, refuses a clientAuth-only server certificate, names a failed handshake's cause, and delivers peer to peer over QUIC
[commo-https] PASS: commo's https path verifies the CA it is given; refuses another CA, a wrong host name and a client-only certificate; holds the TLS 1.2 floor unless legacy TLS compatibility is on; doesn't crash
[mp-server] PASS: commo's mission-package web server answers on its plain port and through its HTTPS proxy
[g1-roundtrip] PASS — both ifaces up, B's presence+marker relayed to A, A's presence relayed to B, both persisted in the tracks DBs
Executed 433 tests, with 1 test skipped and 0 failures (0 unexpected) in 221.764 (221.809) seconds
```

The last line is `make test-app`, which links the shim against the
patched commo through the kept 5.5 signatures.

Not covered by a canary: the switch on mission-package transfers
(`configSSLForConnection`), which needs a TAK server's HTTPS file
endpoints. It shares its flag with the streaming leg and is reviewed by
hand; the exit matrix (#319) runs it against a real server.

## G1.36 — crypto floor b2: the app's legacy TLS setting, and the floor on the shim's HTTPS (2026-12-05, branch `g1/crypto-floor-legacy-tls`, closes issue 316)

b1 (§G1.35) put the floor and the switch in commo. This is the app's half.

**The setting.** `ServerConfig.legacyTls`, per server. It is shown on
the server's row in the servers pane, and set from the row's context menu
or in Add Server. TCP servers don't show it. `ServerConnections.setLegacyTls`
reconnects the server with the new value. A new server starts with it off,
including one from a data package or a quick connect. A server saved
before the setting existed loads with it on (owner, 2026-12-05: b2 must
keep what already works working), so it keeps connecting with 5.5's lists
until someone turns it off. ADR 0001 records the exception.

**Where it goes.** The shim's three calls take `legacy_tls`:

- `mactak_commo_add_streaming`: commo's new `addStreamingInterface`
  overload, so the streaming connection and that server's mission-package
  transfers;
- `mactak_commo_enroll_init`: the new `enrollmentInit` overload;
- `mactak_commo_https_get`: the device profile after an enrollment, and
  remote import's https:8443 GET from a connected server (`TakServerTLS`).

**The floor on the shim's GET.** It set no TLS options before: curl and
OpenSSL's defaults, so TLS 1.2 with static RSA and CBC. It now sets
`CURLOPT_SSLVERSION` (TLS 1.2 minimum), `CURLOPT_SSL_EC_CURVES`
(`MACTAK_TLS_GROUPS`) and `CURLOPT_SSL_CIPHER_LIST` (`MACTAK_TLS12_CIPHERS`,
or `MACTAK_LEGACY_TLS12_CIPHERS` with the switch on). TLS 1.3 suites stay
OpenSSL's. Each GET made with the switch on is logged.

**One copy of the floor.** `patches/commo/0013-crypto-floor-public-tlsfloor-header.patch`
moves the three strings from `internalutils.cpp` into a public
`include/tlsfloor.h`, which commo and the shim both include.
`build-commo.sh` stages commo's public headers as patched in
`native-dist/include/commo`, CI's comms artifact carries them, and
`app/Package.swift` compiles the shim against them. It stops with the fix
when `tlsfloor.h` is missing, rather than fall back to `src/`'s unpatched
headers (§G1.35, trap 1).

### Traps

- **A new non-optional field drops every saved server.** With
  `legacyTls` added and Codable left synthesized, the servers saved before
  b2 fail to decode. `ServerConnections` reads its list with `try?`, so it
  loads `[]` without a word, and the next save writes the empty list over
  them. Checked by removing the custom decode:
  `XCTAssertEqual failed: ("[]") is not equal to ("[61FFA3B5-…]") - the
  saved server still loads`. `ServerConfig.init(from:)` now decodes the
  field with `decodeIfPresent`, and `LegacyTlsTests` writes a pre-b2 list
  into `ServerConnections`' own settings and loads it.
- **The tls-floor canary needs the engine too.** A worktree with only
  commo in `native-dist` failed all 16 legs, TLS 1.1's refusal included:
  `atak-headless` loads `libtakengine`. With the engine copied in from a
  build, all 16 pass. A leg list that fails as one block is the harness,
  not the floor.

### The guards

`LegacyTlsTests` (`make test-app`). `fake-cot-server.py` and
`fake-enroll-server.py` gain `--tls12-ciphers LIST` (TLS 1.2 only, those
suites only), as `http-witness.py` has:

| Test | Before b2 | With b2 |
|---|---|---|
| a pre-b2 server list loads; its switch is on | loads `[]` (trap above) / switch off | loads, switch on; a new server is off; both persist |
| the HTTPS GET, static RSA and CBC-SHA1 servers | **reached** | refused before any request (CURLcode 35); reached with the switch |
| the HTTPS GET, ECDHE-GCM | reached | reached |
| enrollment with a static-RSA server | (no switch) | "other TLS error" before any request; with the switch it enrolls and fetches the device profile |
| streaming to a static-RSA server | (no switch) | handshake fails; turned on, it connects, and the setting persists |

Each test failed with its change undone: the GET's three options
removed ("AES128-GCM-SHA256: reached a server below the floor"),
`ServerConnections.connect` passing `legacyTls: false` ("timed out after
15 s waiting for: connected"), and pre-b2 servers defaulting to off
(`("Optional(false)") is not equal to ("Optional(true)")`).

The run:

```text
[g1-commo]   applied 0013-crypto-floor-public-tlsfloor-header.patch
[g1-commo] G1.2 comms stack OK — dylibs + jar staged in dev/g1/native-dist
Test Case '-[MacTAKCommsTests.LegacyTlsTests testAServerSavedBeforeTheSwitchLoadsWithItOn]' passed (1.788 seconds).
macTAK: HTTPS GET 127.0.0.1 with legacy TLS compatibility: ATAK 5.5's TLS 1.2 cipher list, below the crypto floor (ADR 0001)
Test Case '-[MacTAKCommsTests.LegacyTlsTests testEnrollmentReachesAnOldServerOnlyWithTheSwitch]' passed (3.007 seconds).
Test Case '-[MacTAKCommsTests.LegacyTlsTests testTheHTTPSGetTakesTheFloor]' passed (2.048 seconds).
Test Case '-[MacTAKCommsTests.LegacyTlsTests testTheStreamingConnectionFollowsTheServersSwitch]' passed (3.994 seconds).
Executed 437 tests, with 1 test skipped and 0 failures (0 unexpected) in 244.365 (244.420) seconds
[tls-floor] PASS: TLS 1.1 refused; TLS 1.2 forward-secret AEAD only, older suites behind the legacy switch; every TLS 1.3 group reached, hybrid post-quantum included
[commo-https] PASS: commo's https path verifies the CA it is given; refuses another CA, a wrong host name and a client-only certificate; holds the TLS 1.2 floor unless legacy TLS compatibility is on; doesn't crash
```

The last two show 0013 changes nothing on the wire: b1's gates pass on
it unchanged.

Not covered by a canary: the servers pane itself (SwiftUI). `make
test-app` builds it; the hand check (the row's note, the context-menu
toggle, Add Server's toggle) is pending. As in b1, the switch on mission-package transfers is left to the
exit matrix (#319).

## G1.37 — crypto floor d: OpenSSL 3.5.10 confirmed, and the security fast path (2026-12-07, branch `g1/crypto-floor-security-releases`, closes issue 318)

ADR 0001 item A5. Two parts: what the pinned OpenSSL answers, and how a
security release of OpenSSL, curl or ngtcp2 moves its pin from now on.

**What 3.5.10 fixes.** `Brewfile.lock.json` pins `openssl@3` at 3.5.10,
released 2026-12-01 and the newest 3.5.x tag (`openssl-3.5.10`; no
3.5.11). Read against <https://openssl-library.org/news/vulnerabilities-3.5/>
and the four advisories since the last pin move, every issue that affects
the 3.5 line says the same thing:

```text
secadv/20261110.txt  CVE-2026-88822, -88823, -95691, -95692, -107496   OpenSSL 3.5 users should upgrade to OpenSSL 3.5.10
secadv/20261117.txt  CVE-2026-35190, -107493, -124709                  OpenSSL 3.5 users should upgrade to OpenSSL 3.5.10
secadv/20261124.txt  CVE-2026-84785, -84786, -107494, -121482          OpenSSL 3.5 users should upgrade to OpenSSL 3.5.10
secadv/20261201.txt  CVE-2026-120666                                    OpenSSL 3.5 users should upgrade to OpenSSL 3.5.10
```

The 1 December batch's three Moderate issues, which #318 asked about, do
not reach 3.5 at all:

```text
ECH Server Name Verification Bypass after HelloRetryRequest (CVE-2026-120665)         OpenSSL 3.5, 3.0, 1.1.1 and 1.0.2 are not affected by this issue.
Heap Buffer Overflow When Re-Encoding Cached ASN.1 Items Above INT_MAX (CVE-2026-120667)  OpenSSL 3.5, 3.0, 1.1.1 and 1.0.2 are not affected by this issue.
Unbounded Memory Growth in ECH Transcript Buffer From Repeated ClientHellos (CVE-2026-123780)  OpenSSL 3.5, 3.0, 1.1.1 and 1.0.2 are not affected by this issue.
```

ECH is OpenSSL 4.0's. The one 3.5 issue in that batch, AES-SIV's late
AAD (CVE-2026-120666, Low), needs a call order commo never uses. None of
the thirteen 3.5.10 fixes reaches code macTAK runs: seven are in
OpenSSL's own QUIC stack, which commo doesn't use (ngtcp2 carries the
QUIC transport and takes only the TLS handshake from OpenSSL, through
`SSL_set_quic_tls_cbs` in its ossl backend); the rest are CMS, DANE, the
Suite B certificate flag, CRL checking during CMS/PKCS#7 verification,
the SIV modes, and `PEM_X509_INFO_read_bio_ex` with a caller-supplied
stack. None of those names appears in commo, the shim or curl's OpenSSL
backend. **The pin stays at 3.5.10**, current and with nothing
outstanding.
curl (8.23.0, 2026-10-14) and ngtcp2 (1.26.0, 2026-11-02) are at their
latest releases too, and Homebrew's `curl` and `libngtcp2` formulas fetch
the same tarballs the fetch scripts do, checksum included.

**The gap.** A Homebrew release of `openssl@3` fails every CI job until
its pin moves (§G1.33). curl and ngtcp2 had no such trigger: their pins
are `VERSION` and `SHA256` in `fetch-curl.sh` and `fetch-ngtcp2.sh`, which
the supply-chain workflow doesn't read, and OSV's scan reads lockfiles,
not bash. A curl security release, which most curl releases are, would
have gone unnoticed until someone looked.

**The guard.** `brew-pins.py --formula NAME VERSION SHA256 WHERE` asks
`brew info --json=v2 NAME` for the formula's stable version, URL and
checksum and compares them with the pin. Both fetch scripts run it before
their cached-build exit, so a stale pin is reported on every comms build,
rebuilt or not. `MACTAK_BREW_PINS=warn` reports and builds on, as for the
Brewfile pins. When brew can't describe the formula (offline, nothing
cached) the check prints a NOTE and passes: a fetch needs the network
anyway, a cached build doesn't, and neither should fail for Homebrew's
API being unreachable.

| Check | A | B |
|---|---|---|
| `--formula curl 8.23.0 95b22eb3… dev/g1/fetch-curl.sh` | | PASS, "pins curl 8.23.0, Homebrew's release" |
| `--formula libngtcp2 1.26.0 7804aa0f… dev/g1/fetch-ngtcp2.sh` | | PASS |
| `fetch-curl.sh` with `VERSION="8.22.0"` | | FAIL, "Homebrew's curl is 8.23.0, dev/g1/fetch-curl.sh pins 8.22.0", Homebrew's URL and sha256 printed, `[g1-curl] FATAL`, exit 2 |
| the same under `MACTAK_BREW_PINS=warn` | | WARN, the build continues |
| `--formula libngtcp2 1.26.0 deadbeef …` | | FAIL, "is another tarball than dev/g1/fetch-ngtcp2.sh pins" |
| `--formula no-such-formula-xyz …` | | NOTE, exit 0 |
| `brew-pins.py openssl@3` (the existing mode) | | PASS, unchanged |

Before this section the stale `VERSION` built curl 8.22.0 without a
word; that is the A column. `build-commo.sh` with the checks in place:

```text
[brew-pins] PASS: 5 Homebrew packages match Brewfile.lock.json
[brew-pins] PASS: dev/g1/fetch-ngtcp2.sh pins libngtcp2 1.26.0, Homebrew's release
[g1-ngtcp2] ngtcp2 1.26.0 already built in /Users/muehlbucks/src/macTAK/dev/g1/build-ngtcp2/prefix
[brew-pins] PASS: dev/g1/fetch-curl.sh pins curl 8.23.0, Homebrew's release
[g1-curl] curl 8.23.0 (openssl@3 3.5.10) already built in /Users/muehlbucks/src/macTAK/dev/g1/build-curl/prefix
[g1-commo] G1.2 comms stack OK — dylibs + jar staged in /Users/muehlbucks/src/macTAK/dev/g1/native-dist
```

**The fast path** is in CONTRIBUTING ("Security releases: the fast
path"): a security release of OpenSSL, curl or ngtcp2 moves its pin in
its own PR as soon as the suites pass, with the advisory and the CVEs that
reach macTAK named in the PR. ADR 0001's item A5 points at it.

## G1.38 — curl 8.24.0, protobuf 37.0 (2026-12-14, branch `g1/curl-8.24.0`)

Homebrew's `curl` formula moved to 8.24.0, so `brew-pins.py --formula`
failed every comms build at the old pin (§G1.37): `Homebrew's curl is
8.24.0, dev/g1/fetch-curl.sh pins 8.23.0`. The pin moves on the
security fast path (CONTRIBUTING).

**The tarball.** `curl-8.24.0.tar.bz2` from curl.se: sha256
`ceb3210e…7822`, the checksum Homebrew's formula carries, and its `.asc`
verifies against Daniel Stenberg's key
(`27EDEAF22F3ABCEB50DB9A125CC908FDB71E12C2`, "Good signature").

**What it fixes, and what reaches macTAK.** curl's `vuln.json` lists 19
CVEs fixed in 8.24.0 (5 Medium, 14 Low). macTAK's curl is static in
commo, on OpenSSL, with HTTP(S), FTP(S) and FILE only
(`--without-nghttp2 --without-ngtcp2 --without-libssh2`, §G1.20), and
commo's five curl users set no redirect, cookie, proxy, pinning, OCSP,
early-data, pause or duphandle option. Read against that:

| CVEs | Area | Reaches macTAK |
|---|---|---|
| 124335, 124332, 115529 | Schannel | no: Windows TLS backend |
| 115528 | wolfSSL | no: other TLS backend |
| 111953, 111483 | GnuTLS OCSP | no: other TLS backend |
| 111484 | OpenSSL with Apple SecTrust, OCSP staples | no: no SecTrust, no `CURLOPT_SSL_VERIFYSTATUS` |
| 111952, 111878 | OpenSSL 3 providers in libcurl | no: commo configures TLS through `CURLOPT_SSL_CTX_FUNCTION`, not curl's provider options |
| 124334, 111482 | SCP, libssh2 | no: built without SSH |
| 125701 | HTTP/2 proxy to HTTP/3 | no: neither protocol, no proxy |
| 124333 | pinning with TLS early data | no: neither option |
| 111954 | upload reader UAF on redirect | no: no `CURLOPT_FOLLOWLOCATION` |
| 111950 | TLS session reuse across schemes, same host and port | no: commo's HTTPS and FTPS don't share a port |
| 125700, 111480, 111481, 111951 | duphandle headers, pause, cookie jar, `curl -OJ` | no: unused, or the tool only |

None reaches macTAK; the move keeps the pin current.

**Suites on 8.24.0:**

```text
[brew-pins] PASS: dev/g1/fetch-curl.sh pins curl 8.24.0, Homebrew's release
[g1-curl] PASS: curl 8.24.0 static on openssl@3 3.5.10 in .../dev/g1/build-curl/prefix (FILE FTP FTPS HTTP HTTPS )
[g1-commo] G1.2 comms stack OK — dylibs + jar staged in .../dev/g1/native-dist
[tls-floor] PASS: TLS 1.1 refused; TLS 1.2 forward-secret AEAD only, older suites behind the legacy switch; every TLS 1.3 group reached, hybrid post-quantum included
[commo-https] PASS: commo's https path verifies the CA it is given; refuses another CA, a wrong host name and a client-only certificate; holds the TLS 1.2 floor unless legacy TLS compatibility is on; doesn't crash
[quic-test] PASS: commo streams over QUIC, refuses a clientAuth-only server certificate, names a failed handshake's cause, and delivers peer to peer over QUIC
make test-app: Executed 542 tests, with 1 test skipped and 0 failures
```

**protobuf 37.0 and gdal 3.13.4.** The same day Homebrew moved two more
packages past `Brewfile.lock.json`, and CI's lock freshness check and
commo's pin check failed on them (#390's run):

```text
-    "gdal": "3.13.3_8",
+    "gdal": "3.13.4",
-    "protobuf": "36.2",
+    "protobuf": "37.0",
[brew-pins] FAIL: 1 of 5 Homebrew packages doesn't match Brewfile.lock.json:
```

protobuf is commo's (generated CoT/mesh code, `libprotobuf-lite`); the
gdal formula is only the network tests' control `ogrinfo`, nothing ships.
After `brew upgrade protobuf gdal` and `brew-pins.py --write`, commo
regenerated its code with protoc 37.0 and links `libprotobuf-lite.37.0.0`:

```text
[brew-pins] PASS: 5 Homebrew packages match Brewfile.lock.json
make test-tls-floor, test-commo-https, test-quic: PASS
[gdal-network] PASS: layer files open without reaching the network
[brew-pins] PASS: the 22 Homebrew packages these libraries load match Brewfile.lock.json
make test-app: Executed 542 tests, with 1 test skipped and 0 failures
```

`make test-roundtrip` needs a live TAK server; CI's hermetic CoT
round-trip job runs it. Issue #386 PR e replaces Homebrew's protobuf with
a source build.

## G1.39 — five libraries off Homebrew, and the guards that keep them off (2026-12-14, branch `deps/source-builds-a`, issue #386 PR a)

Issue #386 moves every library the app ships off Homebrew's bottles and
onto builds from pinned upstream source. This is its first PR: the guards
that make a stray Homebrew library or an Electron ANGLE fail the bundle,
and the first five libraries moved, with the Boost headers libKML compiles
against.

**The build.** `dev/deps/build-deps.sh` is now a driver: `lib.sh` holds the
shared helpers (`pin`, `fetch`, `cmake_build`, `rpath_ids`) and each library
has a recipe in `dev/deps/recipes/`. `deps.lock` has a fifth column,
`verify`: `upstream` when the sha256 is the one upstream publishes (zlib's
release page for minizip, boost.io for Boost), `self` when we computed it
from the tarball because upstream publishes none, or only a signature this
PR doesn't check yet. A clean run:

```text
[deps] minizip 1.4: zlib's contrib/minizip, on macOS's libz
[deps] uriparser 1.0.3: the library only
[deps] freexl 2.0.0: on our minizip
[deps] Boost 1.92.0: headers for libKML (nothing installed)
[deps] libKML 1.3.0: on our minizip and uriparser
[deps] assimp 6.0.6: OBJ, COLLADA and PLY importers only
[deps] PROJ 9.9.0: no curl, no network grids
[deps] GDAL 3.13.3: the allowlisted drivers only, no curl
[deps] libspatialite 5.1.0: against this PROJ
[deps] checking install names and links
[deps] OK: minizip uriparser freexl boost-headers libkml assimp proj gdal libspatialite in .../dev/deps/dist
```

Versions are the Brewfile pins they replace; options are only what macTAK
uses (owner, #386). Three things the first runs taught:

- minizip's own CMakeLists wants zlib's CMake package, which macOS's libz
  lacks. `dev/deps/minizip/CMakeLists.txt` sets what zlib's top-level
  CMakeLists would (`ZLIB_BUILD_MINIZIP`, SOVERSION 1, version 1.4) and
  adds `contrib/minizip`, so we get `libminizip.1.dylib` like Homebrew's
  without autotools.
- assimp found our minizip through pkg-config and then failed on
  `#include <unzip.h>` (our headers live in `include/minizip/`). Homebrew's
  assimp links no minizip at all: it compiles its own `contrib/unzip`.
  `-DASSIMP_BUILD_MINIZIP=ON` does the same.
- libKML's public headers include Boost's (`kml/base/xml_element.h`:
  `boost/intrusive_ptr.hpp`), so GDAL's LIBKML driver needs them as well.
  It used to find Homebrew's in `/opt/homebrew/include`; it now gets
  `-isystem` the unpacked 1.92.0 headers. The engine includes neither.

assimp keeps only the importers ATAK 5.5's model providers open (OBJ,
COLLADA, PLY) and no exporters: 1.6 MB against Homebrew's 9.3 MB
all-formats build.

**The guards.**

- `check-provenance.py` (from `app/bundle.sh` and `check-runtime.sh`)
  fails on a library from Homebrew whose package isn't in
  `dev/deps/homebrew-allowlist.txt`, on one from anywhere that isn't one
  of macTAK's own build trees, and on ANGLE whose `PROVENANCE.txt` has no
  `angle_rev:` line, i.e. the Electron pair `make angle` stages. The
  allowlist shrinks with each #386 PR and goes in PR f.
- `check-closure.py` fails when one library loads from both Homebrew and
  our builds (two copies of libminizip in one process).
- `check-bundle.py` warns, without failing, on any Mach-O file (jars'
  natives included) built for a macOS above 27.0 (owner, #386).

Each has a fixture test that CI runs as its own step
(`test-check-{bundle,closure,provenance}.sh`).

| Check | A (main, `b7a3135`) | B (this branch) |
|---|---|---|
| `check-bundle.py` on the app bundle | WARN: libminizip.1, liburiparser.1, libassimp.6 at minos 27.2 | no warning |
| `check-provenance.py` on the bundle's manifest | FAIL: Electron ANGLE; assimp, freexl, libkml ×3, minizip, uriparser off the allowlist | FAIL on the dev Mac's Electron ANGLE only; PASS with a source-built ANGLE record |
| `make check-deps` (engine, commo, GDAL Java roots) | PASS, 22 Homebrew packages loaded | PASS, 17, exactly the allowlist: abseil geos gettext glib jpeg-turbo librttopo libtiff libxml2 mdbtools openjpeg openssl@3 pcre2 protobuf sqlite webp xz zstd |
| `test-check-*.sh` | (new) | PASS ×3 |

**Suites on the rebuilt engine** (`MACTAK_GLES=angle`, comms and GDAL's
Java bindings built): the four engine canaries (`[g1] ... canaries green
(4/4)`), `layer.sh` (KML among them), `gdal-network.sh`, `make
test-render`, `make test-gdal-projection` and the G4.2a family draw:

```text
[ogr-families] PASS: GeoJSON, GML and its zip, SHP and its zip, GPX and KMZ draw from the store; the check fails with nothing to see
[closure] PASS: 151 libraries; ... one libgdal, one libproj; no library from both Homebrew and our builds
```

**For a dev Mac:** `app/bundle.sh` now needs `make angle-from-source` once
(CONTRIBUTING, Setup); the render tests still run on `make angle`'s pair.

## G1.40 — the dependency watch: CVEs and stale pins in deps.lock (2026-12-14, branch `deps/deps-watch`, issue #389)

Before this, nothing checked the native libraries the app ships for known
CVEs. The Supply chain workflow's osv-scanner reads only the lockfile formats
it knows, and its log shows three files: an old g0 spike `.pom` and two
`requirements*.txt`. `dev/deps/deps-watch.py` now checks every `deps.lock`
pin against NVD (CVEs) and release-monitoring.org (newer releases).

**What each pin carries.** Three new `deps.lock` columns: `cpe` (NVD's
`vendor:product`, or `-`), `anitya` (the project id) and `search` (a word).
NVD has no product for libKML, PROJ or libspatialite, and it leaves new CVEs
untagged for months ("Deferred"), so a CPE-only check would miss them. The
owner chose CPE plus name search: a CVE whose CPE range covers the pin is
**confirmed**; an untagged CVE whose description has the search word, as a
whole word in any case, is **needs review**. Only confirmed CVEs fail a PR.
Boost's word is `Boost.`, which matches NVD's `Boost.JSON` names but not
the many WordPress "Boost" plugins: with plain `Boost` the live run listed
23 review hits for the headers, with `Boost.` it lists 3.

**Waivers** (owner): `dev/deps/cve-waivers.txt`, one line per CVE with the
pin, a review date and a reason. Past the date the CVE counts again.

**A bug the canary caught.** NVD wraps each record as `{"cve": {...}}`. The
first draft read the wrapper, found no `configurations` and no
`descriptions`, and reported every pin clean, live or in fixtures. The
canary's A/B case failed on it (`exit 0, wanted 1`); `cves_in()` now unwraps.

**The canary** (`dev/deps/test-deps-watch.sh`, fixtures, no network):

```text
[test-deps-watch] PASS: check-lock: a complete lock passes
[test-deps-watch] PASS: check-lock: a line without the search column fails
[test-deps-watch] PASS: check-lock: a waiver with a bad date fails
[test-deps-watch] PASS: pr: adding foo 1.2.0 (CVE-2026-0001) fails
[test-deps-watch] PASS: pr: adding the fixed foo 1.2.1 passes
[test-deps-watch] PASS: pr: a waiver until 2027-01-31 lets foo 1.2.0 pass
[test-deps-watch] PASS: pr: a waiver that lapsed on 2026-12-01 fails again
[test-deps-watch] PASS: pr: a pin the PR didn't change is not checked
[test-deps-watch] PASS: report: counts
[test-deps-watch] PASS: report: confirmed, needs-review and stale sections; whole-word search
[test-deps-watch] PASS: check-lock: dev/deps/deps.lock and cve-waivers.txt
[test-deps-watch] all 11 cases passed
```

**Live A/B against NVD** (no key, so throttled to one request per 6.5 s).
uriparser set back to 0.9.7 against this branch's lock:

```text
[deps-watch] FAIL: uriparser 0.9.7: CVE-2024-34402 (HIGH)
[deps-watch] FAIL: uriparser 0.9.7: CVE-2024-34403 (MEDIUM)
[deps-watch] FAIL: uriparser 0.9.7: CVE-2026-42371 (MEDIUM)
[deps-watch] FAIL: uriparser 0.9.7: CVE-2026-44927 (LOW)
[deps-watch] FAIL: uriparser 0.9.7: CVE-2026-44928 (LOW)
```

and the lock as committed, every pin treated as changed:
`[deps-watch] PASS: 9 changed pins, no unwaived CVE`.

**First live report** (2026-12-14): 0 confirmed, 68 need review, 2 stale
(Boost 1.92.0 → 1.93.0, GDAL 3.13.3 → 3.13.4). The review hits worth reading:

- libspatialite 5.1.0 (pin and latest release): CVE-2026-112048 and
  CVE-2026-112052, WKB parser ring-count allocation and an integer overflow
  in the point-count guard. No fixed release.
- uriparser 1.0.3: CVE-2025-67899 says "through 0.9.9", so probably not
  ours; CVE-2026-129438 is PHP's wrapper.
- Boost.JSON 1.92.0: CVE-2026-136911 and CVE-2026-137071. libKML uses
  Boost headers only for `scoped_ptr`/`intrusive_ptr`, not Boost.JSON.
- assimp 6.0.6: 56 untagged 2026 CVEs, many fuzzer finds in importers we
  don't build (only OBJ, COLLADA, PLY are on); the weekly issue lists them.

The rest are word matches in other products (Django's `gis.gdal`,
GeoServer, a Lean 4 "Proj"). The weekly job puts this report in one issue,
edited in place; its "second run updates the same issue" can only be shown
after merge, since `workflow_dispatch` needs the workflow on main.

## G1.41 — the compression and image libraries off Homebrew, and signed tarballs (2026-12-14, branch `deps/source-builds-b`, issue #386 PR b)

Part b of #386 moves the six libraries libtiff and GDAL's JPEG 2000 driver
stand on: zstd, liblzma (xz), libjpeg-turbo, libwebp, libtiff and
OpenJPEG. Scope is the owner's (#386, 2026-12-14): all six, with libtiff
keeping every codec Homebrew's has, rather than a libtiff with only Deflate
and LZW that would have let four of them go. Versions are the Brewfile pins
they replace; each tarball's sha256 matches Homebrew's formula.

```text
[deps] zstd 1.6.0: only libtiff links it
[deps] xz 5.8.5: liblzma only, no GPL tools
[deps] libjpeg-turbo 3.2.1: libjpeg.8 for libtiff
[deps] libwebp 1.6.0: libwebp and libsharpyuv for libtiff
[deps] libtiff 4.7.2: PROJ's grid reader
[deps] openjpeg 2.5.4: the library for GDAL's JP2OpenJPEG
[deps] OK: minizip uriparser freexl boost-headers libkml assimp zstd xz libjpeg-turbo libwebp libtiff openjpeg proj gdal libspatialite in .../dev/deps/dist
```

**What's left out**, against Homebrew's formulas: every command-line tool
(so none of xz's GPL tools ship, only the 0BSD liblzma), zstd's legacy
(pre-0.8) frame decoding, which no TIFF carries, the TurboJPEG API,
libwebpmux, and OpenJPEG's codec tools, which are what pull libpng, libtiff
and lcms2 into Homebrew's build. xz is built with CMake, not autotools.

**libtiff found our codecs by luck at first.** The first recipe named
`JPEG_LIBRARY`, `LZMA_LIBRARY`, `WEBP_LIBRARY` and `ZSTD_LIBRARY`; CMake
listed all of them under "Manually-specified variables were not used". It
still linked our copies, only because `CMAKE_PREFIX_PATH` puts `dist`
before Homebrew. libtiff's find modules read `LIBLZMA_*`, `WebP_*` and
`ZSTD_LIBRARY_RELEASE` (`cmake/Find*.cmake`), and JPEG comes through
libjpeg-turbo's CMake package (`libjpeg-turbo_DIR`); the recipe now names
those, and stops CMake probing Homebrew's libdeflate and LERC, which are
off. The configure log now lists only the shared `SQLite3_*` variables as
unused. The link check in `build-deps.sh` also fails on a Homebrew copy of
any of the six.

**Signed tarballs.** Four of the six projects publish a signature, not a
sha256, so `deps.lock`'s `verify` column gains `gpg`: the build still
checks the pinned sha256, and `dev/deps/verify-signatures.sh` shows that
sha256 is of a tarball upstream signed. It verifies each with `gpgv`
against that pin's key alone, in a throwaway `GNUPGHOME`, and fails on a
key or signature no pin uses. It runs in deps-watch's pin gate on Ubuntu,
which has `gpgv`; macOS doesn't, so not in the build. Each key's
fingerprint was checked against a second source:

| Pin | Key | Checked against |
|---|---|---|
| xz | `3690 C240 CE51 B467 0D30 AD1C 38EE 757D 6918 4620` (Lasse Collin) | tukaani.org; Debian's packaged key |
| libjpeg-turbo | `0338 C8D8 D9FD A62C F9C4 21BD 7EC2 DBB6 F4DB F434` | libjpeg-turbo.org; Debian's packaged key |
| libwebp | `6B0E 6B70 976D E303 EDF2 F601 F9C3 D6BD B823 2B5D` | keyserver.ubuntu.com; Debian's packaged key |
| libtiff | `B1FA 7D81 EEB8 E663 9917 8B97 33EB BFC4 7B3D D87D` (Even Rouault) | keys.openpgp.org; Arch's `validpgpkeys` |

zstd publishes a `.sha256` (`upstream`); OpenJPEG publishes neither
(`self`; its GitHub archive's sha256 matches Homebrew's and Arch's).

```text
  ok   xz 5.8.5: signed by "Lasse Collin <lasse.collin@tukaani.org>"
  ok   libjpeg-turbo 3.2.1: signed by "The libjpeg-turbo Project (Signing key for official binaries) <information@libjpeg-turbo.org>"
  ok   libwebp 1.6.0: signed by "WebP release signing key <webp-discuss@webmproject.org>"
  ok   libtiff 4.7.2: signed by "Even Rouault <even.rouault@spatialys.com>"
[signatures] PASS: 4 gpg pins verified
```

A/B: libtiff's signature swapped for xz's fails naming libtiff; xz's key in
place of libwebp's fails naming libwebp, and a stray file in `sigs/` fails
as an orphan.

**Checks.** `check-closure.py` loads 11 Homebrew packages, exactly the
allowlist (abseil geos gettext glib librttopo libxml2 mdbtools openssl@3
pcre2 protobuf sqlite), down from 17. On the rebuilt engine, comms and
GDAL Java bindings: the four engine canaries, `make test`,
`test-gdal-projection`, `test-gdal-network`, `test-render`,
`check-runtime` (provenance PASS, 134 libraries), `app/bundle.sh` (no
minos warning) and `test-app-bundle`, `test-check-*.sh`, the licence check
(59 components) and `deps-watch.py --check-lock` (15 pins) all pass.

## G1.42 — sqlite, GEOS and librttopo off Homebrew, and SHA3-256 pins (2026-12-14, branch `deps/source-builds-c`, issue #386 PR c)

Part c of #386 moves the last three libraries `dev/deps` took from
Homebrew: sqlite (one runtime for the engine, GDAL, PROJ and
libspatialite), GEOS and librttopo. `build-deps.sh` now needs only
Homebrew's cmake, ninja and pkgconf. Versions are the Brewfile pins they
replace; each tarball's sha256 matches Homebrew's formula.

```text
[deps] sqlite 3.55.0: R-tree and column metadata only
[deps] geos 3.15.1: the engine's, GDAL's and SpatiaLite's geometry library
[deps] librttopo 1.1.0: SpatiaLite's topology library, on this GEOS
[deps] OK: minizip uriparser freexl boost-headers libkml assimp zstd xz libjpeg-turbo libwebp libtiff openjpeg sqlite geos librttopo proj gdal libspatialite in .../dev/deps/dist
```

**sqlite has only what macTAK uses** (the owner's choice on #386,
2026-12-14, over matching Homebrew's 14 options). A grep of the engine
(`src/takkernel`), GDAL 3.13.3, PROJ 9.9.0 and libspatialite 5.1.0 found
two features in use: the R-tree (GeoPackage and SpatiaLite spatial
indexes, the engine's GeoPackage reader) and column metadata
(`sqlite3_column_table_name`, GDAL's GeoPackage driver). Nothing calls
FTS3/4/5, Geopoly, the session extension, dbstat, STAT4, the JSON or math
functions, or `sqlite3_load_extension`; the engine calls `spatialite_init`
directly rather than loading SpatiaLite as an extension. API armor
(argument checks on the C API) is on too: a guard, not a feature.

```text
$ dist/bin/sqlite3 :memory: 'PRAGMA compile_options' (selected)
ENABLE_API_ARMOR ENABLE_COLUMN_METADATA ENABLE_RTREE OMIT_JSON OMIT_LOAD_EXTENSION THREADSAFE=1
```

What a received database that uses the rest does, on a file Homebrew's
sqlite wrote with a plain table, an R-tree and an FTS5 table: it opens,
the plain table and the R-tree read, `integrity_check` says ok, and only
the FTS5 table fails (`no such module: fts5`), as JSON functions would
(`no such function: json`).

**libspatialite's one extension-loading call.** Without extension loading
our sqlite doesn't export `sqlite3_enable_load_extension`, and
libspatialite calls it once: `SqlProcExec` opens a second connection to
the same file and turns extension loading on in it
(`src/stored_procedures/stored_procedures.c`). The local model's first
recipe defined `-DLOADABLE_EXTENSION` for the whole build to skip that
call. That flag builds libspatialite as a loadable extension
(`headers/spatialite/sqlite.h` switches to `sqlite3ext.h`, calling
sqlite through an `sqlite3_api` pointer nothing in macTAK sets);
upstream's `Makefile.am`s set it only for the `mod_spatialite` copies.
The recipe instead replaces that one call with a comment, and stops if
the line isn't there exactly once, so a version bump that moves it is
caught.

**GEOS and librttopo.** GEOS is built with CMake, without `geosop`,
benchmarks or docs; GDAL finds it through `GEOS_DIR` (its configure log
names `dist`). librttopo comes from OSGeo's release tarball, which ships a
ready `configure`; Homebrew builds Debian's git-export tarball instead,
which needs autogen. The two have the same source files. Neither project
publishes a checksum (`self`).

**SHA3-256 pins.** sqlite.org publishes a SHA3-256 for each download, not
a sha256 or a signature, so `deps.lock`'s `verify` column gains `sha3`
(the owner's choice). Upstream's value is committed as
`sigs/sqlite-autoconf-3550000.tar.gz.sha3-256`, and
`verify-signatures.sh` recomputes it on the downloaded tarball in
deps-watch's pin gate, next to the `gpg` pins.

```text
  ok   sqlite 3.55.0: SHA3-256 matches upstream's
[signatures] PASS: 5 pins verified (gpg and sha3)
```

A/B: the committed value replaced by 64 zeros fails naming sqlite's
SHA3-256 mismatch; a stray `sigs/stray.sha3-256` fails as an orphan.

**Checks.** `check-closure.py` loads 8 Homebrew packages, exactly the
allowlist (abseil gettext glib libxml2 mdbtools openssl@3 pcre2
protobuf), down from 11; GDAL, PROJ, libspatialite and the engine link
`dist`'s libsqlite3, and the bundle carries one libsqlite3, one GEOS and
one librttopo. On the rebuilt engine, comms and GDAL Java bindings: the
four engine canaries, `make test`, `test-gdal-projection`,
`test-gdal-network`, `test-render`, `check-runtime` (provenance PASS, 134
libraries), `app/bundle.sh` (no minos warning) and `test-app-bundle`,
`test-check-*.sh`, the licence check (59 components),
`deps-watch.py --check-lock` (18 pins) and `verify-signatures.sh` all
pass.

## G1.43 — glib, PCRE2, libintl and libmdb off Homebrew (2026-12-15, branch `deps/source-builds-d`, issue #386 PR d)

Part d of #386 moves the engine's Access reader off Homebrew: MDB Tools'
libmdb (5.5's `formats/msaccess`, which reads FalconView DRW and LPT
files) and the glib stack it needs, glib with its PCRE2 and gettext's
libintl. Versions are the Homebrew pins they replace; each tarball's
sha256 matches Homebrew's formula, glib's also matches GNOME's
`.sha256sum`. The licence inventory's glib row still said 2.90.1;
Homebrew's pin and ours are 2.90.2.

```text
[deps] gettext 1.0: libintl only
[deps] pcre2 10.49: 8-bit, no JIT
[deps] glib 2.90.2: on our pcre2 and libintl
[deps] mdbtools 1.0.1: libmdb only, on our glib
[deps] OK: gettext pcre2 glib mdbtools minizip uriparser freexl boost-headers libkml assimp zstd xz libjpeg-turbo libwebp libtiff openjpeg sqlite geos librttopo proj gdal libspatialite in .../dev/deps/dist
```

**libintl comes from gettext 1.0** (the owner's choice on #386,
2026-12-15, over glib's proxy-libintl stub). Only `gettext-runtime/intl`
is built. NLS stays on: with `--disable-nls`, gettext builds its libintl
and then doesn't install it, and glib's meson stops with "Dependency
'intl' is required but not found". `--with-included-libintl` installs
it; the recipe then checks that `libintl.8.dylib` is there. Only `intl`
is built, not the top-level `gnulib-lib`, which is for gettext's
programs and needs `libintl.h` installed first (the second build's
failure); `intl` carries its own gnulib subset.

**glib** is built with meson (meson joins the Brewfile as a build tool)
with no NLS, introspection, tests, docs, man pages, dtrace or sysprof,
on our PCRE2 and libintl and macOS's libffi, zlib and iconv. The SDK has
libffi but no `libffi.pc`, so the recipe writes one into a build-only
pkg-config directory. meson writes absolute install names; the recipe
rewrites them to `@rpath` for every glib library, libgirepository too,
which glib builds even with introspection off (the link check caught it
in the fourth build).

**PCRE2** is the 8-bit library only, with Unicode and without JIT.
gettext and PCRE2 publish signatures, not checksums, so they are `gpg`
pins: Bruno Haible's key for gettext and Nicholas Wilson's for PCRE2,
each from keys.openpgp.org and matching the fingerprints Arch's
PKGBUILDs list. MDB Tools publishes neither (`self`).

**libmdb.** mdbtools' configure falls back to a bundled fake glib when it
finds none; the local model's recipe grepped `config.log` for it, but
the log always names both `FAKE_GLIB_TRUE` and `FAKE_GLIB_FALSE`, so it
failed every build. The recipe now checks the result instead: libmdb
must link `@rpath/libglib-2.0`.

Every glib tool, libgirepository, `pcre2grep`, `pcre2test` and
libpcre2-posix land in `dist` but don't ship: the bundle's Frameworks
gain only `libintl.8`, `libpcre2-8.0`, `libglib-2.0.0` and `libmdb.3`.

**Checks.** `check-closure.py`: 150 libraries, 4 Homebrew packages still
loaded (abseil libxml2 openssl@3 protobuf), exactly the allowlist, down
from 8. On the rebuilt engine, comms and GDAL Java bindings: the engine
canaries, `make test`, `test-gdal-projection`, `test-gdal-network`,
`test-render`, `dev/g4/test/falconview.sh` (DRW and LPT through our
libmdb), `check-runtime` (provenance PASS, 134 libraries),
`app/bundle.sh` and `test-app-bundle`, `test-check-*.sh`, the licence
check (59 components), `deps-watch.py --check-lock` (22 pins),
`verify-signatures.sh` (7 pins) and `test-deps-watch.sh` all pass.

## G1.44 — OpenSSL, libxml2, protobuf, abseil and nlohmann-json off Homebrew (2026-12-15, branch `deps/source-builds-e`, issue #386 PR e)

Part e of #386 moves the last libraries the app ships off Homebrew:
OpenSSL 3.5.10 (libssl, libcrypto and the legacy provider), libxml2
2.15.4, abseil 20260817.0 and protobuf 37.0 (libprotobuf-lite, its two
UTF-8 libraries and protoc, which generates commo's C++ at build time and
never ships), plus nlohmann-json 3.12.0, the header tinygltf compiles into
libtakengine. Versions are the Homebrew pins they replace. curl, ngtcp2,
commo and the engine now build against `dev/deps/dist`; the Homebrew
allowlist is empty and the Brewfile keeps build tools only, plus the
`openssl@3` formula, whose CLI makes the TLS tests' throwaway PKI
(nothing links it).

```text
[deps] openssl 3.5.10: the one TLS stack in the process
[deps] libxml2 2.15.4: commo's CoT parser
[deps] abseil 20260817.0: protobuf's runtime
[deps] protobuf 37.0: libprotobuf-lite and protoc
[deps] nlohmann-json 3.12.0: headers for tinygltf (nothing built)
```

**OpenSSL reads nothing from the build machine** (the owner's choice on #386,
2026-12-15). OpenSSL compiles in three paths: OPENSSLDIR (where it
looks for `openssl.cnf` and, unused here, CA files), MODULESDIR (providers)
and ENGINESDIR. Left at their defaults they'd point into the build folder,
`/Users/runner/...` on CI, which any user named runner could create on
someone else's Mac. All three point under `/var/empty/mactak-openssl`,
which only root can write and which never exists. MODULESDIR and
ENGINESDIR are set on `make build_sw` only, so `install_sw` still puts
the files in `dist/lib/ossl-modules` and `dist/lib/engines-3`; the recipe
checks libcrypto's strings for the root-only path and against the build
folder. The app already sets `OPENSSL_MODULES` to its Frameworks folder
(CommsRuntime.swift), so the legacy provider loads as before. curl is
built without a CA bundle or path and nothing calls
`SSL_CTX_set_default_verify_paths`, so the new OPENSSLDIR changes no
certificate lookup.

**legacy.dylib is a loadable bundle** (MH_BUNDLE), which has no install
name, so build-deps.sh's `@rpath` install-name check skips
`lib/ossl-modules/` (the second build's failure); its link checks still
run. app/bundle.sh copies it from `dist/lib/ossl-modules`.

**abseil: only what's loaded ships** (the owner's choice). abseil and
protobuf stay shared, as Homebrew builds them. commo's link line still
names every abseil library (ld64 doesn't chase protobuf's abseil
dependencies), but now with `-dead_strip_dylibs`, so only the libraries
that resolve a symbol are recorded: libcommoncommo links 2 directly, the
JNI library none. The bundle still ships 79 of the 94 dist builds
(Homebrew's bundle had 96), because libprotobuf-lite itself links 79;
with shared libraries that is the floor.

**curl and ngtcp2** build against dist's OpenSSL, with an rpath to it for
configure's link tests. Their cache stamps now say `deps-openssl`, so a
copy built against Homebrew's openssl@3 of the same version rebuilds.
commo's canaries check that both its libraries link `@rpath/libcrypto.3`
and nothing under `/opt/homebrew`.

**Outside the app, OPENSSL_MODULES has to be set.** With the module path
root-only, nothing but `OPENSSL_MODULES` can lead OpenSSL to the legacy
provider; Homebrew's openssl@3 had found it under `/opt/homebrew`. The
first test run caught both places commo runs outside the bundle:
`test-tls-floor` ("Could not load ossl legacy provider", then "Invalid
format for client cert" on the legacy `.p12`), and `make test-app`, whose
enrollment tests failed at signing ("Output certificate storage
generation failed": commo writes the enrolled identity as a legacy
PKCS#12). `atak-headless` and `make test-app` now point it at
`dist/lib/ossl-modules` unless it is already set, as the app points it at
its Frameworks.

**Two link fixes in build-commo.sh.** The shim had relied on
`-I/opt/homebrew/include` for protobuf's top-level `utf8_validity.h`;
it now links that header and `utf8_range.h` in. And the JNI library
needs an rpath to dist (its OpenSSL, libxml2 and protobuf-lite are
`@rpath`), but `install_name_tool -add_rpath` stopped with "larger
updated load commands do not fit": the rpath now goes on its link line,
with `-headerpad_max_install_names` for the install-name edits that
follow and the bundle's rpath rewrite.

**The dev/deps cache is per SDK.** Every macOS job shared one cache
key, whatever its runner. On #398's rerun the native-engine job
(macos-26) restored a dist an xcode-27 job had saved, and its canary
failed loading libtakengine: glib, built against the 27 SDK, calls
`pipe2`, which macOS 26's libSystem lacks ("Symbol not found: _pipe2").
The cache key and `build-deps.sh`'s BUILD-STAMP now include
`xcrun --show-sdk-version`, so a dist is reused only on the SDK it was
built with. (This was already possible on main since PR d; it showed
up here.) The first xcode-27 run under the new key then built every
dev/deps library (~28 min) inside commo-stack's 30-minute limit and was
cancelled; a job that doesn't finish never saves its cache, so it would
have missed every time. commo-stack's limit is now 60 minutes (as
native-engine's) and shell-compile's 45, for when it misses too.

**gettext's download** moved from `ftpmirror.gnu.org`, whose redirect
sent the first build to a mirror with a mismatched certificate (curl 60,
which lib.sh's `fetch` then reported as a sha256 mismatch), to
`ftp.gnu.org`. Same tarball, same sha256.

**Checks.** `check-runtime`: 114 libraries, 0 Homebrew packages, provenance
PASS. The bundle: 117 Frameworks libraries, 0 Homebrew packages, 79
abseil. On the rebuilt dist, comms and engine (ANGLE): commo's four
canaries, `make test`, `test-jni`, `test-tls`, `test-tls-floor`,
`test-commo-https`, `test-mp-server`, `test-quic`, `test-roundtrip`
(against `fake-cot-server.py`), `test-cot-golden`, `test-gdal-projection`,
`test-gdal-network`, `test-render`, `app` and `test-app-bundle` (commo
loads the bundle's legacy provider), `make test-app` (542 tests, 1
skipped), the licence check with and without `--bundle` (60 components),
`deps-watch.py --check-lock` (27 pins), `verify-signatures.sh` (8 pins)
and `test-check-*.sh` / `test-deps-watch.sh` all pass.

## G1.45 — the allowlist goes, and the Maven jars are pinned (2026-12-16, branch `deps/source-builds-f`, issue #386 PR f)

Part f closes #386's move off Homebrew. Since part e the app ships no
Homebrew library; this part makes that the rule and pins what's left that
came from a package manager, the Maven jars.

**The allowlist is deleted.** `check-provenance.py` now fails any staged
library whose source is Homebrew, with no exceptions and no
`MACTAK_HOMEBREW_ALLOWLIST` override; `test-check-provenance.sh` checks
that one does fail. `check-licenses.py` no longer maps Homebrew formulas
from the Brewfile, so every bundle library maps to the inventory by
filename prefix, and `stage-licenses.py`'s source offer names
`dev/deps/deps.lock`, `dev/g2/build-angle.sh` and the jar pin file
instead of the Brewfile. The Brewfile keeps build and test tools only.

**Maven jars: Gradle dependency verification, sha256 only** (the owner's
choice, 2026-12-16). `dev/g1/kernel/gradle/verification-metadata.xml`
was written with `--write-verification-metadata sha256` over the kernel
build plus `:port:test` and `:shared:test`, so the test classpaths are
covered too (178 components, jars and poms). `build-kernel-jars.sh`
copies it into the work copy's `gradle/` before the first Gradle run;
`test-kernel.sh` and dev/g3/test's oracles run Gradle on that copy, so
they're checked as well. android-port 3.1.0-g55 is built from source
there and its jar's hash varies by machine, so it's trusted by name
(`<trusted-artifacts>`). The wrapper gets `distributionSha256Sum` for
gradle-8.13-all.zip, from services.gradle.org's published sha256; a
takkernel that moves off 8.13 stops the build until the pin moves. A
changed hash fails the build ("Dependency verification failed for
configuration ':port:compileClasspath'", checked by editing antlr's).

The pin file sits in a `gradle/` folder because osv-scanner only
recognises `verification-metadata.xml` there.

**OSV advisories on the jars** (the owner's choice: keep 5.5's pins,
waive with expiry). Pinning puts the jars in front of `supply-chain.yml`'s
OSV scan, which found 53 advisories over 21 packages. Seven shipped jars
have 16 of them: bcprov and bcpkix 1.78.1, commons-text 1.9, commons-lang3
3.11, guava 30.0-jre, org.json 20220924 and okio-jvm 3.2.0, all ATAK
5.5's versions. `dev/g1/kernel/gradle/osv-scanner.toml` waives each until
2027-06-16, with the jar in the reason; #399 tracks checking reach or
upgrading. The other 31 are on jars that are build- or test-only (jackson,
h2, jsoup, junit, gson, commons-io, commons-compress, ...), waived as not
shipped. A local run of the pinned osv-scanner 2.7.1 over the repo finds
nothing unwaived. OSV still doesn't read `deps.lock`: deps-watch checks
those pins against NVD (#389), and OSV has little C-library data keyed by
version.

**JOGL's natives jars are gone** (12, every platform's, gluegen's
included): `runtime-classpath.gradle` excludes `*-natives-*.jar`.
macTAK renders through its GLES shim on ANGLE and never loads JOGL's
natives; the class jars stay, because engine and port classes name JOGL
types. `licenses/engine-jars.txt` drops the 12 and the kernel dist goes
from 57 jars to 45.

**Checks.** On this Mac (Xcode 27.3's SDK; the Command Line Tools were
still 27.2, so plain `xcrun --show-sdk-version` failed until `SDKROOT`
named Xcode's SDK): `make deps`, the ANGLE engine build, commo,
`make gdal-java`, `test-app-bundle` (116 Frameworks libraries, 47 jars
with no natives; GDAL, OGR, commo's legacy provider and the 2525 symbols
all run from the bundle), `check-runtime`, `test-render`, `make test-app`
(542 tests, 1 skipped), `test-kernel.sh`, the coord, symbol and CoT
golden tests, the licence check with and without `--bundle` (60
components, 47 jars), `test-check-provenance.sh`, the pinned osv-scanner
(0 unwaived) and `make lint` all pass.

## G1.46 — the bundle on a clean Mac (2026-12-16, branch `deps/clean-vm-g`, issue #386 PR g)

Part g is #386's last step and #152's last item. It runs the bundle on a
Mac that has never built macTAK, from a snapshot, so a library the bundle
lacks can't be found elsewhere on the machine.
`make clean-vm-launch` runs `dev/clean-vm/launch-test.sh`.

**The VM.** A VMPal macOS VM: 27.2.1, display 1440x900 at 2x, agent
control on, a user account and nothing else. Its snapshot "clean 27.2.1
(before macTAK, no JDK)" is taken before anything of macTAK's goes in, and
every run reverts to it, before and after. VMPal Tools in the VM runs
commands as the user (no admin exec), so the JDK goes in
`~/Library/Java/JavaVirtualMachines`, which `java_home` searches too. The
snapshot has an `/opt/homebrew`, which the check makes
unreadable, so nothing loads from it. `MACTAK_CLEAN_VM` names the VM;
`MACTAK_CLEAN_VM_SNAPSHOT` names the snapshot.

The VM's macOS is 27.2.1, not the 27.0 floor; the floor itself is the
`minos` check's (`check-provenance.py`). What this run adds is the
machine: no Homebrew libraries, no JDK, no build tree.

**What it checks.**

- **Without a JDK:** the "macTAK needs Java 21" panel (#388) must be on
  screen (VMPal's OCR) and the reason in the app's log.
- **With the JDK:** the pinned Temurin 21.0.13.1+2 tarball (sha256
  checked on both sides) goes in, then the app runs under
  `DYLD_PRINT_LIBRARIES=1`. The engine must attach the bundled basemap and
  elevation. The map's middle must be imagery, not black or one colour:
  sampled every 4 px, under 20% black and at least 500 colours. And every
  image dyld loaded must be one of:
  - `Contents/Frameworks`,
  - the app's binary,
  - the JDK,
  - `/usr/lib` or `/System`.
- `--check-comms-runtime` (commo's OpenSSL legacy provider from
  `Contents/Frameworks`) and `--check-symbols` must pass in the VM.
- **Commo:** the VM's copy and one on the dev Mac run the G3 exit scripts
  (G3 exit PR b) against OpenTAKServer with the mesh off. Each must hear the other
  through the server and receive the other's point, both chats and both
  receipts. Their places are inside the bundled basemap.

**OpenTAKServer from the VM.** The exit's OTS publishes on 127.0.0.1
only. A relay published on the Mac's address on VMPal's VM-only network
(192.168.128.1) reaches the VM and not the LAN. A Python relay run from
the terminal on the Mac received nothing: no Local Network permission,
and ping from it says "No route to host" too. The relay is therefore an
nginx `stream` proxy in VMPal's container engine, on OTS's compose
network, using the nginx image OTS already pins
(`dev/clean-vm/relay-nginx.conf`). It is plain TCP, so TLS stays end to
end. The server's certificate names only "opentakserver", as for the G3
exit, so the host isn't checked by name.

**Local Network.** On first launch macOS asks whether macTAK may find
devices on local networks (the mesh is on by default). Unanswered, the
enrolment from the VM times out. The check clicks Allow under macTAK's
prompt, found by its title, and never another prompt's. VMPal Tools has
its own such prompt in the VM, left unanswered.

**What the first runs found.**

- **The Java 21 panel never showed** (#388's own fix). On the 1440x900
  display the window was blank: no panel, no "Starting the map…", and a
  sidebar of just "Markers". A view-tree dump (a `DYLD_INSERT_LIBRARIES`
  helper, not committed) showed the split view's host 1880 pt tall in a
  789 pt window, at y = −519.5. `JDKMissingView` had
  `.frame(maxWidth: 440)` around text that wraps with
  `fixedSize(vertical:)`. The split view sizes its detail at width 0 as
  well, and there the panel asked for 1776 pt (740 pt at width 100). The
  window grew to fit and pushed everything off screen. With
  `.frame(width: 440)` it is 228 pt tall at every proposed width (checked
  with `NSHostingController.sizeThatFits`), and the VM shows the panel.
  A development Mac never saw it, because there the JDK is found.
- **The bundle must stage a basemap.** Without one the map is black; the
  check's preflight fails a `launch.json` with no `basemaps`.
- **VMPal Tools reconnects once after the first sign-in from the
  snapshot**, which dropped a 241 MB copy. The check now waits for three
  answers in a row and retries a copy once.
- **The app's log says PASS on a blank first frame.** With a basemap
  attached, the engine logged "content pixels=0 … PASS": the app turns
  the content gate off (`LaunchConfig.mapConfig`), but the verdict line
  stays. This check reads the screen instead; #403 tracks the log line.
- **OpenTAKServer's preflight failed once** with "certificate is not yet
  valid" right after its test enrolment; three reruns passed (#404).

**The first full run** (the #400 bundle with this fix and the San
Francisco data, Temurin 21.0.13.1+2):

- no JDK: the panel on screen, the reason logged;
- dyld: 1296 images: 116 from `Contents/Frameworks`, the binary, 10 from
  the JDK, 1169 from the system, 0 anywhere else;
- the map area: 11.4% black (the margins), 1011 colours;
- both runtime checks pass;
- commo: both copies enrolled and met through OTS in 2.5 s;
- the Mac's copy removed its 2 enrolled items.

PASS.

## G1.47 — abseil and protobuf-lite static, inside commo (2026-12-16, branch `deps/abseil-static`, issue #401)

**Why.** The bundle shipped 79 abseil dylibs plus
`libprotobuf-lite.37.0.0.dylib` and `libutf8_validity.37.0.0.dylib`,
because libprotobuf-lite links 79 abseil libraries and, with shared
libraries, that link is the floor (G1.44). 81 dylibs the app does not
choose, only inherits.

**Where abseil goes.** The issue named two options: abseil static into
libprotobuf-lite, with commo's direct abseil calls resolved through it;
or protobuf-lite and abseil both static into `libcommoncommo.dylib`.
The second was chosen. Abseil keeps process-wide state (logging,
synchronisation), so two copies of it in one process are unsafe, and
commo is the only user: it calls abseil's logging directly, from
protobuf's inline CHECKs, and uses protobuf-lite. Its JNI library
(`libcommoncommojni.dylib`) names `-lprotobuf-lite` on its link line but
resolves no symbol from it, so it gets no copy. The second option also
keeps abseil from being exported by a shared protobuf and drops three
kinds of dylib from the bundle. Upstream protobuf's CMake forces abseil
shared when protobuf is shared, "to avoid ODR violations", so protobuf
is static too.

**The canary.** `dev/g1/build-commo.sh` links the abseil `.a` archives
instead of the dylibs, and `libprotobuf-lite.a` into the shim. It then
fails the build if either commo dylib loads a shared protobuf, abseil or
utf8_range, if libcommoncommo lacks protobuf or abseil symbols, or if the
JNI library defines any protobuf or abseil symbol of its own.

**Results.**

Built from scratch in the worktree (`dev/deps/dist` too), ANGLE engine:

- `libcommoncommo.dylib` loads only OpenSSL, libxml2 and macOS
  libraries; it grows from 2.5 MB to 3.9 MB with protobuf-lite and
  abseil inside. The new canary passes.
- `Contents/Frameworks`: 36 files, down from 117; the app is 226 MB, down
  from 231 MB.
- `test-app-bundle`: 36 libraries, all macTAK's own builds; 37 Mach-O
  files load only what the bundle carries and macOS provides; the
  licence check passes (60 components, 36 manifest libraries).
- commo: `test-jni`, `test-tls`, `test-tls-floor`, `test-quic`,
  `test-commo-https`, `test-mp-server` and the CoT round trip
  (`run.sh 15` against `fake-cot-server.py`) pass.
- `check-deps`, `check-runtime`, `test-render` pass; `make test-app` runs
  542 tests, 0 failures, 1 skipped (Apple's geocoder, network only).

PASS.

## G1.48 — the app carries its Java runtime (2026-12-17, branch `jdk/bundle-runtime`, issue #388 part b)

**Why.** The app started a JDK 21 installed on the Mac, and when it found
none it showed a "macTAK needs Java 21" panel in place of the map; the
clean-VM check (G1.46) installed a pinned Temurin into the VM to get past
that. The runtime `make jdk-runtime` builds (#388 part a) now ships in the
bundle instead: nothing to install, one Java the app is tested with, and
the VM stays without a JDK: the app must run on its bundled runtime alone.

**Where it lives.** `Contents/runtime/Contents/Home`, the layout jpackage
uses for a runtime it bundles; `app/bundle.sh` copies
`dev/jdk/runtime-dist/runtime` there and fails if the runtime isn't the
openjdk build `deps.lock` pins. Its PROVENANCE.txt goes beside the engine
data, as `Contents/Resources/engine/JAVA-RUNTIME-PROVENANCE.txt`, not
inside the runtime: codesign treats that tree as code.

**Which Java the app starts.** `$MACTAK_JAVA_HOME` when set (the
development override), else the app's own runtime when running from an
.app, else, outside a bundle (where `swift run` and the tests live), the
old lookup, `$JAVA_HOME` then `/usr/libexec/java_home`. A bad override or
a missing or damaged runtime is an error naming the reason, never a silent
fallback to another JDK; inside the app `JAVA_HOME` is ignored.

**libjvm's install name.** The JDK's `lib/*.dylib` link
`@rpath/libjvm.dylib` with no rpath pointing at `lib/server`. At run time
libjli has already loaded libjvm, so dyld reuses that image and the name
never needs resolving. `dev/deps/check-bundle.py` resolves that one name
only inside a directory ending in `Contents/runtime/Contents/Home`, to
that home's `lib/server/libjvm.dylib`; `dev/deps/test-check-bundle.sh`
proves the rule is scoped: the same libjvm/libuser pair passes inside such
a tree and fails outside it.

**The jdeps canary.** The runtime holds only the modules jlink was given.
`app/bundle.sh` runs jdeps over the engine's classes and jars, compares
the module list with the runtime's `--list-modules`, and fails the bundle
on a module the runtime lacks, so a jar that starts needing one fails
here, not on a user's Mac.

**Three traps the bundle check caught.**

- jlink writes a release file with only JAVA_VERSION and MODULES, and the
  app accepts only a home whose release file says `OS_ARCH="aarch64"`, so
  the first bundle rejected its own runtime ("missing or damaged").
  `build-runtime.sh` now adds IMPLEMENTOR, OS_ARCH and OS_NAME back with
  jlink's `--release-info add:` and fails if OS_ARCH is missing.
- jdeps prints warnings on stdout before its module list (android-port
  splits `java.awt.font` with java.desktop), so bundle.sh reads only the
  last line and requires it to be a module list.
- `DYLD_PRINT_LIBRARIES=1 env -u JAVA_HOME …` logs nothing: macOS drops
  `DYLD_*` variables for `/usr/bin/env`, a system binary. The variable
  goes after `env`, which sets it for the app.

**Results.** `make test-app-bundle` passes: 72 Mach-O files load only what
the bundle carries and macOS provides; both renders ran on the bundle's
own runtime; `--check-symbols` loaded libjvm from
`Contents/runtime/Contents/Home/lib/server`, with `JAVA_HOME` and
`MACTAK_JAVA_HOME` unset; `codesign --verify --deep --strict` passes. The
app grows from 226 MB to 310 MB (the runtime is 84 MB). `make test-app`:
542 tests, 0 failures (1 skipped, the network geocoder).

## G1.49 — no build paths in the bundle (2026-12-17, branch `deps/neutral-build-paths`, issue #408)

**The problem.** Ten of the bundle's libraries contained `/Users/`: GDAL,
PROJ, glib, gettext's libintl and libxml2 had compiled in default folders
under this Mac's `dev/deps/dist` (GDAL's data, plugin and gdalrc folders;
PROJ's data folder; glib's locale, charset-alias and GIO module folders;
libintl's LOCALEDIR; libxml2's default XML catalog), and the engine, commo,
GDAL's Java bindings, libtiff and the app binary carried source and
object-file paths in `__FILE__` strings and debug symbols. The app already
points GDAL and PROJ at the bundle's data, so the defaults were unused on
users' Macs, but they shipped the build user's name, and on a Mac where
those folders existed a library could read files from outside the bundle.
`RUNTIME-MANIFEST.txt` and `java/classes/.input-set` carried paths too.

**The defaults.** GDAL, glib, gettext (libintl) and libxml2's compiled-in
folders now point under `/var/empty/mactak-<library>`, as OpenSSL's already
did: `/var/empty` exists on every Mac, is root's, empty and read-only, so a
default there finds nothing. GDAL is configured on that prefix and installed
into dist with `cmake --install --prefix`; glib and gettext install into a
staging folder (DESTDIR) and are moved into dist (`stage_into_dist` in
`dev/deps/lib.sh`); libxml2 sets only its sysconfdir there. PROJ is built
with `EMBED_PROJ_DATA_PATH=OFF`. `undo_neutral` rewrites the pkg-config,
libtool, `*-config` and CMake files back to dist, and `rpath_ids` now also
turns glib's references to each other into `@rpath`.

**The prefix map.** Every dev/deps build, the engine, commo and GDAL's Java
bindings compile with `-ffile-prefix-map=<build folder>=/mactak-<part>`, so
`__FILE__` names no Mac's folder. OpenSSL is the exception: it already
compiles with source-relative paths and records its compiler flags in
libcrypto (`OpenSSL_version`), so `build-deps.sh`'s CPPFLAGS is unset for it.

**Strip, manifest, input set.** `stage-runtime.py` runs `strip -S` on every
library it stages, and `app/bundle.sh` on the app binary: debug symbols name
each object file's build path. The binary shrinks by 1.5 MB.
`app/bundle.sh` writes `RUNTIME-MANIFEST.txt`'s sources relative to the
checkout (after the provenance checks, which need full paths) and drops
`java/classes/.input-set`.

**The guards.** `build-deps.sh` fails if any dist library contains the
`dev/deps` folder's path, and `app/bundle.sh` fails if any file in
`MacTAK.app` contains the checkout's path or the home folder.

**Results.** Built from scratch in the worktree: no file in `MacTAK.app`
contains `/Users/`; `make test-app-bundle` passes (36 libraries, all macTAK's
own builds; 72 Mach-O files load only what the bundle carries or macOS
provides; both renders and commo ran on the bundle alone); `make test-render`
passes. The app is 306 MB (310 MB before).

## G1.50 — ngtcp2 1.27.1, Homebrew gdal 3.13.4_2 (2026-12-27, branch `deps/ngtcp2-1.27.1-gdal-3.13.4_2`)

Homebrew's `libngtcp2` moved to 1.27.1, so `brew-pins.py --formula`
failed every comms build at the old pin: `Homebrew's libngtcp2 is
1.27.1, dev/g1/fetch-ngtcp2.sh pins 1.27.0`. The native-engine job
builds commo too, so it failed the same way. Homebrew also rebuilt
its GDAL bottle (`3.13.4` → `3.13.4_2`, same upstream release), which
failed the supply-chain lock freshness check. Homebrew's GDAL isn't
shipped or linked; it is the network canaries' control `ogrinfo` and
`gdal_translate`.

**The tarball.** `ngtcp2-1.27.1.tar.xz` from GitHub: sha256
`efca0b48…67b4`, the checksum Homebrew's formula carries. 1.27.1
copies a validated path's DCID flags before it starts path
validation. The release names no CVE, so this is a regular pin move.

**Suites on 1.27.1 and gdal 3.13.4_2:**

```text
[brew-pins] PASS: dev/g1/fetch-ngtcp2.sh pins libngtcp2 1.27.1, Homebrew's release
[g1-ngtcp2] PASS: ngtcp2 1.27.1 + crypto_ossl (dev/deps' OpenSSL 3.5.10) in .../dev/g1/build-ngtcp2/prefix
[g1-commo] G1.2 comms stack OK — dylibs + jar staged in .../dev/g1/native-dist
[quic-test] PASS: commo streams over QUIC, refuses a clientAuth-only server certificate, names a failed handshake's cause, and delivers peer to peer over QUIC
[tls-floor] PASS: TLS 1.1 refused; TLS 1.2 forward-secret AEAD only, older suites behind the legacy switch; every TLS 1.3 group reached, hybrid post-quantum included
[commo-https] PASS: commo's https path verifies the CA it is given; refuses another CA, a wrong host name and a client-only certificate; holds the TLS 1.2 floor unless legacy TLS compatibility is on; doesn't crash
[gdal-network] PASS: layer files open without reaching the network
[gdal-network-raster] PASS: imagery and elevation open without reaching the network
Executed 542 tests, with 1 test skipped and 0 failures (0 unexpected)
[brew-pins] PASS: 9 Homebrew packages match Brewfile.lock.json
```
