# Builds zlib's contrib/minizip against macOS's libz (dev/deps/recipes/minizip.sh).
# minizip's own CMakeLists wants zlib's CMake package, which macOS's libz
# lacks; with ZLIB_BUILD_MINIZIP set (as zlib's top-level CMakeLists does) it
# skips that and links the ZLIB::ZLIB target FindZLIB defines here.
cmake_minimum_required(VERSION 3.15...3.31)
project(mactak_minizip C)
find_package(ZLIB REQUIRED)
set(ZLIB_BUILD_MINIZIP ON)
set(ZLIB_MINIZIP_BUILD_SHARED ON)
set(ZLIB_MINIZIP_BUILD_STATIC OFF)
set(ZLIB_MINIZIP_BUILD_TESTING OFF)
set(ZLIB_MINIZIP_INSTALL ON)
# what zlib's CMakeLists would have set: libminizip.1.dylib, version zlib's
set(zlib_VERSION_MAJOR 1)
set(INSTALL_VERSION ${MINIZIP_ZLIB_VERSION})
add_subdirectory(${MINIZIP_SRC} minizip)
