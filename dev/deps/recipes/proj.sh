# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds PROJ

build_proj() {
  log "PROJ $(pin proj | cut -d' ' -f1): no curl, no network grids"
  src="$(fetch proj)"
  cmake -S "$src" -B "$WORK/proj" "${CMAKE_COMMON[@]}" \
    -DENABLE_CURL=OFF \
    -DEMBED_PROJ_DATA_PATH=OFF \
    -DENABLE_TIFF=ON \
    -DTIFF_INCLUDE_DIR="$DIST/include" \
    -DTIFF_LIBRARY="$DIST/lib/libtiff.dylib" \
    -DBUILD_APPS=OFF \
    -DEXE_SQLITE3="$SQLITE/bin/sqlite3" \
    > "$WORK/proj-configure.log" 2>&1 || { tail -30 "$WORK/proj-configure.log" >&2; die "PROJ configure failed"; }
  cmake --build "$WORK/proj" -j "$JOBS" > "$WORK/proj-build.log" 2>&1 \
    || { tail -30 "$WORK/proj-build.log" >&2; die "PROJ build failed"; }
  cmake --install "$WORK/proj" > /dev/null
}
