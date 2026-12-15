# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libtiff

# PROJ's grid reader. GDAL's GTiff uses GDAL's own internal libtiff, so this is
# PROJ's alone. Every codec Homebrew's libtiff has, except the three it builds
# without: libdeflate, jbig and lerc, which it doesn't even look for. Each
# codec library is named by the variable libtiff's find modules read
# (cmake/Find*.cmake; JPEG through libjpeg-turbo's CMake package), so CMake
# can never pick a Homebrew copy.
build_libtiff() {
  log "libtiff $(pin libtiff | cut -d' ' -f1): PROJ's grid reader"
  local src
  src="$(fetch libtiff)"
  cmake_build libtiff "$src" \
    -Dtiff-tools=OFF \
    -Dtiff-tests=OFF \
    -Dtiff-contrib=OFF \
    -Dtiff-docs=OFF \
    -Dtiff-cxx=OFF \
    -Dtiff-opengl=OFF \
    -Djpeg=ON \
    -Dwebp=ON \
    -Dzstd=ON \
    -Dlzma=ON \
    -Dzlib=ON \
    -Dlibdeflate=OFF \
    -Djbig=OFF \
    -Dlerc=OFF \
    -Dlibjpeg-turbo_DIR="$DIST/lib/cmake/libjpeg-turbo" \
    -DLIBLZMA_INCLUDE_DIR="$DIST/include" \
    -DLIBLZMA_LIBRARY_RELEASE="$DIST/lib/liblzma.dylib" \
    -DWebP_INCLUDE_DIR="$DIST/include" \
    -DWebP_LIBRARY_RELEASE="$DIST/lib/libwebp.dylib" \
    -DZSTD_INCLUDE_DIR="$DIST/include" \
    -DZSTD_LIBRARY_RELEASE="$DIST/lib/libzstd.dylib" \
    -DCMAKE_DISABLE_FIND_PACKAGE_Deflate=ON \
    -DCMAKE_DISABLE_FIND_PACKAGE_LERC=ON
}