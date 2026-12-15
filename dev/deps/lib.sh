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

# rpath_ids DIR_GLOB...: after a libtool install, which records absolute
# install names, rewrite each regular dylib's install name to @rpath/<name>
rpath_ids() {
  local lib
  for lib in "$@"; do
    [[ -f "$lib" && ! -L "$lib" ]] || continue
    install_name_tool -id "@rpath/$(basename "$lib")" "$lib" 2>/dev/null
  done
}

SQLITE="$DIST"
CMAKE_COMMON=(
  -G Ninja
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="$DIST"
  -DCMAKE_INSTALL_NAME_DIR=@rpath
  -DCMAKE_INSTALL_RPATH=@loader_path
  -DCMAKE_OSX_ARCHITECTURES=arm64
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
