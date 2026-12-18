# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds freexl

# libspatialite's Excel reader, on our minizip (its .xlsx path).
build_freexl() {
  log "freexl $(pin freexl | cut -d' ' -f1): on our minizip"
  local src
  src="$(fetch freexl)"
  (
    cd "$src" || exit
    export PKG_CONFIG_PATH="$DIST/lib/pkgconfig"
    export CPPFLAGS="$PREFIX_MAP -I$DIST/include"
    export LDFLAGS="-L$DIST/lib -Wl,-rpath,@loader_path"
    ./configure --prefix="$DIST" --disable-static --disable-silent-rules \
      > "$WORK/freexl-configure.log" 2>&1 || { tail -30 "$WORK/freexl-configure.log" >&2; die "freexl configure failed"; }
    make -j "$JOBS" > "$WORK/freexl-build.log" 2>&1 \
      || { tail -30 "$WORK/freexl-build.log" >&2; die "freexl build failed"; }
    make install > /dev/null
  )
  rpath_ids "$DIST"/lib/libfreexl*.dylib
}
