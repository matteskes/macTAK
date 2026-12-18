# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh and the recipes in dev/deps/recipes/:
# shared helpers for the pinned source builds. Relies on HERE, LOCK, DIST,
# WORK, HB and JOBS being set by the caller before sourcing.

log() { printf '\n[deps] %s\n' "$*"; }
die() { printf '\n[deps] FATAL: %s\n' "$*" >&2; exit 1; }

# pin NAME -> "version sha256 url verify" from deps.lock
pin() {
  awk -v n="$1" '$1 == n { print $2, $3, $4, $5 }' "$LOCK"
}

# fetch NAME: download and verify the pinned tarball, extract it fresh;
# prints the source directory
fetch() {
  local name="$1" sha url verify tarball
  read -r _ sha url verify <<<"$(pin "$name")"
  [[ -n "$url" ]] || die "$name is not in $LOCK"
  case "$verify" in
    upstream|gpg|sha3|self) ;;
    *) die "$name: verify must be upstream, gpg, sha3 or self in $LOCK" ;;
  esac
  tarball="$WORK/$(basename "$url")"
  if [[ ! -f "$tarball" ]] || ! echo "$sha  $tarball" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors -o "$tarball.tmp" "$url" >&2
    echo "$sha  $tarball.tmp" | shasum -a 256 -c - >/dev/null \
      || { rm -f "$tarball.tmp"; die "sha256 mismatch for $(basename "$url")"; }
    mv "$tarball.tmp" "$tarball"
  fi
  rm -rf "$WORK/src/$name"
  mkdir -p "$WORK/src/$name"
  tar -xf "$tarball" -C "$WORK/src/$name" --strip-components 1
  echo "$WORK/src/$name"
}

# rpath_ids DIR_GLOB...: after a libtool or meson install, which records
# absolute install names, rewrite each regular dylib's install name to
# @rpath/<name>, and its references to sibling libraries installed under a
# neutral prefix (glib's to each other, #408) likewise
rpath_ids() {
  local lib dep
  for lib in "$@"; do
    [[ -f "$lib" && ! -L "$lib" ]] || continue
    install_name_tool -id "@rpath/$(basename "$lib")" "$lib" 2>/dev/null
    for dep in $(otool -L "$lib" | awk 'NR > 1 && $1 ~ "^/var/empty/mactak-" {print $1}'); do
      install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$lib"
    done
  done
}

# __FILE__ (asserts, log lines) is written relative to the build folder, not as
# this Mac's path (#408). CPPFLAGS carries it for configure and meson builds,
# CMAKE_COMMON for CMake builds; a recipe that sets CPPFLAGS keeps it first.
PREFIX_MAP="-ffile-prefix-map=$WORK=/mactak-deps"

# neutral NAME: the prefix a library's compiled-in default paths point at
# (#408), as openssl's do: /var/empty exists on every Mac, is root's, empty and
# read-only, so a default there finds nothing and no build folder ships
neutral() { echo "/var/empty/mactak-$1"; }

# undo_neutral NAME: point the build files a neutral-prefix install wrote
# (pkg-config, libtool, *-config scripts, CMake) at $DIST
undo_neutral() {
  local from f
  from="$(neutral "$1")"
  grep -rlIF -- "$from" "$DIST/lib/pkgconfig" "$DIST/bin" "$DIST/lib/cmake" "$DIST"/lib/*.la 2>/dev/null \
    | while read -r f; do
        [[ -L "$f" ]] || sed -i '' "s|$from|$DIST|g" "$f"
      done || true   # grep finding nothing (or no .la) is fine
}

# stage_into_dist NAME STAGE: move a DESTDIR=STAGE install of a build
# configured with prefix $(neutral NAME) into $DIST, then undo_neutral
stage_into_dist() {
  local root
  root="$2$(neutral "$1")"
  [[ -d "$root" ]] || die "$1 installed nothing under $root"
  ditto "$root" "$DIST"
  rm -rf "$2"
  undo_neutral "$1"
}

SQLITE="$DIST"
CMAKE_COMMON=(
  -G Ninja
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="$DIST"
  -DCMAKE_INSTALL_NAME_DIR=@rpath
  -DCMAKE_INSTALL_RPATH=@loader_path
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_C_FLAGS="$PREFIX_MAP"
  -DCMAKE_CXX_FLAGS="$PREFIX_MAP"
  -DCMAKE_PREFIX_PATH="$DIST;$HB"
  -DBUILD_TESTING=OFF
  # one sqlite for the whole process: this one (recipes/sqlite.sh), by full
  # path, as the engine links it (dev/g1/build-native.sh)
  -DSQLite3_INCLUDE_DIR="$SQLITE/include"
  -DSQLite3_LIBRARY="$SQLITE/lib/libsqlite3.dylib"
)

# cmake_build NAME SRC [CMAKE_ARGS...]: configure SRC into $WORK/NAME with
# CMAKE_COMMON and the extra arguments, build and install it, keeping the
# logs in $WORK/NAME-{configure,build}.log
cmake_build() {
  local name="$1" src="$2"
  shift 2
  cmake -S "$src" -B "$WORK/$name" "${CMAKE_COMMON[@]}" "$@" \
    > "$WORK/$name-configure.log" 2>&1 || { tail -30 "$WORK/$name-configure.log" >&2; die "$name configure failed"; }
  cmake --build "$WORK/$name" -j "$JOBS" > "$WORK/$name-build.log" 2>&1 \
    || { tail -30 "$WORK/$name-build.log" >&2; die "$name build failed"; }
  cmake --install "$WORK/$name" > /dev/null
}
