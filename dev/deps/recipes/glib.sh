# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds glib

# mdbtools' glib, and the glib.h that mdbtools.h includes. glib builds with
# meson, which is a build tool like cmake and ninja, not a shipped library.
# PKG_CONFIG_PATH holds only $DIST so glib finds our pcre2 and libintl and
# nothing from Homebrew; --wrap-mode=nofallback stops meson downloading its own
# copy of either. -Dnls=disabled only skips the translation catalogs (the app
# ships none): glib still links libintl.
build_glib() {
  log "glib $(pin glib | cut -d' ' -f1): on our pcre2 and libintl"
  local src
  src="$(fetch glib)"
  # gobject links macOS's own libffi, which has no pkg-config file; this one
  # points meson at the SDK's headers and /usr/lib/libffi.dylib
  local sdk_pc="$WORK/glib-sdk-pkgconfig"
  mkdir -p "$sdk_pc"
  cat > "$sdk_pc/libffi.pc" <<EOF
Name: libffi
Description: macOS's libffi
Version: 3.4
Libs: -lffi
Cflags: -I$(xcrun --show-sdk-path)/usr/include/ffi
EOF
  (
    export PKG_CONFIG_PATH="$DIST/lib/pkgconfig:$sdk_pc"
    export CPPFLAGS="$PREFIX_MAP -I$DIST/include"
    export LDFLAGS="-L$DIST/lib"
    meson setup "$WORK/glib-build" "$src" --prefix="$(neutral glib)" --libdir=lib \
      --buildtype=release -Ddefault_library=shared --wrap-mode=nofallback \
      -Dtests=false -Dinstalled_tests=false -Dintrospection=disabled -Dnls=disabled \
      -Dman-pages=disabled -Ddocumentation=false -Ddtrace=disabled -Dsystemtap=disabled \
      -Dsysprof=disabled -Dlibelf=disabled \
      > "$WORK/glib-setup.log" 2>&1 \
      || { tail -30 "$WORK/glib-setup.log" >&2; die "glib setup failed"; }
    meson compile -C "$WORK/glib-build" -j "$JOBS" > "$WORK/glib-build.log" 2>&1 \
      || { tail -30 "$WORK/glib-build.log" >&2; die "glib build failed"; }
    meson install -C "$WORK/glib-build" --destdir "$WORK/glib-stage" > "$WORK/glib-install.log" 2>&1 \
      || { tail -30 "$WORK/glib-install.log" >&2; die "glib install failed"; }
  )
  # configured on the neutral prefix, so glib's locale, charset-alias and
  # module folders lead nowhere (#408); moved into dist
  stage_into_dist glib "$WORK/glib-stage"
  # meson writes absolute install names; the globs cover every library glib
  # installs (girepository builds even with introspection off)
  rpath_ids "$DIST"/lib/lib{glib,gobject,gio,gmodule,gthread,girepository}-2.0*.dylib
}