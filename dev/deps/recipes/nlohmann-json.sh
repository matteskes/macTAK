# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: unpacks nlohmann-json's headers for tinygltf

# Header only: nothing is built and no file ships as a library. tinygltf in
# the engine includes json.hpp (dev/g1/build-native.sh copies it from
# $DIST/include/nlohmann/json.hpp). fetch strips the tarball's top folder
# "json/", so the headers sit under $src/single_include/.
build_nlohmann_json() {
  log "nlohmann-json $(pin nlohmann-json | cut -d' ' -f1): headers for tinygltf (nothing built)"
  local src
  src="$(fetch nlohmann-json)"
  mkdir -p "$DIST/include/nlohmann"
  cp "$src/single_include/nlohmann/json.hpp" "$src/single_include/nlohmann/json_fwd.hpp" "$DIST/include/nlohmann/"
}
