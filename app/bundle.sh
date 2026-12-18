#!/usr/bin/env bash
#
# Assemble the macTAK app bundle (G3.0, `make app`): build/MacTAK.app with
#
#   Contents/MacOS/MacTAK              the SwiftUI app (swift build -c release)
#   Contents/Frameworks/               every native library the app loads:
#                                      the engine and its JNI glue, commo and
#                                      OpenSSL's legacy provider module,
#                                      ANGLE, GDAL's Java bindings, our own
#                                      GDAL/PROJ/libspatialite and the
#                                      Homebrew libraries they link, all
#                                      @rpath-relative (dev/deps/stage-runtime.py)
#   Contents/runtime/Contents/Home     the Java 21 runtime the app starts: macTAK's OpenJDK build,
#                                      trimmed with jlink (dev/jdk/build-runtime.sh, #388)
#   Contents/Resources/engine/
#     java/classes/                    the render-side classes (env.sh's javac pass)
#     java/*.jar                       gdal.jar, the takkernel jars, slf4j-simple
#     gdal/, proj/                     GDAL_DATA and PROJ's proj.db (dev/deps/dist/share)
#     data/                            the map's basemaps and elevation (--basemap, --elevation)
#     RUNTIME-MANIFEST.txt             each staged library's source and SHA-256
#     launch.json                      what the app boots with (LaunchConfig.swift)
#   Contents/Resources/egm96-15.grid   the EGM96 geoid, for altitudes in MSL (G3.6)
#   Contents/Resources/wmm_cof         5.5's World Magnetic Model (WMMHR-2025), for magnetic north (G3.8)
#   Contents/Resources/AppIcon.icns    the app icon (CFBundleIconFile)
#   Contents/Resources/licenses/       third-party notices, every component's
#                                      license text and the GPL-3.0 source offer
#                                      (dev/deps/stage-licenses.py, check-licenses.py)
#
# The natives load nothing from the build machine (issue #152):
# dev/deps/check-bundle.py checks every Mach-O file, and the build fails
# unless it passes. Still to come before the bundle is distributable (G5):
# it is ad-hoc signed, like the dylibs it carries.
#
# Usage: app/bundle.sh [--basemap FILE] [--elevation PATH] (each repeatable)
#   With neither, the map opens on the G2 exit run's NAIP imagery and 3DEP
#   terrain when `make exit-run` has fetched them (dev/g2/build/exit-data).
#   Vector overlays aren't bundled: the app imports them into its ATAK
#   directory's overlays/, as 5.5 does (G4.1a; dev/g4/NOTES.md).
# Prereqs: as dev/g2/shell/run.sh (an ANGLE engine build, the kernel jars,
#   `make gdal-java`, `make jdk-runtime`).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/app
REPO="$(cd "$HERE/.." && pwd)"
APP_OUT="$REPO/build/MacTAK.app"
JAVA_RUNTIME="${MACTAK_JDK_DIST:-$REPO/dev/jdk/runtime-dist}"

basemaps=() elevations=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --basemap|--elevation)
      [[ $# -ge 2 ]] || { echo "bundle.sh: $1 needs a value" >&2; exit 2; }
      [[ -e "$2" ]] || { echo "bundle.sh: no such file: $2" >&2; exit 2; }
      case "$1" in
        --basemap) basemaps+=("$2") ;;
        --elevation) elevations+=("$2") ;;
      esac
      shift 2 ;;
    *) echo "bundle.sh: unknown option $1" >&2; exit 2 ;;
  esac
