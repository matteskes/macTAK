# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libxml2

# commo's CoT parser. Legacy APIs on as Homebrew builds it (commo was linked
# against that ABI); iconv is the system one; everything macTAK doesn't need
# (Python, readline, ICU, modules, programs, tests, docs, HTTP) is off.
build_libxml2() {
  log "libxml2 $(pin libxml2 | cut -d' ' -f1): commo's CoT parser"
  local src
  src="$(fetch libxml2)"
  # the default XML catalog leads nowhere, not into dist (#408)
  cmake_build libxml2 "$src" \
    -DBUILD_SHARED_LIBS=ON \
    -DCMAKE_INSTALL_SYSCONFDIR="$(neutral libxml2)/etc" \
    -DLIBXML2_WITH_PYTHON=OFF \
    -DLIBXML2_WITH_READLINE=OFF \
    -DLIBXML2_WITH_ICU=OFF \
    -DLIBXML2_WITH_MODULES=OFF \
    -DLIBXML2_WITH_PROGRAMS=OFF \
    -DLIBXML2_WITH_TESTS=OFF \
    -DLIBXML2_WITH_DOCS=OFF \
    -DLIBXML2_WITH_HTTP=OFF \
    -DLIBXML2_WITH_LEGACY=ON \
    -DLIBXML2_WITH_ICONV=ON
}
