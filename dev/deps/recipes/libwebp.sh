# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libwebp

# libwebp and its libsharpyuv, for libtiff's WebP codec. No encoders, decoders
# or muxers as programs, and libtiff is not linked even if it is installed.
build_libwebp() {
  log "libwebp $(pin libwebp | cut -d' ' -f1): libwebp and libsharpyuv for libtiff"
  local src
  src="$(fetch libwebp)"
  cmake_build libwebp "$src" \
    -DBUILD_SHARED_LIBS=ON \
    -DWEBP_BUILD_ANIM_UTILS=OFF \
    -DWEBP_BUILD_CWEBP=OFF \
    -DWEBP_BUILD_DWEBP=OFF \
    -DWEBP_BUILD_GIF2WEBP=OFF \
    -DWEBP_BUILD_IMG2WEBP=OFF \
    -DWEBP_BUILD_VWEBP=OFF \
    -DWEBP_BUILD_WEBPINFO=OFF \
    -DWEBP_BUILD_WEBPMUX=OFF \
    -DWEBP_BUILD_EXTRAS=OFF \
    -DWEBP_BUILD_LIBWEBPMUX=OFF \
    -DCMAKE_DISABLE_FIND_PACKAGE_TIFF=ON
}