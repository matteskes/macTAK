# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds mdbtools

# The MS Access reader (5.5's formats/msaccess), and only libmdb: no ODBC
# driver, no sqlmdb, no utilities and no man pages ship. libmdb needs glib, and
# mdbtools builds without it by falling back to a bundled fake glib, which is
# not the glib mdbtools.h includes; the owner ruled that out, so the recipe
# dies unless libmdb links dev/deps' glib (checked after the build).
build_mdbtools() {
  log "mdbtools $(pin mdbtools | cut -d' ' -f1): libmdb only, on our glib"
  local src
  src="$(fetch mdbtools)"
  (
    cd "$src" || exit
    # only $DIST, so glib comes from the recipe above and not from Homebrew
    export PKG_CONFIG_PATH="$DIST/lib/pkgconfig"
    ./configure --prefix="$DIST" --disable-static --disable-man \
      --with-bash-completion-dir=no \
      > "$WORK/mdbtools-configure.log" 2>&1 \
      || { tail -30 "$WORK/mdbtools-configure.log" >&2; die "mdbtools configure failed"; }
    make -C include > "$WORK/mdbtools-build.log" 2>&1 \
      || { tail -30 "$WORK/mdbtools-build.log" >&2; die "mdbtools build failed"; }
    make -C src/libmdb -j "$JOBS" >> "$WORK/mdbtools-build.log" 2>&1 \
      || { tail -30 "$WORK/mdbtools-build.log" >&2; die "mdbtools build failed"; }
    make -C include install > /dev/null
    make -C src/libmdb install > /dev/null
  )
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/libmdb*.dylib
  # and the proof: libmdb links our glib, not the fake one compiled into it
  grep '@rpath/libglib-2.0' <<<"$(otool -L "$DIST/lib/libmdb.dylib")" >/dev/null \
    || die "libmdb does not link dev/deps' glib"
}