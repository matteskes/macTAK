#!/usr/bin/env bash
#
# Build the Java runtime MacTAK.app ships (issue #388): OpenJDK 21 from the
# tag archive pinned in dev/deps/deps.lock, built from source like every
# other bundled library (#386), then trimmed with jlink to the modules the
# engine loads. The output is dev/jdk/runtime-dist: runtime/, the jlink
# image MacTAK.app bundles, with PROVENANCE.txt and BUILD-STAMP beside it.
#
# Why from source: the runtime ships inside the app, so the pin is the tag
# archive itself and its sha256 is one we computed (the archive has no
# published checksum: verify self); a JDK bump is a deliberate edit to
# deps.lock, like every other pin.
#
# Needs: a JDK 21 to build with (dev/jdk.sh finds it), Homebrew autoconf and
# Xcode's Metal Toolchain (xcodebuild -downloadComponent MetalToolchain).
# The trimmed runtime must link nothing outside /usr/lib, /System and
# @rpath, and need at most macOS 27.0.
#
# Skips the build when runtime-dist/BUILD-STAMP matches the hash of the
# openjdk pin, this script and xcodebuild -version; --force rebuilds.
# MACTAK_JDK_WORK and MACTAK_JDK_DIST move the scratch and output dirs.
# Usage: dev/jdk/build-runtime.sh [--force]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/jdk
ROOT="$(cd "$HERE/../.." && pwd)"
LOCK="$ROOT/dev/deps/deps.lock"
WORK="${MACTAK_JDK_WORK:-$HERE/build}"
DIST="${MACTAK_JDK_DIST:-$HERE/runtime-dist}"
# lib.sh expands HB and JOBS while it is sourced (the recipes read them too)
# shellcheck disable=SC2034
HB="$(brew --prefix)"
# shellcheck disable=SC2034
JOBS="$(sysctl -n hw.ncpu)"

# shellcheck source=SCRIPTDIR/../deps/lib.sh
source "$ROOT/dev/deps/lib.sh"
# shellcheck source=SCRIPTDIR/../jdk.sh
source "$ROOT/dev/jdk.sh"
# lib.sh's log and die say [deps]; this build is the jdk one
log() { printf '\n[jdk] %s\n' "$*"; }
die() { printf '\n[jdk] FATAL: %s\n' "$*" >&2; exit 1; }

# jdeps' --print-module-deps over the engine's jars, plus the modules the
# engine loads by reflection: logging, sql, EC crypto for TLS, charsets and
# zipfs
MODULES="java.base,java.compiler,java.desktop,java.instrument,java.logging,java.management,java.naming,java.scripting,java.security.jgss,java.sql,jdk.crypto.ec,jdk.charsets,jdk.httpserver,jdk.unsupported,jdk.zipfs"
readonly MODULES

# the openjdk pin, this script and the Xcode that built the runtime
stamp() {
  { grep '^openjdk ' "$LOCK"; cat "${BASH_SOURCE[0]}"; xcodebuild -version; } |
    shasum -a 256 | cut -d' ' -f1
}
if [[ "${1:-}" != "--force" && -f "$DIST/BUILD-STAMP" && "$(cat "$DIST/BUILD-STAMP")" == "$(stamp)" ]]; then
  log "up to date: $DIST/runtime"
  exit 0
fi

command -v autoconf >/dev/null 2>&1 || die "needs Homebrew autoconf (brew install autoconf)"
xcrun metal --version >/dev/null 2>&1 ||
  die "needs Xcode's Metal Toolchain (xcodebuild -downloadComponent MetalToolchain)"
BOOT="$(mactak_jdk_home 21)" || die "needs a JDK 21 to build with (dev/jdk.sh)"

log "fetching the pinned OpenJDK source"
mkdir -p "$WORK"
SRC="$(fetch openjdk)"

