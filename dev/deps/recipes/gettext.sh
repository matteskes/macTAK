# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds gettext

# glib's libintl, and only libintl: glib links it whether or not it builds
# translation catalogs, and macTAK ships no gettext tool. The owner chose
# gettext's libintl over glib's proxy-libintl stub (#386). NLS stays on here:
# with --disable-nls gettext builds libintl but does not install it. Homebrew's gettext
# formula builds the same runtime library, but it is a bottle; this is the
# pinned upstream source (issue #386).
build_gettext() {
  log "gettext $(pin gettext | cut -d' ' -f1): libintl only"
  local src
  src="$(fetch gettext)"
  (
    cd "$src/gettext-runtime" || exit
    ./configure --prefix="$(neutral gettext)" --disable-static --disable-java --disable-csharp \
      --disable-c++ --disable-libasprintf --with-included-libintl --without-libiconv-prefix \
      > "$WORK/gettext-configure.log" 2>&1 \
      || { tail -30 "$WORK/gettext-configure.log" >&2; die "gettext configure failed"; }
    # intl builds its own gnulib subset (intl/gnulib-lib); the top-level
    # gnulib-lib is for gettext's programs, which macTAK doesn't build
    make -C intl -j "$JOBS" > "$WORK/gettext-build.log" 2>&1 \
      || { tail -30 "$WORK/gettext-build.log" >&2; die "gettext build failed"; }
    make -C intl install DESTDIR="$WORK/gettext-stage" > /dev/null
  )
  # configured on the neutral prefix, so libintl's LOCALEDIR leads nowhere
  # (#408); moved into dist
  stage_into_dist gettext "$WORK/gettext-stage"
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/libintl*.dylib
  # NLS off would build libintl and then skip installing it: fail here, not
  # in glib's configure
  [[ -f "$DIST/lib/libintl.8.dylib" ]] || die "gettext installed no libintl.8.dylib"
}