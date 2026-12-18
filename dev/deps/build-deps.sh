#!/usr/bin/env bash
#
# Build macTAK's own native libraries from the pinned tarballs in
# dev/deps/deps.lock into dev/deps/dist (bin, include, lib, share): OpenSSL 3,
# libxml2, abseil, protobuf (with protoc) and nlohmann-json's header, then
# gettext (libintl), pcre2, glib, mdbtools (libmdb), minizip, uriparser,
# freexl, libKML, assimp, zstd, liblzma (xz), libjpeg-turbo, libwebp,
# libtiff, OpenJPEG, PROJ, GDAL and libspatialite (issue #386).
#
# Why not Homebrew's bottles: Homebrew's GDAL links OpenSSL 4 directly and
# through libpq, thrift and its curl, and pulls in ~85 packages (PDF, NetCDF,
# HDF5, Arrow, PostgreSQL, ...) for formats macTAK refuses to open. Here,
# GDAL and the other libraries have no curl and no TLS, and only the drivers
# macTAK allows (dev/g1/jni-extra/mactak_gdal.cpp's allowlist): the OpenSSL 3
# built here is the process's one TLS stack, linked only by commo, its static
# curl and ngtcp2, and a GDAL bump is a deliberate edit to deps.lock.
#
# None of the runtime libraries come from Homebrew any more: sqlite, geos,
# librttopo, glib, mdbtools, gettext, pcre2, openssl, libxml2, abseil,
# protobuf and nlohmann-json are built here too. Homebrew provides only the
# build tools cmake, ninja, meson and pkgconf.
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
export CPPFLAGS="$PREFIX_MAP"

BREW_NEEDS=(cmake ninja meson pkgconf)
# the Homebrew libraries these link, at the versions Brewfile.lock.json pins
# (#151): a cached dist is only as good as the libraries it was built against
python3 -I "$HERE/brew-pins.py" "${BREW_NEEDS[@]}" || die "Homebrew drifted from Brewfile.lock.json (above)"

# the pins, the scripts and the Homebrew versions the result links (a moved
# Homebrew pin rebuilds against the new library, as CI's cache key does)
# The SDK version is in the stamp: a dist built on a newer SDK can call
# APIs an older macOS lacks (glib's pipe2 from the 27 SDK on macOS 26).
stamp() { { cat "$LOCK" "${BASH_SOURCE[0]}" "$HERE/lib.sh" "$HERE"/recipes/*.sh "$HERE/../../Brewfile.lock.json"; xcrun --show-sdk-version; } | shasum -a 256 | cut -d' ' -f1; }
if [[ "${1:-}" != "--force" && -f "$DIST/BUILD-STAMP" && "$(cat "$DIST/BUILD-STAMP")" == "$(stamp)" ]]; then
  log "dist is current ($DIST); --force rebuilds"
  exit 0
fi

for f in "${BREW_NEEDS[@]}"; do
  brew list --versions "$f" >/dev/null 2>&1 || die "brew formula missing: $f (brew bundle, see Brewfile)"
done

# a clean build every time: Ninja would reuse objects from the last pin
rm -rf "$DIST" "$WORK/libxml2" "$WORK/abseil" "$WORK/protobuf" "$WORK/glib-build" "$WORK/sqlite" "$WORK/geos" "$WORK/librttopo" \
  "$WORK/proj" "$WORK/gdal" "$WORK/minizip" "$WORK/uriparser" "$WORK/libkml" "$WORK/assimp" \
  "$WORK/zstd" "$WORK/xz" "$WORK/libjpeg-turbo" "$WORK/libwebp" "$WORK/libtiff" "$WORK/openjpeg"
mkdir -p "$WORK" "$DIST"

# the libraries to build, in dependency order
RECIPES=(openssl libxml2 abseil protobuf nlohmann-json gettext pcre2 glib mdbtools minizip uriparser freexl boost-headers libkml assimp zstd xz libjpeg-turbo libwebp libtiff openjpeg sqlite geos librttopo proj gdal libspatialite)
for r in "${RECIPES[@]}"; do "build_${r//-/_}"; done

# --- checks -----------------------------------------------------------------
log "checking install names and links"
bad=0
# nothing may link a Homebrew copy of a library dist builds itself or curl;
# libssl and libcrypto are checked separately below, only OpenSSL's own files
# may link them
forbidden='opt/(gettext|glib|pcre2|mdbtools|sqlite|geos|librttopo|zstd|xz|jpeg-turbo|webp|libtiff|openjpeg|proj|gdal|libspatialite|curl|openssl|gnutls|libpq|libxml2|abseil|protobuf|nlohmann-json)/|libcurl'
tls='@rpath/lib(ssl|crypto)'
for lib in "$DIST"/lib/*.dylib "$DIST"/lib/ossl-modules/*.dylib; do
  [[ -L "$lib" ]] && continue
  # OpenSSL's provider modules are loadable bundles: no install name
  if [[ "$lib" != "$DIST"/lib/ossl-modules/* ]]; then
    id="$(otool -D "$lib" | awk 'NR == 2')"
    [[ "$id" == @rpath/* ]] || { echo "  $lib: install name $id, want @rpath/..." >&2; bad=1; }
  fi
  links="$(otool -L "$lib" | tail -n +2)"
  if grep -E "$forbidden" <<<"$links" >/dev/null; then
    echo "  $lib links a forbidden library:" >&2
    grep -E "$forbidden" <<<"$links" >&2
    bad=1
  fi
  # only libssl and libcrypto (and legacy.dylib, which needs libcrypto) may
  # link a TLS library; GDAL and the rest must stay TLS-free
  if grep -E "$tls" <<<"$links" >/dev/null; then
    case "$(basename "$lib")" in
      libssl.*|libcrypto.*|legacy.dylib) ;;
      *)
        echo "  $lib links a forbidden library:" >&2
        grep -E "$tls" <<<"$links" >&2
        bad=1
        ;;
    esac
  fi
done
(( bad == 0 )) || die "dist failed its link checks"

# no library may carry this checkout's paths (#408): the build folder's
# compiled-in defaults and source paths would ship in every bundle
log "checking dist's libraries for build paths"
for lib in "$DIST"/lib/*.dylib "$DIST"/lib/ossl-modules/*.dylib; do
  [[ -L "$lib" ]] && continue
  # strings | grep -q would SIGPIPE under pipefail (check-pipefail-grep):
  # capture, then grep what the capture holds
  strs="$(strings -a "$lib")"
  if grep -qF -- "$HERE" <<<"$strs"; then
    echo "  $lib contains a build path:" >&2
    grep -F -- "$HERE" <<<"$strs" | head -3 >&2
    bad=1
  fi
done
(( bad == 0 )) || die "dist's libraries contain build paths (above)"

{
  echo "macTAK native deps, built $(date -u +%Y-%m-%dT%H:%M:%SZ) by dev/deps/build-deps.sh"
  grep -vE '^\s*(#|$)' "$LOCK"
  echo "macOS deployment target: $MACOSX_DEPLOYMENT_TARGET"
} > "$DIST/PROVENANCE.txt"
stamp > "$DIST/BUILD-STAMP"
log "OK: ${RECIPES[*]} in $DIST"
