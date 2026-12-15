# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libjpeg-turbo

# libjpeg.8, the jpeg8 ABI as Homebrew ships it, for libtiff's JPEG codec.
# The library only: no tools, no tests, no docs.
build_libjpeg_turbo() {
  log "libjpeg-turbo $(pin libjpeg-turbo | cut -d' ' -f1): libjpeg.8 for libtiff"
  local src
  src="$(fetch libjpeg-turbo)"
  cmake_build libjpeg-turbo "$src" \
    -DWITH_JPEG8=ON \
    -DENABLE_SHARED=ON \
    -DENABLE_STATIC=OFF \
    -DWITH_TURBOJPEG=OFF \
    -DWITH_TOOLS=OFF \
    -DWITH_TESTS=OFF \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_INSTALL_DOCDIR="$WORK/libjpeg-turbo-doc" \
    -DCMAKE_INSTALL_MANDIR="$WORK/libjpeg-turbo-man"
}