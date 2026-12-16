#!/usr/bin/env bash
#
# Build macTAK's own native libraries from the pinned tarballs in
# dev/deps/deps.lock into dev/deps/dist (bin, include, lib, share): gettext
# (libintl), pcre2, glib, mdbtools (libmdb), minizip, uriparser, freexl,
# libKML, assimp, zstd, liblzma (xz), libjpeg-turbo, libwebp, libtiff,
# OpenJPEG, PROJ, GDAL and libspatialite. Issue #386 moves the rest of the
# app's libraries off Homebrew the same way.
#
# Why not Homebrew's bottles: Homebrew's GDAL links OpenSSL 4 directly and
# through libpq, thrift and its curl, and pulls in ~85 packages (PDF, NetCDF,
# HDF5, Arrow, PostgreSQL, ...) for formats macTAK refuses to open. This build
# has no curl and no TLS at all, and only the drivers macTAK allows
# (dev/g1/jni-extra/mactak_gdal.cpp's allowlist), so the process keeps one TLS
# stack, OpenSSL 3, and a GDAL bump is a deliberate edit to deps.lock.
#
# None of the runtime libraries come from Homebrew any more: sqlite, geos,
# librttopo, glib, mdbtools, gettext and pcre2 are built here too. Homebrew
# provides only the build tools cmake, ninja, meson and pkgconf.
# GDAL builds its own internal libtiff, libgeotiff, libjpeg, libpng, giflib
# and json-c, with renamed symbols: Homebrew's libgeotiff links Homebrew's
# PROJ, which would put two PROJs in the process.
#
# Every library's install name is @rpath/<name>, with @loader_path as its
# rpath, so the set can be staged next to the engine.
#
# Skips the build when dist/BUILD-STAMP matches the hash of deps.lock, this
# script, lib.sh, every recipe and Brewfile.lock.json (CI caches dist on the
# same key); --force rebuilds.
#
# Needs: Homebrew cmake ninja meson pkgconf; curl and shasum.
# Usage: dev/deps/build-deps.sh [--force]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/deps
LOCK="$HERE/deps.lock"
DIST="${MACTAK_DEPS_DIST:-$HERE/dist}"
WORK="$HERE/build"
# shellcheck disable=SC2034  # HB and JOBS are read by the recipes
HB="$(brew --prefix)"
# shellcheck disable=SC2034
JOBS="$(sysctl -n hw.ncpu)"
export MACOSX_DEPLOYMENT_TARGET=27.0

# shellcheck source=SCRIPTDIR/lib.sh
source "$HERE/lib.sh"
for r in "$HERE"/recipes/*.sh; do
  # shellcheck source=/dev/null
  source "$r"
done

BREW_NEEDS=(cmake ninja meson pkgconf)
# the Homebrew libraries these link, at the versions Brewfile.lock.json pins
# (#151): a cached dist is only as good as the libraries it was built against
python3 -I "$HERE/brew-pins.py" "${BREW_NEEDS[@]}" || die "Homebrew drifted from Brewfile.lock.json (above)"

# the pins, the scripts and the Homebrew versions the result links (a moved
# Homebrew pin rebuilds against the new library, as CI's cache key does)
stamp() { cat "$LOCK" "${BASH_SOURCE[0]}" "$HERE/lib.sh" "$HERE"/recipes/*.sh "$HERE/../../Brewfile.lock.json" | shasum -a 256 | cut -d' ' -f1; }
if [[ "${1:-}" != "--force" && -f "$DIST/BUILD-STAMP" && "$(cat "$DIST/BUILD-STAMP")" == "$(stamp)" ]]; then
  log "dist is current ($DIST); --force rebuilds"
  exit 0
fi

for f in "${BREW_NEEDS[@]}"; do
  brew list --versions "$f" >/dev/null 2>&1 || die "brew formula missing: $f (brew bundle, see Brewfile)"
done

# a clean build every time: Ninja would reuse objects from the last pin
rm -rf "$DIST" "$WORK/glib-build" "$WORK/sqlite" "$WORK/geos" "$WORK/librttopo" \
  "$WORK/proj" "$WORK/gdal" "$WORK/minizip" "$WORK/uriparser" "$WORK/libkml" "$WORK/assimp" \
  "$WORK/zstd" "$WORK/xz" "$WORK/libjpeg-turbo" "$WORK/libwebp" "$WORK/libtiff" "$WORK/openjpeg"
mkdir -p "$WORK" "$DIST"

# the libraries to build, in dependency order
RECIPES=(gettext pcre2 glib mdbtools minizip uriparser freexl boost-headers libkml assimp zstd xz libjpeg-turbo libwebp libtiff openjpeg sqlite geos librttopo proj gdal libspatialite)
for r in "${RECIPES[@]}"; do "build_${r//-/_}"; done

# --- checks -----------------------------------------------------------------
log "checking install names and links"
bad=0
for lib in "$DIST"/lib/*.dylib; do
  [[ -L "$lib" ]] && continue
  id="$(otool -D "$lib" | awk 'NR == 2')"
  [[ "$id" == @rpath/* ]] || { echo "  $lib: install name $id, want @rpath/..." >&2; bad=1; }
  # nothing may link a Homebrew copy of a library dist builds itself, curl or a
  # TLS library
  links="$(otool -L "$lib" | tail -n +2)"
  if grep -E 'opt/(gettext|glib|pcre2|mdbtools|sqlite|geos|librttopo|zstd|xz|jpeg-turbo|webp|libtiff|openjpeg|proj|gdal|libspatialite|curl|openssl|gnutls|libpq)/|libcurl|libssl|libcrypto' <<<"$links" >/dev/null; then
    echo "  $lib links a forbidden library:" >&2
    grep -E 'opt/(gettext|glib|pcre2|mdbtools|sqlite|geos|librttopo|zstd|xz|jpeg-turbo|webp|libtiff|openjpeg|proj|gdal|libspatialite|curl|openssl|gnutls|libpq)/|libcurl|libssl|libcrypto' <<<"$links" >&2
    bad=1
  fi
done
(( bad == 0 )) || die "dist failed its link checks"

{
  echo "macTAK native deps, built $(date -u +%Y-%m-%dT%H:%M:%SZ) by dev/deps/build-deps.sh"
  grep -vE '^\s*(#|$)' "$LOCK"
  echo "macOS deployment target: $MACOSX_DEPLOYMENT_TARGET"
} > "$DIST/PROVENANCE.txt"
stamp > "$DIST/BUILD-STAMP"
log "OK: ${RECIPES[*]} in $DIST"
