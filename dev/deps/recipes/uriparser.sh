# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds uriparser

# libKML's URI parser. The library only, as Homebrew builds it.
build_uriparser() {
  log "uriparser $(pin uriparser | cut -d' ' -f1): the library only"
  local src
  src="$(fetch uriparser)"
  cmake_build uriparser "$src" \
    -DURIPARSER_BUILD_TESTS=OFF \
    -DURIPARSER_BUILD_DOCS=OFF \
    -DURIPARSER_BUILD_TOOLS=OFF
}
