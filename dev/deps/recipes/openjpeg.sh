# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds OpenJPEG

# GDAL's JP2OpenJPEG driver. No codec tools, so it needs no png, tiff or lcms2.
build_openjpeg() {
  log "openjpeg $(pin openjpeg | cut -d' ' -f1): the library for GDAL's JP2OpenJPEG"
  local src
  src="$(fetch openjpeg)"
  cmake_build openjpeg "$src" \
    -DBUILD_SHARED_LIBS=ON \
    -DBUILD_STATIC_LIBS=OFF \
    -DBUILD_CODEC=OFF \
    -DBUILD_DOC=OFF \
    -DBUILD_JAVA=OFF \
    -DBUILD_JPIP=OFF \
    -DBUILD_VIEWER=OFF \
    -DBUILD_THIRDPARTY=OFF
}