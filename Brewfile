# The Homebrew packages macTAK builds and tests with, pinned in
# Brewfile.lock.json (issue #151). dev/deps/brew-pins.py fails a build when
# an installed version differs from its pin; `brew-pins.py --write` moves the
# pins on purpose (CONTRIBUTING.md, "Moving a Homebrew pin").
# supply-chain.yml checks this file equals the union of every workflow's
# `brew install` lines and that the lock matches what CI installs.

# --- loaded at run time: none. dev/deps/build-deps.sh builds every library
# app/bundle.sh ships from pinned upstream source (issue #386), and
# dev/deps/check-provenance.py fails a bundle that ships anything else.

# --- build and test only
brew "cmake"
brew "ninja"
brew "meson"             # dev/deps: glib's build
brew "pkgconf"           # dev/deps, fetch-curl.sh, fetch-ngtcp2.sh
brew "autoconf"          # dev/jdk/build-runtime.sh: OpenJDK's configure (#388)
brew "swig"              # GDAL's Java bindings (dev/g2/fetch-gdal-java.sh)
brew "googletest"        # the engine's GTest canary and dev/g1/jni-tests
brew "openssl@3"         # its CLI makes the TLS tests' throwaway PKI; nothing links it
brew "gdal"              # the network tests' control ogrinfo and the fixture
                         # scripts' tools; not linked (dev/deps builds the engine's)
