# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds assimp

# The engine's 3D model reader (ASSIMPSceneSpi). Only the importers ATAK 5.5
# feeds it (its model providers open OBJ, COLLADA/DAE, also inside KMZ, and
# PLY; issue #386), no exporters or tools, on macOS's zlib. Its KMZ/zip
# reader compiles assimp's own contrib/unzip, as Homebrew's build does:
# otherwise pkg-config finds our minizip and assimp's #include <unzip.h>
# misses its include/minizip/ directory.
build_assimp() {
  log "assimp $(pin assimp | cut -d' ' -f1): OBJ, COLLADA and PLY importers only"
  local src
  src="$(fetch assimp)"
  cmake_build assimp "$src" \
    -DASSIMP_BUILD_ALL_IMPORTERS_BY_DEFAULT=OFF \
    -DASSIMP_BUILD_OBJ_IMPORTER=ON \
    -DASSIMP_BUILD_COLLADA_IMPORTER=ON \
    -DASSIMP_BUILD_PLY_IMPORTER=ON \
    -DASSIMP_NO_EXPORT=ON \
    -DASSIMP_BUILD_TESTS=OFF \
    -DASSIMP_BUILD_ASSIMP_TOOLS=OFF \
    -DASSIMP_BUILD_SAMPLES=OFF \
    -DASSIMP_BUILD_ZLIB=OFF \
    -DASSIMP_BUILD_MINIZIP=ON \
    -DASSIMP_WARNINGS_AS_ERRORS=OFF \
    -DASSIMP_INSTALL_PDB=OFF \
    -DASSIMP_BUILD_DOCS=OFF
}
