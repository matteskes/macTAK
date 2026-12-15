# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds xz

# Only liblzma ships, which libtiff links for its LZMA codec. The xz tools are
# GPL, so none of them are built.
build_xz() {
  log "xz $(pin xz | cut -d' ' -f1): liblzma only, no GPL tools"
  local src
  src="$(fetch xz)"
  cmake_build xz "$src" \
    -DBUILD_SHARED_LIBS=ON \
    -DXZ_NLS=OFF \
    -DXZ_TOOL_XZ=OFF \
    -DXZ_TOOL_XZDEC=OFF \
    -DXZ_TOOL_LZMADEC=OFF \
    -DXZ_TOOL_LZMAINFO=OFF \
    -DXZ_TOOL_SCRIPTS=OFF \
    -DXZ_DOC=OFF \
    -DXZ_DOXYGEN=OFF
}