# No MACOSX_DEPLOYMENT_TARGET: OpenJDK sets its own -mmacosx-version-min,
# 11.0 on arm64, below macTAK's 27.0 floor, so the runtime runs on every
# macOS macTAK supports.
log "configuring (log: $WORK/configure.log)"
if ! (cd "$SRC" && bash configure \
  --with-boot-jdk="$BOOT" \
  --with-debug-level=release \
  --with-native-debug-symbols=none \
  --disable-warnings-as-errors \
  --with-vendor-name=macTAK \
  --with-version-opt= \
  --without-version-pre \
  --with-conf-name=mactak) >"$WORK/configure.log" 2>&1; then
  tail -40 "$WORK/configure.log"
  die "configure failed (see $WORK/configure.log)"
fi

log "building the images (log: $WORK/make.log)"
if ! (cd "$SRC" && make CONF=mactak images) >"$WORK/make.log" 2>&1; then
  tail -40 "$WORK/make.log"
  die "make failed (see $WORK/make.log)"
fi

JDK="$SRC/build/mactak/images/jdk"
[[ -x "$JDK/bin/jlink" ]] || die "the build produced no jdk image at $JDK"
log "trimming with jlink"
rm -rf "$DIST"
mkdir -p "$DIST"
# jlink's release file keeps only JAVA_VERSION and MODULES; the app accepts only a home
# whose release file says OS_ARCH="aarch64" (jni_boot.c), so the keys the full image has are added back.
"$JDK/bin/jlink" --add-modules "$MODULES" --strip-debug --no-header-files --no-man-pages \
  --release-info 'add:IMPLEMENTOR="macTAK":OS_ARCH="aarch64":OS_NAME="Darwin"' \
  --output "$DIST/runtime"

# the runtime is the pinned version, its release file says OS_ARCH="aarch64",
# it carries both JVM libraries, has every module we asked for, and links
# nothing outside the system
read -r version _ <<<"$(pin openjdk)"
if ! runtime_version="$("$DIST/runtime/bin/java" -version 2>&1)"; then
  die "the trimmed runtime's java will not run: $runtime_version"
fi
grep -qF "version \"$version\"" <<<"$runtime_version" ||
  die "the trimmed runtime is not OpenJDK $version"
grep -qxF 'OS_ARCH="aarch64"' "$DIST/runtime/release" ||
  die "the runtime's release file doesn't say OS_ARCH=\"aarch64\": the app would reject it"
for lib in lib/libjli.dylib lib/server/libjvm.dylib; do
  [[ -f "$DIST/runtime/$lib" ]] || die "the trimmed runtime is missing $lib"
done
IFS=, read -r -a wanted <<<"$MODULES"
listed_modules="$("$DIST/runtime/bin/java" --list-modules | sed 's/@.*//')" ||
  die "java --list-modules failed"
for m in "${wanted[@]}"; do
  grep -qx "$m" <<<"$listed_modules" ||
    die "the trimmed runtime is missing module $m"
done

floor=27.0
while IFS= read -r f; do
  kind="$(file -b "$f")"
  [[ "$kind" == *Mach-O* ]] || continue
  bad_links="$(otool -L "$f" | tail -n +2 | awk '{print $1}' |
    grep -v -e '^/usr/lib/' -e '^/System/' -e '^@rpath/' || true)"
  [[ -z "$bad_links" ]] ||
    die "$f links outside /usr/lib, /System and @rpath: $bad_links"
  # the first minos line; awk reads all of otool's output so it is never
  # killed by a closed pipe
  minos="$(otool -l "$f" | awk '$1 == "minos" {print $2}')"
  minos="${minos%%$'\n'*}"
  if [[ -n "$minos" && "$minos" != "$(printf '%s\n%s\n' "$minos" "$floor" | sort -V | head -1)" ]]; then
    die "$f needs macOS $minos, above macTAK's floor of $floor"
  fi
done < <(find "$DIST/runtime" -type f)

{
  printf 'macTAK Java runtime, built %s by dev/jdk/build-runtime.sh\n' "$(date -u +%Y-%m-%d)"
  grep '^openjdk ' "$LOCK"
  printf 'modules: %s\n' "$MODULES"
  "$BOOT/bin/java" -version 2>&1 | sed -n 1p
} >"$DIST/PROVENANCE.txt"
stamp >"$DIST/BUILD-STAMP"
log "OK: $DIST/runtime ($(du -sh "$DIST/runtime" | cut -f1))"