done
if [[ ${#basemaps[@]} -eq 0 && ${#elevations[@]} -eq 0 ]]; then
  exit_data="$REPO/dev/g2/build/exit-data"
  if [[ -f "$exit_data/sf-naip-2024.tif" && -f "$exit_data/sf-3dep-13.tif" ]]; then
    basemaps=("$exit_data/sf-naip-2024.tif")
    elevations=("$exit_data/sf-3dep-13.tif")
  fi
fi

# The render-side build environment: compiles the classes when stale and
# sets DIST, OUT (the classes), CP (the jars) and GDAL_JAVA.
# shellcheck source=SCRIPTDIR/../dev/g2/render/env.sh
source "$REPO/dev/g2/render/env.sh"

[[ -x "$JAVA_RUNTIME/runtime/bin/java" ]] \
  || { echo "bundle.sh: no Java runtime at $JAVA_RUNTIME/runtime — run: make jdk-runtime" >&2; exit 1; }
grep -qxF "$(grep '^openjdk ' "$REPO/dev/deps/deps.lock")" "$JAVA_RUNTIME/PROVENANCE.txt" \
  || { echo "bundle.sh: $JAVA_RUNTIME isn't the openjdk build deps.lock pins — run: make jdk-runtime" >&2; exit 1; }

swift build -c release --package-path "$HERE" --product MacTAK
BIN_DIR="$(swift build -c release --package-path "$HERE" --show-bin-path)"

rm -rf "$APP_OUT"
CONTENTS="$APP_OUT/Contents"
ENGINE="$CONTENTS/Resources/engine"
FRAMEWORKS="$CONTENTS/Frameworks"
mkdir -p "$CONTENTS/MacOS" "$ENGINE/java" "$ENGINE/data"
cp "$BIN_DIR/MacTAK" "$CONTENTS/MacOS/MacTAK"
# its debug symbols name every source and object file by its build path
# (#408); the codesign below seals the stripped binary
strip -S "$CONTENTS/MacOS/MacTAK" 2>/dev/null
cp "$HERE/Info.plist" "$CONTENTS/Info.plist"

cp -R "$OUT" "$ENGINE/java/classes"
# the render build's own record of its input paths; nothing reads it here (#408)
rm -f "$ENGINE/java/classes/.input-set"
jars=()
IFS=':' read -r -a cp_entries <<<"$CP"
for jar in "${cp_entries[@]}"; do
  cp "$jar" "$ENGINE/java/"
  jars+=("java/$(basename "$jar")")
done
# #388: the runtime holds only the modules jlink was given; a jar that starts
# needing another module must fail here, not on a user's Mac.
needed="$("$JDK/bin/jdeps" --print-module-deps --ignore-missing-deps --multi-release 21 \
  --class-path "$CP" "$OUT" "${cp_entries[@]}")" \
  || { echo "bundle.sh: jdeps failed" >&2; exit 1; }
# jdeps prints warnings (android-port's split java.awt.font package) on
# stdout before the list: the list is its last line, module names only.
needed="$(tail -n 1 <<<"$needed")"
[[ "$needed" =~ ^[a-z][a-z0-9.]*(,[a-z][a-z0-9.]*)*$ ]] \
  || { echo "bundle.sh: jdeps printed no module list (last line: $needed)" >&2; exit 1; }
have="$("$JAVA_RUNTIME/runtime/bin/java" --list-modules | sed 's/@.*//')"
missing=()
IFS=',' read -r -a needed_modules <<<"$needed"
for m in "${needed_modules[@]}"; do
  grep -qx "$m" <<<"$have" || missing+=("$m")
done
(( ${#missing[@]} == 0 )) \
  || { echo "bundle.sh: the Java runtime lacks module(s) the engine needs: ${missing[*]} (dev/jdk/build-runtime.sh MODULES)" >&2; exit 1; }
# The natives and everything they load, relinked to find each other in
# Frameworks. commo goes in when it's built (dev/g1/build-commo.sh).
roots=("$DIST/libtakengine.dylib" "$DIST/libtakenginejni.dylib" "$DIST/libEGL.dylib" "$DIST/libGLESv2.dylib"
       "$GDAL_JAVA/libgdalalljni.dylib")
for f in "$DIST/libcommoncommo.dylib" "$DIST/libcommoncommojni.dylib"; do
  [[ -f "$f" ]] && roots+=("$f")
done
# OpenSSL's legacy provider, which commo loads for PKCS#12 files in RC2 or
# 3DES (ATAK's own, and the Keychain's exports); the app points
# OPENSSL_MODULES at Frameworks (CommsRuntime.swift, G3 trap 7). dev/deps
# builds it with the OpenSSL commo links (#386).
legacy="$DEPS/lib/ossl-modules/legacy.dylib"
[[ -f "$legacy" ]] || { echo "bundle.sh: no OpenSSL legacy provider at $legacy" >&2; exit 1; }
roots+=("$legacy")
python3 -I "$REPO/dev/deps/stage-runtime.py" "$FRAMEWORKS" "${roots[@]}"
# codesign treats every file in Frameworks as code: the manifest goes beside the data
mv "$FRAMEWORKS/RUNTIME-MANIFEST.txt" "$ENGINE/"
# ship only the Homebrew versions Brewfile.lock.json pins (#151)
python3 -I "$REPO/dev/deps/brew-pins.py" --manifest "$ENGINE/RUNTIME-MANIFEST.txt" \
  || { echo "bundle.sh: the bundle would ship unpinned Homebrew libraries" >&2; exit 1; }
# nothing from Homebrew, and ANGLE built from source (#386)
python3 -I "$REPO/dev/deps/check-provenance.py" "$ENGINE/RUNTIME-MANIFEST.txt" \
  || { echo "bundle.sh: the bundle would ship a library from outside macTAK's own builds" >&2; exit 1; }
# the checks above need the sources' full paths; the bundle keeps them
# relative to the checkout (#408)
sed -i '' "s|  $REPO/|  |" "$ENGINE/RUNTIME-MANIFEST.txt"
cp -R "$DEPS/share/gdal" "$ENGINE/gdal"
cp -R "$DEPS/share/proj" "$ENGINE/proj"
# the EGM96 geoid for altitudes in MSL (G3.6): the engine's own grid
cp "$HERE/Resources/egm96-15.grid" "$CONTENTS/Resources/egm96-15.grid"
cp "$HERE/Resources/wmm_cof" "$CONTENTS/Resources/wmm_cof"
# the app icon (Finder, Dock, About): Info.plist's CFBundleIconFile
cp "$HERE/Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"

# the Java runtime the app starts (#388). PROVENANCE.txt goes beside the data,
# not inside runtime/: codesign treats that tree as code.
mkdir -p "$CONTENTS/runtime/Contents"
cp -R "$JAVA_RUNTIME/runtime" "$CONTENTS/runtime/Contents/Home"
cp "$JAVA_RUNTIME/PROVENANCE.txt" "$ENGINE/JAVA-RUNTIME-PROVENANCE.txt"

# Third-party notices, every component's license text and the GPL-3.0
# source offer (docs/license-audit.md): a pure function of licenses/,
# staged before codesign seals Resources.
python3 -I "$REPO/dev/deps/stage-licenses.py" "$CONTENTS/Resources/licenses" \
  || { echo "bundle.sh: license staging failed" >&2; exit 1; }

# copy one data file or directory into data/; print its bundle-relative path
stage() {
  cp -R "$1" "$ENGINE/data/"
  printf 'data/%s\n' "$(basename "$1")"
}
json_list() {   # the arguments as a JSON array of strings
  local out="" s
  for s in "$@"; do out+="${out:+, }\"${s//\"/\\\"}\""; done
  printf '[%s]' "$out"
}
staged_basemaps=() staged_elevations=()
for f in ${basemaps[@]+"${basemaps[@]}"}; do staged_basemaps+=("$(stage "$f")"); done
for f in ${elevations[@]+"${elevations[@]}"}; do staged_elevations+=("$(stage "$f")"); done

cat > "$ENGINE/launch.json" <<JSON
{
  "classpath": $(json_list java/classes "${jars[@]}"),
  "libs": ["../../Frameworks/libtakengine.dylib", "../../Frameworks/libtakenginejni.dylib"],
  "egl": "../../Frameworks/libEGL.dylib",
  "gles": "../../Frameworks/libGLESv2.dylib",
  "environment": {"GDAL_DATA": "\${ENGINE}/gdal", "PROJ_DATA": "\${ENGINE}/proj"},
  "jvmOptions": $(json_list "-Djava.library.path=\${ENGINE}/../../Frameworks" \
      "-Djava.awt.headless=true" "-XX:+UseZGC" "-XX:+ZGenerational" \
      "-Dmactak.gdal.data=\${ENGINE}/gdal" \
      "-Dorg.slf4j.simpleLogger.defaultLogLevel=${MACTAK_LOG_LEVEL:-warn}"),
  "basemaps": $(json_list ${staged_basemaps[@]+"${staged_basemaps[@]}"}),
  "elevations": $(json_list ${staged_elevations[@]+"${staged_elevations[@]}"})
}
JSON

codesign --force --sign - "$APP_OUT" >/dev/null 2>&1 \
  || { echo "bundle.sh: ad-hoc codesign failed" >&2; exit 1; }
python3 -I "$REPO/dev/deps/check-bundle.py" "$APP_OUT" \
  || { echo "bundle.sh: the bundle loads something from outside itself" >&2; exit 1; }
# no file in the app may name this checkout or home folder (#408)
leaks="$(grep -rlF -e "$REPO" -e "$HOME/" "$APP_OUT" || true)"
if [[ -n "$leaks" ]]; then
  echo "bundle.sh: these files contain a build path:" >&2
  while IFS= read -r f; do printf '  %s\n' "$f" >&2; done <<<"$leaks"
  exit 1
fi
python3 -I "$REPO/dev/deps/check-licenses.py" --bundle "$APP_OUT" \
  || { echo "bundle.sh: the bundle carries something the license inventory doesn't know" >&2; exit 1; }
echo "bundle.sh: $APP_OUT ($(du -sh "$APP_OUT" | cut -f1))"
