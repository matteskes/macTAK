# macTAK's own native libraries

`build-deps.sh` builds the native libraries macTAK ships from the source
tarballs pinned in `deps.lock` into `dev/deps/dist`: OpenSSL 3, libxml2,
abseil, protobuf (and its protoc), nlohmann-json's header, gettext's
libintl, PCRE2, glib, MDB Tools' libmdb, minizip, uriparser,
freexl, libKML (with Boost's headers), assimp, zstd, liblzma (xz),
libjpeg-turbo, libwebp, libtiff, OpenJPEG, sqlite, GEOS, librttopo, PROJ,
GDAL and libspatialite. Since issue #386 the app ships no Homebrew
library. `dev/g1/build-native.sh` and `dev/g1/build-commo.sh` run it
first, and the engine, the JNI glue, commo (with its static curl and
ngtcp2) and GDAL's Java bindings (`dev/g2/fetch-gdal-java.sh`) link the
result. It's a no-op when
`dist/BUILD-STAMP` matches the pins and the script; CI caches `dist` on the
same inputs.

## Why not Homebrew's GDAL

The process should carry one TLS stack, OpenSSL 3. Homebrew's GDAL bottle
links **OpenSSL 4** directly and through libpq, thrift and Homebrew's curl,
and pulls in about 85 packages and 196 MB for formats macTAK refuses to open
(PDF, NetCDF, HDF5, Arrow, PostgreSQL, HEIF/AV1). Its version also moves with
`brew upgrade`.

This build:

- **has no curl and no TLS code at all.** GDAL can't fetch a URL, so
  `keepOffline()` (`dev/g1/jni-extra/mactak_gdal.cpp`) is a second line of
  defence, not the only one.
- **builds only the drivers macTAK allows** (the `keepOffline()` allowlist),
  plus the ones that come from the same sources; `gdal-drivers.txt` lists
  them all.
- **keeps one PROJ and one sqlite in the process.** libspatialite is rebuilt
  against this PROJ; GDAL uses its internal libgeotiff, because Homebrew's
  links Homebrew's PROJ. Everything links this sqlite by its full path,
  as the engine does.
- **pins the version.** A GDAL bump is one line in `deps.lock`.

It takes no library from Homebrew any more, only the build tools cmake,
ninja, meson and pkgconf. Those, and every Homebrew package the builds and
tests use, are pinned in `Brewfile.lock.json`; `brew-pins.py` checks them before each
build (#151; CONTRIBUTING.md, "Moving a Homebrew pin").

| Library | Built with | Left out |
|---|---|---|
| OpenSSL | libssl, libcrypto and the legacy provider (`ossl-modules/legacy.dylib`, for RC2 and 3DES in PKCS#12 files); config, provider and engine folders compiled in as a folder under `/var/empty`, which only root can write | the `openssl` tool, docs, tests, zlib, SSLv3 |
| libxml2 | the legacy API, as Homebrew's, and macOS's iconv and zlib; its default XML catalog under `/var/empty` | Python, readline, ICU, modules, HTTP, the `xmllint` tools, tests, docs |
| abseil | static, position-independent archives, C++17; linked into `libcommoncommo.dylib` only, with protobuf-lite, so no abseil dylib ships and the process has one copy (#401) | tests and test helpers |
| protobuf | libprotobuf-lite (commo's runtime), static inside `libcommoncommo.dylib` with utf8_range, and protoc, which generates commo's C++ at build time and never ships | zlib, tests, conformance, examples |
| nlohmann-json | `json.hpp` and `json_fwd.hpp`, for the engine's tinygltf; nothing is built | everything else in the tarball |
| gettext | libintl only, from `gettext-runtime/intl`, with NLS on (with it off, gettext installs no libintl); LOCALEDIR under `/var/empty` | every gettext tool, libasprintf, libtextstyle, Java and C# support, the C++ API |
| PCRE2 | the 8-bit library with Unicode | JIT, the 16- and 32-bit libraries; `pcre2grep`, `pcre2test` and libpcre2-posix are built but not shipped |
| glib | glib, gobject, gio, gmodule and gthread on libintl and PCRE2 above, and macOS's libffi, zlib and iconv; its locale, charset-alias and module folders under `/var/empty` | NLS (its own translations), introspection data, tests, docs, man pages, dtrace, sysprof; its tools and libgirepository are built but not shipped |
| MDB Tools | libmdb on glib above (the engine's Access reader, for FalconView DRW and LPT files) | the `mdb-*` tools, libmdbsql, the ODBC driver, man pages, bash completion |
| zstd | the library only | legacy (pre-0.8) frame decoding, the `zstd` tool, contrib, tests |
| xz | liblzma only (0BSD) | the GPL `xz`, `xzdec`, `lzmadec` and `lzmainfo` tools, scripts, NLS, docs |
| libjpeg-turbo | libjpeg.8 (the jpeg8 ABI) | the TurboJPEG API, tools, tests |
| libwebp | libwebp and libsharpyuv | libwebpmux, every tool, extras |
| libtiff | every codec Homebrew's has: JPEG, WebP, zstd, LZMA and macOS's zlib, on the libraries above | libdeflate, JBIG, LERC, OpenGL, the C++ API, tools, tests |
| OpenJPEG | the library only | the codec tools (and so libpng, libtiff, lcms2), JPIP, Java |
| sqlite | R-tree (GeoPackage and SpatiaLite indexes), column metadata (GDAL's GeoPackage driver), API armor | FTS3/4/5, Geopoly, session, JSON, math functions, extension loading, readline; the `sqlite3` shell is built for PROJ's build only and not shipped |
| GEOS | the C and C++ libraries | `geosop`, benchmarks, docs, tests |
| librttopo | GEOS above | static library |
| PROJ | libtiff and sqlite above (grid files, `proj.db`); no data folder compiled in (the app sets `PROJ_DATA`) | curl, network grids, apps |
| GDAL | the allowlisted drivers; internal libtiff, libgeotiff, libjpeg, libpng, giflib, json-c; its data, plugin and config folders under `/var/empty` | curl, every other driver and library, GNM, apps, Python |
| minizip | zlib 1.4's `contrib/minizip`, through a CMake wrapper (`minizip/CMakeLists.txt`), on macOS's zlib | everything else in zlib's tarball |
| uriparser | | tests, docs, the `uriparse` tool |
| freexl | | tests, examples |
| libKML | minizip and uriparser above, Boost's headers | Java, Python and Swig bindings, tests, examples |
| assimp | the OBJ, COLLADA and PLY importers (ATAK 5.5's model formats), macOS's zlib | every other importer, exporters, tools, tests |
| libspatialite | PROJ, sqlite, GEOS, librttopo, freexl and minizip above | libxml2 (its XmlBLOB functions and WFS client, which the engine doesn't use) |

The runtime needs only PROJ's `proj.db`, not Homebrew's 775 MB grid package:
the engine adds the geoid itself (`GdalElevationChunk`).

## Checking downloads

`fetch` in `lib.sh` downloads each tarball and refuses it unless its sha256
is the one in `deps.lock`. Where that sha256 comes from is the lock's
`verify` column (issue #386): `upstream` when the project publishes it,
`gpg` when the project signs its tarballs instead, `sha3` when it publishes
a SHA3-256 instead (sqlite.org), `self` when it publishes none of those. For `gpg` pins, the project's public key is committed in `keys/`
and its signature in `sigs/`; `verify-signatures.sh` downloads each such
tarball and checks the signature with `gpgv` against that key alone. It
runs in the deps-watch workflow on Ubuntu, since macOS has no `gpgv`; run
it locally after changing a `gpg` pin (it needs Homebrew's `gnupg`). Each
key's fingerprint was checked against a second source when it was added
(dev/g1/NOTES.md §G1.41). For `sha3` pins, upstream's SHA3-256 is committed
as `sigs/<tarball>.sha3-256`, and the same script checks the downloaded
tarball against it (§G1.42).

## The guards

`make check-deps` (`check.sh`), in CI's native and render jobs:

- **`check-gdal-drivers.sh`:** the built GDAL registers exactly the drivers in
  `gdal-drivers.txt`.
- **`check-closure.py`:** walks every library the engine, JNI glue, commo and
  GDAL's Java bindings load, resolving `@rpath` as dyld does. It fails on a
  TLS stack other than OpenSSL 3 (OpenSSL 4, GnuTLS, or Apple's libcurl with
  its LibreSSL), Homebrew's curl or libpq, Homebrew's GDAL, PROJ or
  libspatialite, a second copy of libgdal or libproj, or one library loaded
  from both Homebrew and `dist` (`test-check-closure.sh` is its A/B test).

`app/bundle.sh` and `check-runtime.sh` add:

- **`check-provenance.py`:** every staged library comes from `dist`,
  `dev/g1/native-dist` or `dev/g2/gdal-java-dist`, never from Homebrew;
  ANGLE is built from source
  (`make angle-from-source`), not copied from an Electron app
  (`test-check-provenance.sh`).
- **`check-bundle.py`:** besides its load checks, warns on any Mach-O file,
  one inside a jar included, built for a macOS newer than 27.0, macTAK's
  floor (`test-check-bundle.sh`).

The other two TLS-free pieces live with commo's other fetched dependencies
in `dev/g1`: `fetch-microhttpd.sh` builds libmicrohttpd without HTTPS, and
`fetch-curl.sh`'s static curl on OpenSSL 3 now serves the engine as well as
commo (`dev/g1/NOTES.md` §G1.31).

## Recipes and pins

`build-deps.sh` is a driver: `lib.sh` holds the helpers (`fetch` downloads
a `deps.lock` tarball, checks its sha256 and unpacks it) and
`recipes/<name>.sh` has one `build_<name>` function per library, run in
the order of `RECIPES`.

Each `deps.lock` line is `name version sha256 url verify cpe anitya
search`. `verify` says where the sha256 came from: `upstream` when the
project publishes it (zlib, Boost), `gpg` or `sha3` as above, `self` when it publishes none, or only
an md5, and the sha256 was computed here from the tarball at the URL. The
last three are for the dependency watch below.

## The dependency watch

`brew upgrade` no longer brings these libraries' security fixes, so
`deps-watch.py` (issue #389) checks each pin against NVD and
release-monitoring.org (Anitya), in `.github/workflows/deps-watch.yml`:

- **`cpe`:** NVD's `vendor:product` for the library, or `-` where NVD has
  none (libKML, PROJ, libspatialite). CVEs whose CPE ranges include the
  pinned version are **confirmed**.
- **`search`:** a word NVD's untagged CVEs are searched for. NVD leaves new
  CVEs without CPE data for weeks or months ("Awaiting Analysis",
  "Deferred"); one whose description has the word, as a whole word in any
  case, is listed as **needs review**: it may or may not affect the
  pin, and someone has to read it.
- **`anitya`:** the project's release-monitoring.org id; a pin behind its
  latest stable release is **stale**.

`--check-lock` fails on a pin line without the three columns. On a pull
request that adds or changes a pin, `--pr` fails when the new pin has a
confirmed CVE; needs-review CVEs and staleness are printed, never fail.
Weekly (Mondays) and by hand (`workflow_dispatch`), `--report` writes every
pin's findings into one open issue, "Dependency watch: CVEs and stale pins
in deps.lock", edited in place each run. Bumps stay manual: one PR per pin,
with the sha256 checked as above. `test-deps-watch.sh` is the canary, on
fixtures.

A confirmed CVE that can't be fixed by moving the pin (no fixed release
yet, or in code macTAK doesn't build) gets a line in `cve-waivers.txt`:
CVE id, pin, review date, reason. The waiver lapses on its date, and the
CVE fails the PR check again until it is renewed or fixed.

## Bumping a version

1. Edit the line in `deps.lock`: version, the tarball's SHA-256, URL and
   `verify`.
2. `make deps`, then `MACTAK_GLES=angle bash dev/g1/build-native.sh` and
   `make gdal-java`.
3. `make check-deps`. If the driver list changed, decide whether the new
   driver belongs: update `gdal-drivers.txt`, and for a driver macTAK
   should open, `keepOffline()`'s allowlist and its network probe
   (`dev/g1/NOTES.md` §G1.19, §G1.26).
4. The usual suites: `make test-render`, `make test-gdal-network`,
   `make test-gdal-projection`, `dev/g1/headless/test/layer.sh`.

## Where the libraries live

For development they stay in `dev/deps/dist`: the engine and the Java
bindings both find them through an rpath to `dev/deps/dist/lib`, so the
process loads one libgdal. A copy next to the engine would be a second one.

For the app, `stage-runtime.py` copies the engine, ANGLE, commo, GDAL's
Java bindings and every library they load into `Contents/Frameworks`, each
with an `@rpath` install name and `@loader_path` as its only rpath, and
`check-bundle.py` checks that every Mach-O file loads only what the bundle
carries (#152, `dev/g1/NOTES.md` §G1.32). `check-runtime.sh` runs the same
staging and check without an app, in CI.
