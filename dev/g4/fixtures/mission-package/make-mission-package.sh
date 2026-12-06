#!/usr/bin/env bash
#
# Writes G4.5b's fixtures, as ATAK 5.5's data package tool lays a package
# out (MANIFEST/manifest.xml, each file under its own directory, CoT under
# its uid):
#
#   dev/g4/fixtures/mission-package.zip   a v2 package with a manifest:
#     - overlay-line.kml          a KML overlay (the resolvers import it)
#     - g4-package-marker.cot     a CoT marker "PACKAGE MARKER"
#     - shp-line/line.shp         overlay-line.geojson as a shapefile; its
#       .shx, .dbf and .prj are ignored contents referring to it
#     - g4-package-marker/note.txt  an attachment of the marker
#     - readme.txt                a file no resolver takes yet
#   dev/g4/fixtures/plain-package.zip     a zip with no manifest: a KML and
#     a CoT marker "PLAIN MARKER", which only the non-strict data package
#     resolver takes
#
# The files are checked in; run this only to change them. Entries carry a
# fixed time, so the bytes are the same on every run with the same GDAL.
#
# usage: make-mission-package.sh
# needs: ogr2ogr (Homebrew's gdal), python3
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/fixtures/mission-package
FIX="$(cd "$HERE/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ogr2ogr -f "ESRI Shapefile" "$WORK/line.shp" "$FIX/overlay-line.geojson" -lco ENCODING=UTF-8

python3 - "$FIX" "$WORK" <<'PY'
import sys, zipfile
fix, work = sys.argv[1], sys.argv[2]
WHEN = (2026, 12, 5, 12, 0, 0)

def cot(uid, callsign, lat, lon):
    return ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
            f'<event version="2.0" uid="{uid}" type="a-f-G" time="2026-12-05T12:00:00.000Z" '
            'start="2026-12-05T12:00:00.000Z" stale="2026-12-05T13:00:00.000Z" how="h-g-i-g-o">'
            f'<point lat="{lat}" lon="{lon}" hae="0.0" ce="9999999.0" le="9999999.0"/>'
            f'<detail><contact callsign="{callsign}"/><archive/></detail></event>')

def write(path, entries, comment=b""):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in entries:
            info = zipfile.ZipInfo(name, WHEN)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, data)
        z.comment = comment

def read(path):
    with open(path, "rb") as f:
        return f.read()

uid = "9b6f4a52-3c1e-4d8a-9f0b-6a2e1c5d7e80"
marker = "g4-package-marker"
shp = ["line.shx", "line.dbf", "line.prj", "line.cpg"]
manifest = f'''<?xml version="1.0" encoding="UTF-8"?>
<MissionPackageManifest version="2">
   <Configuration>
      <Parameter name="uid" value="{uid}"/>
      <Parameter name="name" value="G4 fixture package"/>
   </Configuration>
   <Contents>
      <Content ignore="false" zipEntry="overlay-line/overlay-line.kml"/>
      <Content ignore="false" zipEntry="{marker}/{marker}.cot">
         <Parameter name="uid" value="{marker}"/>
      </Content>
      <Content ignore="false" zipEntry="shp-line/line.shp"/>
''' + "".join(f'''      <Content ignore="true" zipEntry="shp-line/{m}">
         <Parameter name="refContent" value="shp-line/line.shp"/>
         <Parameter name="name" value="{m}"/>
      </Content>
''' for m in shp) + f'''      <Content ignore="false" zipEntry="{marker}/note.txt">
         <Parameter name="uid" value="{marker}"/>
      </Content>
      <Content ignore="false" zipEntry="readme/readme.txt"/>
   </Contents>
</MissionPackageManifest>
'''
write(f"{fix}/mission-package.zip", [
    ("MANIFEST/manifest.xml", manifest),
    ("overlay-line/overlay-line.kml", read(f"{fix}/overlay-line.kml")),
    (f"{marker}/{marker}.cot", cot(marker, "PACKAGE MARKER", 37.795, -122.4)),
    ("shp-line/line.shp", read(f"{work}/line.shp")),
] + [(f"shp-line/{m}", read(f"{work}/{m}")) for m in shp] + [
    (f"{marker}/note.txt", "An attachment of the package's marker.\n"),
    ("readme/readme.txt", "No resolver takes a .txt yet (G4.7c).\n"),
], b"Created by ATAK. Mission Package version 2")

write(f"{fix}/plain-package.zip", [
    ("plain/overlay-line.kml", read(f"{fix}/overlay-line.kml")),
    ("plain/plain-marker.cot", cot("g4-plain-marker", "PLAIN MARKER", 37.79, -122.41)),
])
PY
echo "make-mission-package: wrote $FIX/mission-package.zip and $FIX/plain-package.zip"
