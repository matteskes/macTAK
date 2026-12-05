#!/usr/bin/env bash
#
# The GeoPackage gate (G4.2b; dev/g4/NOTES.md §G4.2, b): 5.5's
# GeoPackageImporter, ported to the engine (mactak.render.GeoPackages). Each
# file is its own layer under "Geopackage", drawn in the engine's default
# style (a white 2-pixel stroke), and the imports are kept in
# Databases/GeoPackageImports.sqlite. One diagonal line,
# geopackage-line.geojson as a GeoPackage, must:
#
#   overlays    draw from overlays/ at start-up            (loadOverlays)
#   import      draw once imported at run time: SUCCESS     (importData)
#   relaunch    draw again in a fresh process               (loadImports)
#   duplicate   be ignored when imported again: IGNORE
#   hide        leave the map when its layer is hidden      (HIDE_FILE, the eye)
#   delete      leave the map when deleted, and not come back on a relaunch
#
# and, as in 5.5, a table whose name needs quoting ("geopackage-line") fails
# to import: estimateDisplayThreshold puts the name in its SQL unquoted.
# Each check must fail when there is nothing to see: with nothing imported,
# and after the delete.
#
# The line isn't horizontal on purpose: 5.5 shows a layer only below a
# resolution worked out from its extent, and a flat line's extent has no
# height, which puts that at zoom 17 (about 1.2 m a pixel). The flat leg
# says a line of constant latitude must draw anyway, with
# dev/g1/patches/geopackage-flat-extent-lod.patch making the degenerate
# axis abstain from that maths.
#
# usage: geopackage.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java)
#        and ogr2ogr
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
FIX="$ROOT/dev/g4/fixtures"
OUT="${1:-$ROOT/dev/g2/build/geopackage}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/geopackage.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

AT="37.795,-122.445"
# the line's points at -122.446 and -122.444
RUN="37.79483,-122.44600,37.79517,-122.44400"
WHITE="$RUN,ffffff,30,100,96"
NONE="$RUN,ffffff,0,0,96"
# the flat leg's line: same points, one latitude, so the check runs level
FLAT="37.79500,-122.44600,37.79500,-122.44400,ffffff,30,100,96"

render() { bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at "$AT" --res 2 "$@" > "$LOG" 2>&1; }
show() { grep -E '^render-smoke: (GeoPackage|geopackage|overlays removed|expect|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

SRC="$WORK/src"
mkdir -p "$SRC"
ogr2ogr -f GPKG -nln geopackage_line "$SRC/line.gpkg" "$FIX/geopackage-line.geojson"
ogr2ogr -f GPKG -nln geopackage-line "$SRC/quoted.gpkg" "$FIX/geopackage-line.geojson"

# a flat line: 5.5's density estimate divides by the extent's height, so a
# line of constant latitude put its threshold at zoom 17 and hid at every
# zoom the engine draws (dev/g1/patches/geopackage-flat-extent-lod.patch)
cat > "$SRC/flat.geojson" <<'JSON'
{"type": "FeatureCollection",
 "features": [{"type": "Feature",
               "properties": {"name": "G4.2b flat line"},
               "geometry": {"type": "LineString", "coordinates": [[-122.4462, 37.7950], [-122.4438, 37.7950]]}}]}
JSON
ogr2ogr -f GPKG -nln geopackage_flat "$SRC/flat.gpkg" "$SRC/flat.geojson"

status=0
# leg NAME WANT ATAK-DIR ARGS... : render with --atak-dir ATAK-DIR; WANT 0
# must pass, 1 must fail
leg() {
  local name="$1" want="$2" dir="$3" rc
  shift 3
  set +e
  render --atak-dir "$dir" --out "$OUT/$name.png" "$@"
  rc=$?
  set -e
  cp "$LOG" "$OUT/$name.log"   # the whole render log, kept with the leg's image
  echo "  $name (exit $rc)"
  show
  if [[ "$want" -eq 0 && "$rc" -ne 0 ]]; then
    echo "[geopackage] FAIL: $name exited $rc" >&2
    tail -30 "$LOG" | sed 's/^/    | /' >&2
    status=1
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    echo "[geopackage] FAIL: $name passed, but its check has nothing to see" >&2
    status=1
  fi
}

# says LEG TEXT: the last leg's log holds TEXT
says() {
  if ! grep -qF "$2" "$LOG"; then
    echo "[geopackage] FAIL: $1 didn't say \"$2\"" >&2
    status=1
  fi
}

# overlays/: opened at start-up, not catalogued
mkdir -p "$WORK/scan/overlays"
cp "$SRC/line.gpkg" "$WORK/scan/overlays/"
leg overlays 0 "$WORK/scan" --expect-run "$WHITE"

# imported at run time (the resolver sorts it to the ATAK directory's root)
A="$WORK/atak"
mkdir -p "$A"
cp "$SRC/line.gpkg" "$A/line.gpkg"
leg import 0 "$A" --import-geopackage "$A/line.gpkg" --expect-run "$WHITE"
says import "geopackage line.gpkg SUCCESS"
if [[ ! -s "$A/Databases/GeoPackageImports.sqlite" ]]; then
  echo "[geopackage] FAIL: no import catalog at Databases/GeoPackageImports.sqlite" >&2
  status=1
fi

# a fresh process draws it from the catalog, and a second import is ignored
leg relaunch 0 "$A" --expect-run "$WHITE"
says relaunch "GeoPackage rows line.gpkg: geopackage_line shown"
leg duplicate 0 "$A" --import-geopackage "$A/line.gpkg" --expect-run "$WHITE"
says duplicate "geopackage line.gpkg IGNORE"

# the eye: hidden, it leaves the map
leg hide 0 "$A" --expect-run "$WHITE" --hide-geopackage "$A/line.gpkg" --expect-hidden-overlay-run "$NONE"

# deleted, it leaves the map and the catalog: the next launch has nothing
leg delete 0 "$A" --expect-run "$WHITE" --delete-geopackage "$A/line.gpkg" --expect-removed-run "$NONE"
leg after-delete 1 "$A" --settle 1500 --expect-run "$WHITE"

# the flat line: added to overlays/ of a fresh directory, it draws at the
# test camera — 5.5's threshold from a zero-height extent hid it at every
# zoom, which is what the LOD patch is for
mkdir -p "$WORK/flat/overlays"
cp "$SRC/flat.gpkg" "$WORK/flat/overlays/"
leg flat 0 "$WORK/flat" --expect-run "$FLAT"

# 5.5 can't open a table whose name needs quoting: the import fails
Q="$WORK/quoted"
mkdir -p "$Q"
cp "$SRC/quoted.gpkg" "$Q/quoted.gpkg"
leg quoted-table 1 "$Q" --import-geopackage "$Q/quoted.gpkg" --expect-run "$WHITE"
says quoted-table "geopackage quoted.gpkg FAILURE"

# nothing imported: the check must fail
mkdir -p "$WORK/empty"
leg empty 1 "$WORK/empty" --settle 1500 --expect-run "$WHITE"
says empty "#ffffff +/-96, want 30-100%: FAIL"

if [[ "$status" -eq 0 ]]; then
  echo "[geopackage] PASS: a GeoPackage draws from overlays/, when imported and after a relaunch; a second import is ignored; hide and delete take it off the map; a line of constant latitude draws despite 5.5's zoom-17 threshold; a quoted table name fails as in 5.5; the check fails with nothing to see"
fi
exit "$status"
