package mactak.render;

import com.atakmap.coremap.maps.coords.GeoPoint;
import com.atakmap.map.Globe;
import com.atakmap.map.layer.Layers;
import com.atakmap.map.layer.feature.FeatureLayer3;
import com.atakmap.map.layer.feature.geometry.Envelope;
import com.atakmap.map.layer.raster.DatasetDescriptor;
import com.atakmap.map.layer.raster.DatasetDescriptorFactory2;
import com.atakmap.map.layer.raster.PersistentRasterDataStore;
import com.atakmap.map.opengl.GLMapView;

import mactak.headless.LayerStore;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * G2.1 spike: the engine's native renderer ({@code GLGlobe} behind
 * {@link GLMapView}) draws into an EGL pbuffer on ANGLE/Metal from a JVM.
 *
 * <p>Pass criterion: the pbuffer is pre-filled with a sentinel colour, then
 * {@code GLMapView.render()} runs N frames; the engine's own clear must have
 * replaced the sentinel everywhere (the G0 stub would leave it untouched),
 * with zero GL errors. With no layers attached, the frame is the engine's
 * clear colour — this proves the GL path, not map content.
 *
 * <p>With {@code --layer FILE} (G2.2) the file is opened through the G1.3
 * feature stack, wrapped in a {@code FeatureLayer}, added to the globe, and
 * the camera framed on its bounds; PASS additionally requires non-clear
 * pixels in the frame — the first map content on macOS.
 *
 * <p>With {@code --window WxH} (M3.1) the EGL surface is a CAMetalLayer
 * window surface from the WindowHost harness instead of the pbuffer — the
 * first real caller of the window path. Frames are presented with
 * {@code NativeEgl.swap()}; PASS additionally requires at least one
 * successful present, no failed ones, and a mid-run {@code --resize} to
 * have gone through the host's layer (drawableSize truth) before
 * {@code ctx.resize()} proves EGL tracks the layer.
 *
 * <p>Exit: 0 PASS, 1 FAIL, 2 usage/environment, 3 EGL init failed.
 */
public final class RenderSmoke {

    private static final String USAGE =
        "usage: RenderSmoke --lib PATH [--lib PATH ...] --egl PATH --gles PATH\n"
      + "                   [--size WxH] [--resize WxH] [--frames N] [--out FILE.ppm]\n"
      + "                   [--layer FILE ...] [--layer-db DIR] [--res M_PER_PX] [--settle MS]\n"
      + "  --lib PATH    native library to System.load (repeatable, in order)\n"
      + "  --egl PATH    ANGLE libEGL.dylib (must sit beside the libGLESv2 the engine links)\n"
      + "  --gles PATH   ANGLE libGLESv2.dylib\n"
      + "  --size WxH    pbuffer size (default 512x512)\n"
      + "  --resize WxH  resize the surface mid-run (before the 2nd frame), the\n"
      + "                M3.1 dynamic-size exercise; PASS requires the resize to\n"
      + "                have gone through and the size-change listener to fire\n"
      + "  --resize-race WxH  with --window and --resize: the host's layer moves on to WxH\n"
      + "                while the engine is asked for the --resize size, as a live drag\n"
      + "                races the render thread; PASS requires the surface to take WxH\n"
      + "                and the host's queued resize to WxH to go through (no-op)\n"
      + "  --window WxH  render into a CAMetalLayer window surface instead of the pbuffer\n"
      + "                (off-screen harness layer, no GUI session; --resize goes through\n"
      + "                the host's drawableSize first)\n"
      + "  --window-host PATH  the WindowHost dylib (build-window-host.sh); required with --window\n"
      + "  --frames N    frames to render (default 5)\n"
      + "  --out FILE    write the last frame (.png via ImageIO, else binary PPM)\n"
      + "  --layer FILE  vector file to render (GeoJSON/GPKG/KML/SHP; repeatable)\n"
      + "  --basemap F   raster basemap (MBTiles) rendered under the layers (repeatable)\n"
      + "  --layer-db    feature store dir (default: temp)\n"
      + "  --res M       camera resolution, metres/pixel (default: fit layer bounds)\n"
      + "  --at LAT,LON  camera centre (default: layer bounds centre)\n"
      + "  --marker LAT,LON,ICON[,AARRGGBB]  a map marker (G3.7b, MapMarkers): ICON is an\n"
      + "                icon URI (asset://icons/roles/team.png) or \"self\" (5.5's self marker);\n"
      + "                the tint defaults to none; check it with --expect (repeatable)\n"
      + "  --line LAT,LON,LAT,LON,AARRGGBB[,LABEL]  a map line (G3.8b, MapMarkers.putLine),\n"
      + "                3 px wide; check it with --expect (repeatable)\n"
      + "  --polyline LAT,LON,LAT,LON[,LAT,LON...],AARRGGBB,STYLE,WIDTH  a map line through\n"
      + "                any number of points (G3.10b, a route's line): STYLE solid, dashed,\n"
      + "                dotted or outlined; WIDTH pixels (repeatable)\n"
      + "  --expect-run LAT,LON,LAT,LON,RRGGBB,MIN,MAX[,TOL]  of the pixels on the straight\n"
      + "                run between two ground points' pixels, MIN-MAX percent must be that\n"
      + "                colour, +/-TOL per channel (default " + PixelExpectation.TOLERANCE + "; G3.10b: dashes, an\n"
      + "                outline; repeatable)\n"
      + "  --hide UID    once the checks above are made, remove marker or line UID (marker-0,\n"
      + "                line-1, ... in option order), render, check --expect-hidden-run; then put\n"
      + "                it back as it was, render, and check --expect-run again (G3.11b: an\n"
      + "                item the Overlay Manager hides leaves the map, and comes back; repeatable)\n"
      + "  --expect-hidden-run SPEC  as --expect-run, checked while the --hide items are off\n"
      + "  --atak-dir DIR  open the file overlays' store under DIR (G4.1a, OverlayStore:\n"
      + "                DIR/Databases/spatial2.sqlite) and draw its layer; a store kept from an\n"
      + "                earlier run draws what it holds\n"
      + "  --add-overlay FILE[,HINT]  after the first frame, parse FILE into that store with the\n"
      + "                provider HINT (default ogr), as the app does at run time (repeatable)\n"
      + "  --remove-overlay FILE  once the checks above are made, drop FILE from the store,\n"
      + "                render, and check --expect-removed-run (repeatable)\n"
      + "  --expect-removed-run SPEC  as --expect-run, checked once the --remove-overlay files are gone\n"
      + "  --hide-overlay FILE  after the --remove-overlay check, hide FILE's features in the store\n"
      + "                (G4.1c, the File Overlays eye), render, and check --expect-hidden-overlay-run;\n"
      + "                the store keeps it hidden for the next launch (repeatable)\n"
      + "  --show-overlay FILE  as --hide-overlay, but shows FILE's features (repeatable)\n"
      + "  --expect-hidden-overlay-run SPEC  as --expect-run, checked after --hide-overlay/--show-overlay\n"
      + "                (--atak-dir also opens the GeoPackage layers, G4.2b: the catalogued\n"
      + "                imports in DIR/Databases/GeoPackageImports.sqlite and DIR/overlays/'s\n"
      + "                GeoPackages, before the first frame)\n"
      + "  --import-geopackage FILE  after the first frame, import FILE as the app does at run\n"
      + "                time (GeoPackageImporter.importData); prints SUCCESS, IGNORE or FAILURE,\n"
      + "                and FAILURE fails the run (repeatable)\n"
      + "  --delete-geopackage FILE  with --remove-overlay's check, drop FILE's layer and\n"
      + "                catalog row (GeoPackageImporter.deleteData; repeatable)\n"
      + "  --hide-geopackage FILE  with --hide-overlay's check, hide FILE's layer (repeatable)\n"
      + "  --print-tree FILE  after the first frame's adds, print FILE's File Overlays rows opened all\n"
      + "                the way down (G4.2c: folders, then features), one \"render-smoke: tree\" line each\n"
      + "  --find-features TERMS  then print the store's search for TERMS (G4.2c, every type;\n"
      + "                \"render-smoke: found\" and the names, in order; repeatable)\n"
      + "  --hide-feature NAME  with --hide-overlay's check, hide the feature named NAME (G4.2c,\n"
      + "                a feature row's eye; repeatable)\n"
      + "  --delete-feature NAME  with --remove-overlay's check, delete the feature named NAME from\n"
      + "                the store (G4.2c; repeatable)\n"
      + "  --hit-feature LAT,LON  print the feature a click on that point's pixel picks and its\n"
      + "                details (G4.2c2: \"render-smoke: hit\" and \"render-smoke: html\"; repeatable)\n"
      + "  --metadata-entry FILE URL  print what a feature of FILE's Metadata tab gets for URL\n"
      + "                (G4.2c2, 5.5's shouldInterceptRequest; repeatable)\n"
      + "  --expect-terrain-height M[,msl]  the terrain mesh under the centre must be at M metres\n"
      + "                (+/-" + ElevationChecks.TERRAIN_TOLERANCE_M + "; msl: above sea level, as DTED), in place of\n"
      + "                the rays' check against the finest height: with two elevation sources the\n"
      + "                mesh follows the renderer's cascade, not the finest (#334)\n"
      + "  --expect-terrain  with --atak-dir, the terrain must be drawn under the rays, as\n"
      + "                with --elevation (G4.4a: the ATAK directory's DTED/)\n"
      + "  --add-dted FILE REL  with --atak-dir, copy FILE to DTED/REL once the map has settled,\n"
      + "                as an import does; the run then waits (up to 40 s more) for the DTED\n"
      + "                watcher to report it and the terrain (G4.4a; repeatable)\n"
      + "  --access-rows FILE TABLE  print whether the Access database FILE has a row in TABLE,\n"
      + "                as the DRW and LPT resolvers ask (G4.3, EngineBridge.msAccessHasRows;\n"
      + "                repeatable)\n"
      + "  --feature-parses FILE HINT  print whether the engine parses FILE as feature content\n"
      + "                with HINT, as the MVT resolvers ask (G4.4b, EngineBridge.\n"
      + "                featureContentParses; repeatable)\n"
      + "  --register-mvt  register the engine's MvtFeatureDataSource first, which 5.5 never\n"
      + "                does: the MVT gate's control leg (G4.4b)\n"
      + "  --edit KIND TARGET WHAT VALUE  open the style editor (G4.2c3) on a feature (KIND\n"
      + "                feature, TARGET its name), a row's edit button (row, FILE:FOLDER/FOLDER)\n"
      + "                or a content source's list (type, its type), print its state, make\n"
      + "                the change (WHAT thickness 0-100, opacity 0-255, color AARRGGBB, icon\n"
      + "                URI), wait for the store, render, print the state and check\n"
      + "                --expect-edited-run (repeatable; \"render-smoke: edit\")\n"
      + "  --expect-edited-run SPEC  as --expect-run, checked after the --edit changes\n"
      + "  --expect-ground LAT,LON  a click on that point's pixel must come back as that\n"
      + "                point, within a pixel (G3.8b, MapPick; repeatable)\n"
      + "  --expect-marker LAT,LON,UID  a click beside that point must pick marker UID\n"
      + "                (marker-0, marker-1, ... in --marker order; \"none\": no marker; repeatable)\n"
      + "  --elevation P  elevation: a GeoTIFF DEM file, or a DTED directory (w123/n37.dt1);\n"
      + "                the terrain renderer must draw it (ray casts hit the terrain mesh)\n"
      + "  --tilt DEG    camera tilt from straight down (default 0)\n"
      + "  --expect-height LAT,LON,M[,msl]  the engine's height there must be M metres\n"
      + "                (+/-" + ElevationChecks.HEIGHT_TOLERANCE_M + "; msl: M is above sea level, as DTED; repeatable): G2.6\n"
      + "  --expect LAT,LON,RRGGBB  the final frame's pixel over that ground point must be\n"
      + "                that colour (per channel +/-" + PixelExpectation.TOLERANCE + "; repeatable): georeferencing, G2.4 b.1\n"
      + "  --settle MS   min wall time to keep rendering while layers load (default 3000);\n"
      + "                with content attached, rendering continues (up to 5x that, min 15 s)\n"
      + "                until content pixels have appeared, so a slow runner can't race it\n";

    private RenderSmoke() { }

    /** {@code --line LAT,LON,LAT,LON,AARRGGBB[,LABEL]}. */
    record LineSpec(double[] latLons, int color, String label) {
        static final float WIDTH = 3f;

        static LineSpec parse(String spec) {
            final String[] p = spec.split(",", 6);
            if (p.length < 5 || p[4].length() != 8)
                throw new IllegalArgumentException("want LAT,LON,LAT,LON,AARRGGBB[,LABEL], got " + spec);
            final double[] ll = new double[4];
            for (int i = 0; i < 4; i++) ll[i] = Double.parseDouble(p[i]);
            return new LineSpec(ll, (int) Long.parseLong(p[4], 16), p.length == 6 ? p[5] : null);
        }
    }

    /** {@code --polyline LAT,LON,LAT,LON[,LAT,LON...],AARRGGBB,STYLE,WIDTH}. */
    record PolylineSpec(double[] latLons, int color, int style, float width) {
        static final java.util.List<String> STYLES = java.util.List.of("solid", "dashed", "dotted", "outlined");

        static PolylineSpec parse(String spec) {
            final String[] p = spec.split(",");
            final int n = p.length - 3;
            if (n < 4 || n % 2 != 0 || p[n].length() != 8 || !STYLES.contains(p[n + 1]))
                throw new IllegalArgumentException("want LAT,LON,LAT,LON[,...],AARRGGBB,STYLE,WIDTH, got " + spec);
            final double[] ll = new double[n];
            for (int i = 0; i < n; i++) ll[i] = Double.parseDouble(p[i]);
            // STYLES is in MapMarkers.STYLE_* order, 5.5's basic line styles
            return new PolylineSpec(ll, (int) Long.parseLong(p[n], 16), STYLES.indexOf(p[n + 1]),
                    Float.parseFloat(p[n + 2]));
        }
    }

    public static void main(String[] args) throws IOException {
        List<String> libs = new ArrayList<>();
        List<File> layers = new ArrayList<>();
        List<File> basemaps = new ArrayList<>();
        String egl = null, gles = null, out = null, layerDb = null;
        int w = 512, h = 512, frames = 5;
        int resizeW = 0, resizeH = 0;
        int raceW = 0, raceH = 0;
        boolean windowMode = false;
        String windowHostLib = null;
        long layerPtr = 0;
        int presented = 0, swapFails = 0;
        boolean hostTruthOk = true;
        long settleMs = 3000;
        double res = Double.NaN;
        double atLat = Double.NaN, atLon = Double.NaN;
        final java.util.List<PixelExpectation> expectations = new java.util.ArrayList<>();
        final java.util.List<String> markerSpecs = new java.util.ArrayList<>();
        final java.util.List<LineSpec> lineSpecs = new java.util.ArrayList<>();
        final java.util.List<PolylineSpec> polylineSpecs = new java.util.ArrayList<>();
        final java.util.List<RunExpectation> runs = new java.util.ArrayList<>();
        final java.util.List<String> hides = new java.util.ArrayList<>();
        final java.util.List<RunExpectation> hiddenRuns = new java.util.ArrayList<>();
        String atakDir = null;
        boolean expectTerrain = false;
        ElevationChecks.TerrainHeight terrainHeight = null;
        final java.util.List<String[]> dtedAdds = new java.util.ArrayList<>();
        final java.util.List<String> overlayAdds = new java.util.ArrayList<>();
        final java.util.List<File> overlayRemoves = new java.util.ArrayList<>();
        final java.util.List<RunExpectation> removedRuns = new java.util.ArrayList<>();
        final java.util.Map<File, Boolean> overlayShows = new java.util.LinkedHashMap<>();
        final java.util.List<RunExpectation> hiddenOverlayRuns = new java.util.ArrayList<>();
        final java.util.List<File> geoPackageImports = new java.util.ArrayList<>();
        final java.util.List<File> geoPackageDeletes = new java.util.ArrayList<>();
        final java.util.List<File> geoPackageHides = new java.util.ArrayList<>();
        final java.util.List<File> treePrints = new java.util.ArrayList<>();
        final java.util.List<String> featureFinds = new java.util.ArrayList<>();
        final java.util.List<String> featureHides = new java.util.ArrayList<>();
        final java.util.List<String> featureDeletes = new java.util.ArrayList<>();
        final java.util.List<double[]> featureHits = new java.util.ArrayList<>();
        final java.util.List<String[]> metadataEntries = new java.util.ArrayList<>();
        final java.util.List<String[]> accessRows = new java.util.ArrayList<>();
        final java.util.List<String[]> featureParses = new java.util.ArrayList<>();
        boolean registerMvt = false;
        final java.util.List<String[]> featureEdits = new java.util.ArrayList<>();
        final java.util.List<RunExpectation> editedRuns = new java.util.ArrayList<>();
        final java.util.List<PickExpectation> picks = new java.util.ArrayList<>();
        final java.util.List<File> elevations = new java.util.ArrayList<>();
        final java.util.List<ElevationChecks.Height> heights = new java.util.ArrayList<>();
        double tilt = 0d;
        // opt and its index outlive the loop so the catch can tell a missing
        // value (nothing follows the option) from a malformed one.
        int argIndex = 0;
        String opt = null;
        try {
            for (int i = 0; i < args.length; i++) {
                opt = args[i];
                argIndex = i;
                switch (args[i]) {
                    case "--lib": libs.add(args[++i]); break;
                    case "--egl": egl = args[++i]; break;
                    case "--gles": gles = args[++i]; break;
                    case "--out": out = args[++i]; break;
                    case "--frames": frames = Integer.parseInt(args[++i]); break;
                    case "--layer": layers.add(new File(args[++i])); break;
                    case "--basemap": basemaps.add(new File(args[++i])); break;
                    case "--layer-db": layerDb = args[++i]; break;
                    case "--res": res = Double.parseDouble(args[++i]); break;
                    case "--at": {
                        String[] ll = args[++i].split(",");
                        atLat = Double.parseDouble(ll[0]); atLon = Double.parseDouble(ll[1]);
                        break;
                    }
                    case "--settle": settleMs = Long.parseLong(args[++i]); break;
                    case "--expect": expectations.add(PixelExpectation.parse(args[++i])); break;
                    case "--marker": markerSpecs.add(args[++i]); break;
                    case "--line": lineSpecs.add(LineSpec.parse(args[++i])); break;
                    case "--polyline": polylineSpecs.add(PolylineSpec.parse(args[++i])); break;
                    case "--expect-run": runs.add(RunExpectation.parse(args[++i])); break;
                    case "--hide": hides.add(args[++i]); break;
                    case "--expect-hidden-run": hiddenRuns.add(RunExpectation.parse(args[++i])); break;
                    case "--atak-dir": atakDir = args[++i]; break;
                    case "--expect-terrain": expectTerrain = true; break;
                    case "--expect-terrain-height": terrainHeight = ElevationChecks.TerrainHeight.parse(args[++i]); break;
                    case "--add-dted": dtedAdds.add(new String[] {args[++i], args[++i]}); break;
                    case "--add-overlay": overlayAdds.add(args[++i]); break;
                    case "--remove-overlay": overlayRemoves.add(new File(args[++i])); break;
                    case "--expect-removed-run": removedRuns.add(RunExpectation.parse(args[++i])); break;
                    case "--hide-overlay": overlayShows.put(new File(args[++i]), false); break;
                    case "--show-overlay": overlayShows.put(new File(args[++i]), true); break;
                    case "--expect-hidden-overlay-run": hiddenOverlayRuns.add(RunExpectation.parse(args[++i])); break;
                    case "--import-geopackage": geoPackageImports.add(new File(args[++i])); break;
                    case "--delete-geopackage": geoPackageDeletes.add(new File(args[++i])); break;
                    case "--hide-geopackage": geoPackageHides.add(new File(args[++i])); break;
                    case "--print-tree": treePrints.add(new File(args[++i])); break;
                    case "--find-features": featureFinds.add(args[++i]); break;
                    case "--hide-feature": featureHides.add(args[++i]); break;
                    case "--delete-feature": featureDeletes.add(args[++i]); break;
                    case "--hit-feature": featureHits.add(parseLatLon(args[++i])); break;
                    case "--metadata-entry": metadataEntries.add(new String[] {args[++i], args[++i]}); break;
                    case "--access-rows": accessRows.add(new String[] {args[++i], args[++i]}); break;
                    case "--feature-parses": featureParses.add(new String[] {args[++i], args[++i]}); break;
                    case "--register-mvt": registerMvt = true; break;
                    case "--edit": featureEdits.add(new String[] {args[++i], args[++i], args[++i], args[++i]}); break;
                    case "--expect-edited-run": editedRuns.add(RunExpectation.parse(args[++i])); break;
                    case "--expect-ground": picks.add(PickExpectation.parseGround(args[++i])); break;
                    case "--expect-marker": picks.add(PickExpectation.parseMarker(args[++i])); break;
                    case "--elevation": elevations.add(new File(args[++i])); break;
                    case "--tilt": tilt = Double.parseDouble(args[++i]); break;
                    case "--expect-height": heights.add(ElevationChecks.Height.parse(args[++i])); break;
                    case "--size": {
                        String[] wh = args[++i].split("x");
                        w = Integer.parseInt(wh[0]); h = Integer.parseInt(wh[1]);
                        break;
                    }
                    case "--resize": {
                        String[] wh = args[++i].split("x");
                        resizeW = Integer.parseInt(wh[0]); resizeH = Integer.parseInt(wh[1]);
                        if (resizeW <= 0 || resizeH <= 0) { System.err.print(USAGE); System.exit(2); }
                        break;
                    }
                    case "--resize-race": {
                        String[] wh = args[++i].split("x");
                        raceW = Integer.parseInt(wh[0]); raceH = Integer.parseInt(wh[1]);
                        if (raceW <= 0 || raceH <= 0) { System.err.print(USAGE); System.exit(2); }
                        break;
                    }
                    case "--window-host": windowHostLib = args[++i]; break;
                    case "--window": {
                        String[] wh = args[++i].split("x");
                        w = Integer.parseInt(wh[0]); h = Integer.parseInt(wh[1]);
                        if (w <= 0 || h <= 0) { System.err.print(USAGE); System.exit(2); }
                        windowMode = true;
                        break;
                    }
                    default: System.err.print(USAGE); System.exit(2);
                }
            }
        } catch (ArrayIndexOutOfBoundsException | IllegalArgumentException e) {   // NumberFormatException included
            // Nothing after the option: it had no value. Otherwise the value
            // did not parse ("--frames many", "--size 512", "--at 37.8").
            final boolean missing = argIndex + 1 >= args.length;
            System.err.println("render-smoke: " + (missing
                    ? opt + " needs a value"
                    : "bad " + opt + " " + args[argIndex + 1]));
            System.err.print(USAGE);
            System.exit(2);
        }
        if (libs.isEmpty() || egl == null || gles == null) { System.err.print(USAGE); System.exit(2); }
        if (windowMode && windowHostLib == null) { System.err.print(USAGE); System.exit(2); }
        if (raceW > 0 && (!windowMode || resizeW <= 0)) {
            System.err.println("render-smoke: --resize-race needs --window and --resize");
            System.exit(2);
        }
        // the size the host's layer takes mid-run: --resize's, or past it (--resize-race)
        final int layerW = raceW > 0 ? raceW : resizeW, layerH = raceW > 0 ? raceH : resizeH;

        if (!windowMode && (Math.max(w, h) > NativeEgl.MAX_PBUFFER_SIZE
                || Math.max(resizeW, resizeH) > NativeEgl.MAX_PBUFFER_SIZE)) {
            System.err.println("render-smoke: bad --size: a pbuffer is at most " + NativeEgl.MAX_PBUFFER_SIZE
                    + " px a side on ANGLE's Metal backend; --window takes more");
            System.exit(2);
        }

        for (String lib : libs) System.load(lib);

        // --window: a small pbuffer, replaced by the window surface below (#213)
        final int boot = NativeEgl.BOOTSTRAP_SIZE;
        if (!(windowMode ? NativeEgl.init(egl, gles, boot, boot) : NativeEgl.init(egl, gles, w, h))) {
            System.err.println("render-smoke: EGL init failed: " + NativeEgl.getString(NativeEgl.STR_LAST_ERROR));
            System.exit(3);
        }
        if (!NativeEgl.makeCurrent()) {
            System.err.println("render-smoke: eglMakeCurrent failed: " + NativeEgl.getString(NativeEgl.STR_LAST_ERROR));
            System.exit(3);
        }
        System.out.println("render-smoke: EGL " + NativeEgl.getString(NativeEgl.STR_EGL_VERSION)
                + " platform=" + NativeEgl.getString(NativeEgl.STR_BACKEND));
        System.out.println("render-smoke: GL_RENDERER=\"" + NativeEgl.getString(NativeEgl.STR_GL_RENDERER) + "\"");
        System.out.println("render-smoke: GL_VERSION=\"" + NativeEgl.getString(NativeEgl.STR_GL_VERSION) + "\"");

        if (windowMode) {
            // Swap the init pbuffer for the harness's window surface before
            // anything renders: same display, config and context (M3.1).
            WindowHost.load(windowHostLib);
            layerPtr = WindowHost.open(w, h);
            if (layerPtr == 0) {
                System.err.println("render-smoke: window host failed: " + WindowHost.getError());
                System.exit(3);
            }
            if (!NativeEgl.createWindowSurface(layerPtr, w, h)) {
                System.err.println("render-smoke: window surface failed: "
                        + NativeEgl.getString(NativeEgl.STR_LAST_ERROR));
                System.exit(3);
            }
            System.out.println("render-smoke: window surface on the harness CAMetalLayer (" + w + "x" + h + ")");
        }

        ByteBuffer px = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder());

        // Sentinel: magenta. Our own GL path through the shim must work first.
        NativeEgl.fill(1f, 0f, 1f, 1f);
        NativeEgl.finish();
        if (!NativeEgl.readPixels(px) || countColour(px, w, h, 255, 0, 255) != (long) w * h) {
            System.err.println("render-smoke: FAIL: sentinel fill/readback broken (shim GL path)");
            System.exit(1);
        }

        EglRenderContext ctx = new EglRenderContext(w, h, 128d);
        // Gate on the RenderSurface listener contract: ctx.resize() fires the
        // surface's OnSizeChangedListeners synchronously (GLMapView registers
        // none of its own — it reads width/height off the surface each frame,
        // so engine uptake is what the content-pixel count at the new size
        // proves).
        final int[] seenSize = { -1, -1 };
        ctx.addOnSizeChangedListener((surface, nw, nh) -> { seenSize[0] = nw; seenSize[1] = nh; });
        px = ctx.readbackBuffer();   // the context owns the readback from here on
        // Initialise the engine BEFORE any native interop: ATAKMapEngineJNI_findClass
        // holds a non-recursive mutex while FindClass runs Java <clinit>s, and
        // GLMapView.<clinit> -> EngineLibrary.initialize -> GLText.<clinit> ->
        // setTextFormatFactory re-enters findClass => self-deadlock.
        com.atakmap.map.EngineLibrary.initialize();
        // the host registers the SDK's GLLayer/GLStyle SPIs (ATAK's MapView does this)
        Layers.registerAll();
        // G2.4 b.1: GDAL imagery through GdalLayerInfo -> GdalTileReader (GdalImagery)
        GdalImagery.enable("render-smoke");
        // G2.6: elevation for the height queries and the terrain renderer
        final java.util.List<com.atakmap.map.elevation.ElevationSource> attached = new java.util.ArrayList<>();
        for (File e : elevations) {
            if (!e.exists()) {
                System.err.println("render-smoke: no such elevation: " + e);
                System.exit(2);
            }
            attached.add(ElevationSources.attach(e));
            System.out.println("render-smoke: elevation " + e.getName() + " attached");
        }
        // G4.4a: the ATAK directory's DTED/, as the app serves it
        if ((expectTerrain || !dtedAdds.isEmpty()) && atakDir == null) {
            System.err.println("render-smoke: --expect-terrain and --add-dted need --atak-dir");
            System.exit(2);
        }
        final AtakDted atakDted = atakDir == null ? null : new AtakDted(new File(atakDir));
        final boolean terrainExpected = !attached.isEmpty() || expectTerrain;
        Globe globe = new Globe();
        GLMapView view = new GLMapView(ctx, globe, 0, 0, w, h);
        ctx.setGLMapView(view);
        view.start();
        // #334: the terrain's elevation as 5.5 sets it, one cascade in z-order
        final ElevationSourcesHandler elevationHandler =
                ElevationSourcesHandler.start(view.getControl(com.atakmap.map.layer.control.ElevationSourceControl.class));

        // --basemap: MBTiles through the raster stack (TilesetLayerInfoSpi -> MBTilesTileReader ->
        // BitmapFactory -> texture). Added first so it draws beneath the vector layers.
        PersistentRasterDataStore rasterStore = null;
        Envelope rasterBounds = null;
        if (!basemaps.isEmpty()) {
            if (layerDb == null) layerDb = Files.createTempDirectory("mactak-render-layers").toString();
            File rasterDir = new File(layerDb, "raster");
            rasterDir.mkdirs();
            DatasetDescriptorFactory2.register(com.atakmap.android.maps.tilesets.TilesetLayerInfoSpi.INSTANCE);
            rasterStore = new PersistentRasterDataStore(new File(rasterDir, "layers.sqlite"), rasterDir);
            for (File f : basemaps) {
                if (!f.isFile()) { System.err.println("render-smoke: no such basemap: " + f); System.exit(2); }
                if (!rasterStore.add(f)) { System.err.println("render-smoke: FAIL: no raster provider accepted " + f.getName()); System.exit(1); }
            }
            com.atakmap.map.layer.raster.RasterDataStore.DatasetDescriptorCursor c = rasterStore.queryDatasets();
            try {
                while (c.moveToNext()) {
                    DatasetDescriptor d = c.get();
                    Envelope e = d.getCoverage(null).getEnvelope();
                    System.out.printf("render-smoke: basemap %s type=%s provider=%s res [%.2f .. %.2f] m/px cov lat [%.4f, %.4f] lon [%.4f, %.4f]%n",
                            d.getName(), d.getDatasetType(), d.getProvider(), d.getMaxResolution(null), d.getMinResolution(null), e.minY, e.maxY, e.minX, e.maxX);
                    rasterBounds = rasterBounds == null ? new Envelope(e.minX, e.minY, 0, e.maxX, e.maxY, 0) : union(rasterBounds, e);
                }
            } finally {
                c.close();
            }
            BasemapLayers.addTo(globe, rasterStore);
        }

        // --layer: G1.3 feature stack -> FeatureLayer -> globe; frame the camera on it.
        LayerStore store = null;
        Envelope frame = rasterBounds;
        if (!layers.isEmpty()) {
            if (layerDb == null) layerDb = Files.createTempDirectory("mactak-render-layers").toString();
            store = new LayerStore(layerDb);
            for (File f : layers) store.add(f);
            Envelope b = store.bounds();
            if (b == null) { System.err.println("render-smoke: FAIL: layer(s) have no geometry"); System.exit(1); }
            System.out.printf("render-smoke: %d feature(s), bounds lat [%.5f, %.5f] lon [%.5f, %.5f]%n",
                    store.featureCount(), b.minY, b.maxY, b.minX, b.maxX);
            globe.addLayer(new FeatureLayer3("mactak-layer", store.dataStore()));
            frame = b;   // vector bounds win: that's what the fixture is about
        }
        // --atak-dir: G4.1a's file overlays' store, as WindowApp opens it for the app
        OverlayStore overlays = null;
        GeoPackages geoPackages = null;
        boolean overlaysHeld = false;
        if (atakDir != null) {
            RemoteIcons.useCache(new File(atakDir));
            DrawableIcons.register(ctx);
            overlays = new OverlayStore(new File(atakDir));
            globe.addLayer(overlays.layer());
            // the content gate wants pixels only from a file that is shown (G4.1c)
            final String[] rows = overlays.roots();
            for (int i = 3; i < rows.length; i += OverlayStore.ROOT_FIELDS) overlaysHeld |= "1".equals(rows[i]);
            System.out.println("render-smoke: overlay store holds " + describeOverlays(overlays)
                    + "; rows " + describeRoots(overlays));
            // G4.2b: GeopackageMapComponent.initDb, as WindowApp runs it, waited for here
            geoPackages = new GeoPackages(new File(atakDir));
            globe.addLayer(geoPackages.layer());
            geoPackages.loadImports();
            try {
                if (!geoPackages.awaitImports(30_000)) System.err.println("render-smoke: GeoPackage imports still loading");
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
            geoPackages.loadOverlays(new File(atakDir, OverlayStore.OVERLAYS));
            final String[] gpkgRows = geoPackages.roots(Double.NaN, Double.NaN, Double.NaN, Double.NaN);
            for (int i = 3; i < gpkgRows.length; i += OverlayStore.ROOT_FIELDS) overlaysHeld |= "1".equals(gpkgRows[i]);
            System.out.println("render-smoke: GeoPackage rows " + describeRoots(gpkgRows));
        } else if (!overlayAdds.isEmpty() || !overlayRemoves.isEmpty() || !overlayShows.isEmpty()
                || !geoPackageImports.isEmpty() || !geoPackageDeletes.isEmpty() || !geoPackageHides.isEmpty()
                || !treePrints.isEmpty() || !featureFinds.isEmpty() || !featureHides.isEmpty()
                || !featureDeletes.isEmpty()) {
            System.err.println("render-smoke: --add-overlay, --remove-overlay, --hide-overlay and the"
                    + " --*-geopackage options need --atak-dir");
            System.exit(2);
        }
        // --marker, --line, --polyline: G3.7b's marker layer, over the data layers as the app adds it
        MapMarkers markers = null;
        // how each item was put, to put a --hide item back as it was
        final java.util.Map<String, Runnable> puts = new java.util.HashMap<>();
        if (!markerSpecs.isEmpty() || !lineSpecs.isEmpty() || !polylineSpecs.isEmpty()) {
            markers = new MapMarkers();
            globe.addLayer(markers.layer());
            int n = 0;
            for (String spec : markerSpecs) {
                final String[] m = spec.split(",");
                if (m.length < 3 || m.length > 4) { System.err.println("render-smoke: --marker wants LAT,LON,ICON[,AARRGGBB], got " + spec); System.exit(2); }
                final boolean self = m[2].equals("self");
                final String icon = self ? SelfIcon.uri(SelfIcon.DEFAULT_FILL, SelfIcon.DEFAULT_STROKE) : m[2];
                final int color = m.length == 4 ? (int) Long.parseLong(m[3], 16) : 0xFFFFFFFF;
                final MapMarkers mm = markers;
                final String uid = "marker-" + (n++), label = "MARKER-" + n;
                final Runnable put = () -> mm.put(uid, Double.parseDouble(m[0]), Double.parseDouble(m[1]), Double.NaN, icon,
                        color, self ? SelfIcon.WIDTH : MapMarkers.ICON_SIZE, self ? SelfIcon.HEIGHT : MapMarkers.ICON_SIZE,
                        Double.NaN, label);
                put.run();
                puts.put(uid, put);
            }
            for (LineSpec l : lineSpecs) {
                final MapMarkers mm = markers;
                final String uid = "line-" + (n++);
                final Runnable put = () -> mm.putLine(uid, l.latLons(), l.color(), LineSpec.WIDTH, MapMarkers.STYLE_SOLID,
                        false, l.label());
                put.run();
                puts.put(uid, put);
            }
            for (PolylineSpec l : polylineSpecs) {
                final MapMarkers mm = markers;
                final String uid = "line-" + (n++);
                final Runnable put = () -> mm.putLine(uid, l.latLons(), l.color(), l.width(), l.style(), false, null);
                put.run();
                puts.put(uid, put);
            }
            System.out.printf("render-smoke: %d marker(s) and line(s)%n", markers.count());
        }
        if (frame == null && !Double.isNaN(atLat) && !Double.isNaN(res))   // --at and --res frame on their own
            frame = new Envelope(atLon, atLat, 0, atLon, atLat, 0);
        if (frame != null) {
            Envelope b = frame;
            double clat = Double.isNaN(atLat) ? (b.minY + b.maxY) / 2 : atLat;
            double clon = Double.isNaN(atLon) ? (b.minX + b.maxX) / 2 : atLon;
            if (Double.isNaN(res)) {
                // metres spanned by the bounds (+20% margin) over the pbuffer's smaller side
                double mPerDegLat = 111320d, mPerDegLon = 111320d * Math.cos(Math.toRadians(clat));
                double spanM = Math.max((b.maxY - b.minY) * mPerDegLat, (b.maxX - b.minX) * mPerDegLon) * 1.2;
                res = Math.max(spanM / Math.min(w, h), 0.5);
            }
            view.lookAt(new GeoPoint(clat, clon), res, 0d, tilt, false);
            System.out.printf("render-smoke: camera (%.5f, %.5f) @ %.2f m/px, tilt %.0f deg%n", clat, clon, res, tilt);
        }

        int glErrors = 0;
        long t0 = System.nanoTime();
        int rendered = 0;
        // Layers load asynchronously: keep pumping frames until settleMs has
        // elapsed (and at least `frames` frames have run). That floor alone
        // raced the layer query on a loaded hosted runner (2026-11-05: 6
        // frames at ~520 ms/frame checked out with content=0 where the same
        // commit had passed 25 minutes earlier), so with content attached the
        // readback is polled as frames run and rendering continues — up to a
        // generous cap — until content pixels have actually appeared.
        // elevation is content too: the terrain renderer loads its tiles asynchronously
        // and so are markers: their icons load on the engine's loader threads
        final boolean hasOverlays = overlaysHeld || !overlayAdds.isEmpty() || !geoPackageImports.isEmpty();
        boolean hasContent = !layers.isEmpty() || !basemaps.isEmpty() || terrainExpected || !markerSpecs.isEmpty()
                || !lineSpecs.isEmpty() || !polylineSpecs.isEmpty() || hasOverlays;
        boolean overlaysAdded = true;
        long deadline = System.currentTimeMillis() + (hasContent ? settleMs : 0);
        // the DTED watcher scans every 10 s and stays quiet on its first scan
        long cap = System.currentTimeMillis() + (hasContent ? Math.max(settleMs * 5, 15000) : 0)
                + (dtedAdds.isEmpty() ? 0 : settleMs + 40000);
        boolean dtedCopied = dtedAdds.isEmpty();
        // #340 diagnostic: when the cell landed and the watcher reported it,
        // and whether the terrain's version moved after that
        int dtedCopiedFrame = -1, dtedReportFrame = -1, terrainVersionAtReport = -1, lastTerrainChangeFrame = -1;
        int terrainVersion = view.getTerrainVersion();
        boolean contentSeen = !hasContent;
        for (int i = 0; i < frames || System.currentTimeMillis() < deadline
                || (!contentSeen && System.currentTimeMillis() < cap); i++) {
            ctx.pump();
            // --add-dted: an import lands once the map has settled without it,
            // so the terrain already holds flat tiles there
            if (!dtedCopied && System.currentTimeMillis() >= deadline) {
                for (String[] add : dtedAdds) copyDted(new File(add[0]), new File(new File(atakDir, AtakDted.DIRECTORY), add[1]));
                dtedCopied = true;
                dtedCopiedFrame = rendered;
            }
            if (resizeW > 0 && rendered == 1) {       // mid-run resize (M3.1)
                if (windowMode) {
                    // The host resizes its layer first, the way a user drag
                    // would; the drawableSize read-back is the host's truth,
                    // and ctx.resize() below proves EGL tracks the layer.
                    // --resize-race: the drag has moved the layer on past the
                    // size the render thread is about to ask for
                    if (!WindowHost.resizeWindow(layerPtr, layerW, layerH)) {
                        System.err.println("render-smoke: FAIL: host resize refused: " + WindowHost.getError());
                        System.exit(1);
                    }
                    final long truth = WindowHost.drawableSize(layerPtr);
                    hostTruthOk = WindowHost.widthOf(truth) == layerW && WindowHost.heightOf(truth) == layerH;
                    if (!hostTruthOk) {
                        System.err.println("render-smoke: FAIL: host layer drawableSize is "
                                + WindowHost.widthOf(truth) + "x" + WindowHost.heightOf(truth)
                                + ", expected " + layerW + "x" + layerH);
                        System.exit(1);
                    }
                }
                if (!ctx.resize(resizeW, resizeH)) {
                    System.err.println("render-smoke: FAIL: resize refused: "
                            + NativeEgl.getString(NativeEgl.STR_LAST_ERROR));
                    System.exit(1);
                }
                // the host's queued resize to the layer's size: a no-op now
                if (raceW > 0 && !ctx.resize(raceW, raceH)) {
                    System.err.println("render-smoke: FAIL: the queued resize refused: "
                            + NativeEgl.getString(NativeEgl.STR_LAST_ERROR));
                    System.exit(1);
                }
                px = ctx.readbackBuffer();            // re-ask: new size, new buffer
                w = ctx.getWidth(); h = ctx.getHeight();
                System.out.printf("render-smoke: resized to %dx%d, listener saw %dx%d%n",
                        w, h, seenSize[0], seenSize[1]);
                if (windowMode)
                    System.out.println("render-smoke: host layer drawableSize matches the resize");
            }
            view.render();
            NativeEgl.finish();
            rendered++;
            if (!dtedAdds.isEmpty()) {
                final int v = view.getTerrainVersion();
                if (v != terrainVersion) {
                    terrainVersion = v;
                    lastTerrainChangeFrame = rendered;
                }
                if (dtedReportFrame < 0 && atakDted.changes() > 0) {
                    dtedReportFrame = rendered;
                    terrainVersionAtReport = v;
                }
            }
            if (rendered == 1 && overlays != null) {   // --add-overlay: while the map runs, as the app adds
                for (String spec : overlayAdds) {
                    final int comma = spec.lastIndexOf(',');
                    final File f = new File(comma < 0 ? spec : spec.substring(0, comma));
                    final boolean ok = overlays.add(f, comma < 0 ? "ogr" : spec.substring(comma + 1));
                    System.out.println("render-smoke: overlay " + f.getName() + (ok ? " added; rows " + describeRoots(overlays) : " NOT added"));
                    overlaysAdded &= ok;
                }
                for (File f : geoPackageImports) {
                    final String result = geoPackages.importData(f, false);
                    System.out.println("render-smoke: geopackage " + f.getName() + " " + result + "; rows "
                            + describeRoots(geoPackages.roots(Double.NaN, Double.NaN, Double.NaN, Double.NaN)));
                    overlaysAdded &= !GeoPackages.FAILURE.equals(result);
                }
                for (File f : treePrints) printTree(ctx, overlays, f);
                for (String terms : featureFinds)
                    System.out.println("render-smoke: found \"" + terms + "\": "
                            + names(overlays.find(null, terms, Double.NaN, Double.NaN, Double.NaN, Double.NaN)));
            }
            int err;
            while ((err = NativeEgl.getGlError()) != 0) {
                glErrors++;
                if (glErrors <= 10) System.err.printf("render-smoke: frame %d GL error 0x%04x%n", i, err);
            }
            if (hasContent) {
                if (rendered % 4 == 0)      // poll: has the async content landed?
                    contentSeen = NativeEgl.readPixels(px) && countNonClear(px, w, h)
                            >= ContentGate.requiredPixels(w, h, !layers.isEmpty() || hasOverlays, !basemaps.isEmpty())
                            && (terrainHeight != null ? terrainHeight.holds(view, w, h)
                                    : !terrainExpected || ElevationChecks.terrainUnderRays(view, w, h))
                            && (dtedAdds.isEmpty() || atakDted.changes() > 0);
                try { Thread.sleep(16); } catch (InterruptedException e) { break; }
            }
            if (windowMode) {
                // Present after the poll read: once a frame is presented its
                // back buffer's contents are undefined, so nothing reads it
                // past this point.
                if (NativeEgl.swap()) presented++; else swapFails++;
            }
        }
        frames = rendered;
        double msPerFrame = (System.nanoTime() - t0) / 1e6 / frames;

        // A presented back buffer's contents are undefined — redraw before
        // the final readback (not counted as a frame; nothing is presented).
        if (windowMode) { view.render(); NativeEgl.finish(); }
        boolean readOk = NativeEgl.readPixels(px);
        long sentinel = countColour(px, w, h, 255, 0, 255);
        long content = countNonClear(px, w, h);
        int cx = ((h / 2) * w + w / 2) * 4;
        System.out.printf("render-smoke: %d frames, %.1f ms/frame (incl. glFinish), glErrors=%d%n", frames, msPerFrame, glErrors);
        if (windowMode)
            System.out.printf("render-smoke: presented %d frame(s), %d failed present(s)%n", presented, swapFails);
        System.out.printf("render-smoke: sentinel pixels left=%d/%d content pixels=%d centre=(%d,%d,%d,%d)%n",
                sentinel, (long) w * h, content, px.get(cx) & 0xff, px.get(cx + 1) & 0xff, px.get(cx + 2) & 0xff, px.get(cx + 3) & 0xff);

        boolean expectationsHold = true;
        for (PixelExpectation e : expectations)
            expectationsHold &= e.check(view, px, w, h);
        for (RunExpectation r : runs)
            expectationsHold &= r.check(view, px, w, h);
        final com.atakmap.map.MapSceneModel scene =
                view.getMapSceneModel(false, com.atakmap.map.MapRenderer3.DisplayOrigin.UpperLeft);
        boolean picksHold = true;
        for (PickExpectation p : picks)
            picksHold &= p.check(scene, markers);
        if (!featureHits.isEmpty()) {
            final FeatureHits hits = new FeatureHits(overlays, geoPackages);
            if (!settleHits(ctx, view, scene, hits, featureHits)) System.exit(1);
            for (double[] at : featureHits) printHit(view, ctx, scene, hits, at[0], at[1]);
        }
        for (String[] e : metadataEntries) printMetadataEntry(e[0], e[1]);
        for (String[] q : accessRows) printAccessRows(q[0], q[1]);
        if (registerMvt && !featureParses.isEmpty()) registerMvt();
        for (String[] q : featureParses) printFeatureParses(q[0], q[1]);
        boolean heightsHold = true;
        for (ElevationChecks.Height e : heights)
            heightsHold &= e.check();
        final boolean terrainHolds = terrainHeight != null ? terrainHeight.check(view, w, h)
                : !terrainExpected || ElevationChecks.terrainDrawn(view, w, h);
        final boolean dtedReported = dtedAdds.isEmpty() || atakDted.changes() > 0;
        // #340: a live leg's flat terrain, while the view still runs
        if (!terrainHolds && !dtedAdds.isEmpty()) {
            System.out.println("render-smoke: #340: cell copied at frame " + dtedCopiedFrame
                    + ", watcher reported at frame " + dtedReportFrame + " of " + frames
                    + "; terrain version " + terrainVersionAtReport + " at the report, " + terrainVersion
                    + " at the end, last changed at frame " + lastTerrainChangeFrame);
            ElevationChecks.reportRendererSource("render-smoke", view,
                    view.getControl(com.atakmap.map.layer.control.ElevationSourceControl.class), w, h);
        }
        if (atakDted != null)
            System.out.println("render-smoke: DTED watcher reported " + atakDted.changes() + " change(s)"
                    + (atakDted.changes() > 0 ? " to " + atakDted.listenersReached() + " listener(s)" : ""));

        // --hide: the items leave the map, then come back as they were
        boolean hideHolds = true;
        if (!hides.isEmpty() && markers != null) {
            for (String uid : hides) markers.remove(uid);
            glErrors += renderFor(ctx, view, frames, settleMs);
            readOk &= NativeEgl.readPixels(px);
            System.out.println("render-smoke: hidden " + String.join(", ", hides));
            for (RunExpectation r : hiddenRuns)
                hideHolds &= r.check(view, px, w, h);
            for (String uid : hides) {
                final Runnable put = puts.get(uid);
                if (put != null) put.run();
            }
            glErrors += renderFor(ctx, view, frames, settleMs);
            readOk &= NativeEgl.readPixels(px);
            System.out.println("render-smoke: shown again " + String.join(", ", hides));
            for (RunExpectation r : runs)
                hideHolds &= r.check(view, px, w, h);
        }

        // --remove-overlay: the files leave the store, and their features the map
        boolean removeHolds = true;
        if ((!overlayRemoves.isEmpty() || !geoPackageDeletes.isEmpty() || !featureDeletes.isEmpty())
                && overlays != null) {
            for (File f : overlayRemoves) overlays.remove(f);
            for (String name : featureDeletes)
                for (long fid : featureIds(overlays, name)) {
                    overlays.deleteFeature(fid);
                    System.out.println("render-smoke: deleted feature " + name + " (" + fid + ")");
                }
            for (File f : geoPackageDeletes) geoPackages.deleteData(f);
            glErrors += renderFor(ctx, view, frames, settleMs);
            readOk &= NativeEgl.readPixels(px);
            System.out.println("render-smoke: overlays removed; the store holds " + describeOverlays(overlays)
                    + "; GeoPackage rows " + describeRoots(geoPackages.roots(Double.NaN, Double.NaN, Double.NaN, Double.NaN)));
            for (RunExpectation r : removedRuns)
                removeHolds &= r.check(view, px, w, h);
        }

        // --hide-overlay / --show-overlay: the File Overlays eye, kept in the store
        boolean overlayHideHolds = true;
        if ((!overlayShows.isEmpty() || !geoPackageHides.isEmpty() || !featureHides.isEmpty()) && overlays != null) {
            for (java.util.Map.Entry<File, Boolean> e : overlayShows.entrySet())
                overlays.setVisible(e.getKey(), null, e.getValue());
            for (String name : featureHides)
                for (long fid : featureIds(overlays, name)) {
                    overlays.setFeatureVisible(fid, false);
                    System.out.println("render-smoke: hid feature " + name + " (" + fid + ")");
                }
            for (File f : geoPackageHides) geoPackages.setVisible(f, null, false);
            glErrors += renderFor(ctx, view, frames, settleMs);
            readOk &= NativeEgl.readPixels(px);
            System.out.println("render-smoke: overlay visibility set; the rows are " + describeRoots(overlays));
            for (RunExpectation r : hiddenOverlayRuns)
                overlayHideHolds &= r.check(view, px, w, h);
        }

        // --edit: the style editor's changes, written to the store
        boolean editHolds = true;
        if (!featureEdits.isEmpty() && overlays != null) {
            for (String[] e : featureEdits) editHolds &= edit(overlays, e);
            glErrors += renderFor(ctx, view, frames, settleMs);
            readOk &= NativeEgl.readPixels(px);
            for (RunExpectation r : editedRuns)
                editHolds &= r.check(view, px, w, h);
        }

        if (out != null) {
            try {
                if (out.toLowerCase().endsWith(".png")) writePng(out, px, w, h); else writePpm(out, px, w, h);
                System.out.println("render-smoke: wrote " + out);
            } catch (IOException e) { System.err.println("render-smoke: image write failed: " + e); }
        }

        if (elevationHandler != null) elevationHandler.stop();
        view.stop();
        view.release();
        globe.dispose();
        // before exit, or C++ static teardown crashes (ElevationSources.detach, G2 trap #73)
        for (com.atakmap.map.elevation.ElevationSource e : attached) ElevationSources.detach(e);
        if (atakDted != null) atakDted.close();
        if (store != null) store.close();
        if (overlays != null) overlays.dispose();
        if (geoPackages != null) geoPackages.dispose();
        if (rasterStore != null) rasterStore.dispose();
        NativeEgl.release();
        NativeEgl.destroy();
        if (windowMode && layerPtr != 0) WindowHost.close(layerPtr);

        boolean resizeSeen = resizeW <= 0 || (seenSize[0] == layerW && seenSize[1] == layerH);
        if (!resizeSeen)
            System.err.println("render-smoke: FAIL: resize listener saw " + seenSize[0] + "x" + seenSize[1]
                    + ", expected " + layerW + "x" + layerH);
        boolean windowOk = !windowMode || (hostTruthOk && presented > 0 && swapFails == 0);
        if (windowMode && presented == 0)
            System.err.println("render-smoke: FAIL: no frame was ever presented");
        if (windowMode && swapFails > 0)
            System.err.println("render-smoke: FAIL: " + swapFails + " of " + (presented + swapFails) + " presents failed");
        final long required = ContentGate.requiredPixels(w, h, !layers.isEmpty() || hasOverlays, !basemaps.isEmpty());
        boolean pass = readOk && glErrors == 0 && sentinel == 0 && resizeSeen
                && content >= required && windowOk && expectationsHold && picksHold && heightsHold && terrainHolds
                && dtedReported                && hideHolds && overlaysAdded && removeHolds && overlayHideHolds && editHolds;
        if (content < required)
            System.err.println("render-smoke: FAIL: " + ContentGate.failure(content, required, w, h, !basemaps.isEmpty()));
        if (!expectationsHold)
            System.err.println("render-smoke: FAIL: a pixel over a known ground point has the wrong colour (--expect)");
        if (!hideHolds)
            System.err.println("render-smoke: FAIL: a hidden item's pixels didn't go, or didn't come back (--hide)");
        if (!overlaysAdded)
            System.err.println("render-smoke: FAIL: no provider took an --add-overlay file");
        if (!removeHolds)
            System.err.println("render-smoke: FAIL: a removed overlay's pixels are still there (--remove-overlay)");
        if (!overlayHideHolds)
            System.err.println("render-smoke: FAIL: an overlay's pixels don't match its visibility (--hide-overlay)");
        if (!editHolds)
            System.err.println("render-smoke: FAIL: an edit didn't open, or its pixels are wrong (--edit)");
        if (!picksHold)
            System.err.println("render-smoke: FAIL: a click came back as the wrong place or marker (--expect-ground, --expect-marker)");
        if (!heightsHold)
            System.err.println("render-smoke: FAIL: a height at a known point is wrong (--expect-height)");
        if (!dtedReported)
            System.err.println("render-smoke: FAIL: the DTED watcher never reported the added cells (--add-dted)");
        if (!terrainHolds)
            System.err.println(terrainHeight != null
                    ? "render-smoke: FAIL: the terrain mesh isn't at the expected height (--expect-terrain-height)"
                    : "render-smoke: FAIL: the terrain renderer did not draw the elevation (ray casts missed the terrain mesh)");
        System.out.println(pass ? "render-smoke: PASS" : "render-smoke: FAIL");
        System.exit(pass ? 0 : 1);
    }

    /** {@code --add-dted}: FILE copied to its place under DTED/, its directories made. */
    private static void copyDted(File from, File to) {
        try {
            java.nio.file.Files.createDirectories(to.toPath().getParent());
            java.nio.file.Files.copy(from.toPath(), to.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
            System.out.println("render-smoke: DTED " + from.getName() + " added as " + to);
        } catch (java.io.IOException e) {
            System.err.println("render-smoke: can't add DTED " + from + ": " + e);
            System.exit(2);
        }
    }

    /** The store's files by name and type, for the log: "line.kml (kml)", or "nothing". */
    private static String describeOverlays(OverlayStore o) {
        final String[] f = o.files();
        if (f.length == 0) return "nothing";
        final StringBuilder sb = new StringBuilder();
        for (int i = 0; i + 1 < f.length; i += 2)
            sb.append(i == 0 ? "" : ", ").append(new File(f[i]).getName()).append(" (").append(f[i + 1]).append(')');
        return sb.toString();
    }

    /**
     * {@code --print-tree}: the file's rows, every folder opened, one line
     * each, indented by depth: "folder NAME shown|hidden CHILD/DESCENDANT"
     * or "feature NAME shown|hidden|- point|shape [icon URI [(WxH)]]", a
     * zip:// or http(s):// icon with its size as the Overlay Manager reads it.
     */
    private static void printTree(EglRenderContext ctx, OverlayStore o, File file) {
        final String[] r = o.roots();
        for (int i = 0; i + OverlayStore.ROOT_FIELDS <= r.length; i += OverlayStore.ROOT_FIELDS) {
            if (!file.getAbsolutePath().equals(r[i])) continue;
            System.out.println("render-smoke: tree " + file.getName() + ": folder " + r[i + 2]
                    + ("1".equals(r[i + 3]) ? " shown " : " hidden ") + r[i + 4] + "/" + r[i + 5]);
            printTree(ctx, o, file, new String[] {r[i + 2]}, "  ");
        }
    }

    private static void printTree(EglRenderContext ctx, OverlayStore o, File file, String[] trail, String indent) {
        final String[] c = o.children(file, trail, Double.NaN, Double.NaN);
        for (int i = 0; i + FeatureSetRoots.CHILD_FIELDS <= c.length; i += FeatureSetRoots.CHILD_FIELDS) {
            if ("folder".equals(c[i])) {
                System.out.println("render-smoke: tree " + file.getName() + ": " + indent + "folder " + c[i + 1]
                        + ("1".equals(c[i + 3]) ? " shown " : " hidden ") + c[i + 4] + "/" + c[i + 5]);
                final String[] below = java.util.Arrays.copyOf(trail, trail.length + 1);
                below[trail.length] = c[i + 1];
                printTree(ctx, o, file, below, indent + "  ");
            } else {
                System.out.println("render-smoke: tree " + file.getName() + ": " + indent + "feature " + c[i + 1]
                        + ("1".equals(c[i + 3]) ? " shown" : "0".equals(c[i + 3]) ? " hidden" : " -")
                        + ("1".equals(c[i + 6]) ? " point" : " shape")
                        + (c[i + 4].isEmpty() ? "" : " icon " + c[i + 4] + iconSize(ctx, c[i + 4])));
            }
        }
    }

    /**
     * For a zip:// icon, what EngineBridge.zipEntry reads of it; for an
     * http(s):// one, what RemoteIcons loads (waited for): " (WxH)", or
     * " (unreadable)"; else "".
     */
    private static String iconSize(EglRenderContext ctx, String uri) {
        final byte[] bytes;
        if (uri.startsWith("zip:")) bytes = mactak.engine.EngineBridge.zipEntry(uri);
        else if (RemoteIcons.isRemote(uri)) bytes = RemoteIcons.load(ctx, uri);
        else return "";
        try {
            final java.awt.image.BufferedImage image = bytes == null ? null
                    : javax.imageio.ImageIO.read(new java.io.ByteArrayInputStream(bytes));
            return image == null ? " (unreadable)" : " (" + image.getWidth() + "x" + image.getHeight() + ")";
        } catch (IOException e) {
            return " (unreadable)";
        }
    }

    /** "LAT,LON" as two doubles. */
    private static double[] parseLatLon(String spec) {
        final String[] p = spec.split(",");
        if (p.length != 2) throw new IllegalArgumentException("want LAT,LON: " + spec);
        return new double[] {Double.parseDouble(p[0].trim()), Double.parseDouble(p[1].trim())};
    }

    /**
     * {@code --hit-feature}: the feature a click on (lat, lon)'s pixel picks
     * (FeatureHits, as WindowApp.featureAt): "render-smoke: hit LAT,LON:
     * NAME (STORE) title T, set S, file F, editable 0|1", then
     * "render-smoke: html ..." on one line; or "... none".
     */
    private static void printHit(GLMapView view, EglRenderContext ctx, com.atakmap.map.MapSceneModel scene,
                                 FeatureHits hits, double lat, double lon) {
        final GeoPoint geo = new GeoPoint(lat, lon);
        final android.graphics.PointF at = scene.forward(geo, (android.graphics.PointF) null);
        final FeatureHits.Hit hit = at == null ? null
                : hits.top(view, ctx, at.x, at.y, geo);
        final String[] d = hit == null ? null : hits.details(hit);
        final String where = "render-smoke: hit " + lat + "," + lon + ": ";
        if (d == null) {
            System.out.println(where + "none");
            return;
        }
        final int m = 2 + FeatureSetRoots.CHILD_FIELDS;
        System.out.println(where + d[3] + " (" + d[0] + ") title " + d[m] + ", set " + d[m + 3] + ", file "
                + (d[m + 4].isEmpty() ? "-" : new File(d[m + 4]).getName()) + ", editable " + d[m + 5]);
        System.out.println("render-smoke: html " + d[m + 1].replace("\n", "\\n"));
    }

    /**
     * {@code --metadata-entry FILE URL}: what a feature's Metadata tab gets
     * for a request (EngineBridge.metadataEntry, 5.5's
     * shouldInterceptRequest): "render-smoke: metadata-entry NAME URL: N
     * bytes", or "... none" when the web view loads the app's asset instead.
     */
    private static void printMetadataEntry(String file, String url) {
        final byte[] bytes = mactak.engine.EngineBridge.metadataEntry(file, url);
        System.out.println("render-smoke: metadata-entry " + new File(file).getName() + " " + url + ": "
                + (bytes == null ? "none" : bytes.length + " bytes"));
    }

    /**
     * {@code --access-rows FILE TABLE}: the DRW and LPT resolvers' check
     * (EngineBridge.msAccessHasRows): "render-smoke: access-rows NAME TABLE:
     * yes" or "... no".
     */
    private static void printAccessRows(String file, String table) {
        final boolean rows = mactak.engine.EngineBridge.msAccessHasRows(file, table);
        System.out.println("render-smoke: access-rows " + new File(file).getName() + " " + table + ": "
                + (rows ? "yes" : "no"));
    }

    /**
     * {@code --register-mvt}: the MVT gate's control leg registers the
     * engine's "MVT" provider, which 5.5 never does, to show the fixture is
     * a vector MBTiles the engine would read. takkernel deprecates the class
     * (6.11.0, "Obsolete legacy MVTFeatureDataSource").
     */
    @SuppressWarnings("deprecation")
    private static void registerMvt() {
        com.atakmap.map.layer.feature.FeatureDataSourceContentFactory.register(
                new com.atakmap.map.formats.mapbox.MvtFeatureDataSource());
        System.out.println("render-smoke: registered MvtFeatureDataSource (5.5 doesn't)");
    }

    /**
     * {@code --feature-parses FILE HINT}: the MVT resolvers' check
     * (EngineBridge.featureContentParses): "render-smoke: feature-parses NAME
     * HINT: yes" or "... no".
     */
    private static void printFeatureParses(String file, String hint) {
        final boolean parses = mactak.engine.EngineBridge.featureContentParses(file, hint);
        System.out.println("render-smoke: feature-parses " + new File(file).getName() + " " + hint + ": "
                + (parses ? "yes" : "no"));
    }

    /** The names of the feature rows {@code r}, in order: "a, b", or "none". */
    private static String names(String[] r) {
        final java.util.List<String> out = new java.util.ArrayList<>();
        for (int i = 0; i + FeatureSetRoots.CHILD_FIELDS <= r.length; i += FeatureSetRoots.CHILD_FIELDS)
            out.add(r[i + 1]);
        return out.isEmpty() ? "none" : String.join(", ", out);
    }

    /** The ids of the store's features named exactly {@code name}. */
    /**
     * {@code --edit KIND TARGET WHAT VALUE}: opens the editor as the app
     * does ({@link OverlayStore#editRequests}), prints its state, makes the
     * change and waits for it to reach the store, then prints the state
     * again: "render-smoke: edit TARGET: flags F button B icon U thickness T
     * opacity O palette P", or "... can't open". False when it can't.
     */
    private static boolean edit(OverlayStore o, String[] e) {
        final String kind = e[0], target = e[1], what = e[2], value = e[3];
        final java.util.List<String> spec = new java.util.ArrayList<>();
        switch (kind) {
            case "feature":
                for (long fid : featureIds(o, target)) { spec.add("feature"); spec.add(Long.toString(fid)); }
                break;
            case "row": {
                final int colon = target.lastIndexOf(':');
                final String[] trail = target.substring(colon + 1).split("/");
                spec.add("row");
                spec.add(target.substring(0, colon));
                spec.add(Integer.toString(trail.length));
                java.util.Collections.addAll(spec, trail);
                break;
            }
            case "type": spec.add("type"); spec.add(target); break;
            default: throw new IllegalArgumentException("--edit: unknown kind " + kind);
        }
        final String name = new File(target).getName();
        final java.util.List<FeatureEdits.Request> requests = o.editRequests(spec.toArray(new String[0]));
        final java.util.concurrent.Semaphore written = new java.util.concurrent.Semaphore(0);
        final FeatureEdits.Session s = requests == null ? null : FeatureEdits.Session.open(requests, written::release);
        if (s == null) {
            System.out.println("render-smoke: edit " + name + ": can't open");
            return false;
        }
        System.out.println("render-smoke: edit " + name + ": " + describeEdit(s.state()));
        switch (what) {
            case "thickness": s.thickness(Integer.parseInt(value)); break;
            case "opacity": s.opacity(Integer.parseInt(value)); break;
            case "color": s.color(Integer.parseUnsignedInt(value, 16)); break;
            case "icon": s.icon(value); break;
            default: throw new IllegalArgumentException("--edit: unknown change " + what);
        }
        boolean done;
        try {
            done = written.tryAcquire(30, java.util.concurrent.TimeUnit.SECONDS);
        } catch (InterruptedException ie) {
            Thread.currentThread().interrupt();
            done = false;
        }
        s.close();
        System.out.println("render-smoke: edit " + name + " " + what + " " + value + (done ? "" : " (not written)")
                + ": " + describeEdit(s.state()));
        return done;
    }

    private static String describeEdit(String[] st) {
        return "flags " + st[0] + " button " + Integer.toHexString(Integer.parseUnsignedInt(st[1]))
                + " icon " + (st[2].isEmpty() ? "-" : st[2]) + " thickness " + st[3] + " opacity " + st[4]
                + " palette " + Integer.toHexString(Integer.parseUnsignedInt(st[5]));
    }

    private static java.util.List<Long> featureIds(OverlayStore o, String name) {
        final String[] r = o.find(null, name, Double.NaN, Double.NaN, Double.NaN, Double.NaN);
        final java.util.List<Long> ids = new java.util.ArrayList<>();
        for (int i = 0; i + FeatureSetRoots.CHILD_FIELDS <= r.length; i += FeatureSetRoots.CHILD_FIELDS)
            if (name.equals(r[i + 1])) ids.add(Long.parseLong(r[i + 2]));
        return ids;
    }

    /** The File Overlays rows for the log: "line.kml: Folder shown 1/3 items", or "none". */
    private static String describeRoots(OverlayStore o) { return describeRoots(o.roots()); }

    private static String describeRoots(String[] r) {
        if (r.length == 0) return "none";
        final StringBuilder sb = new StringBuilder();
        for (int i = 0; i + OverlayStore.ROOT_FIELDS <= r.length; i += OverlayStore.ROOT_FIELDS)
            sb.append(i == 0 ? "" : ", ").append(new File(r[i]).getName()).append(": ").append(r[i + 2])
              .append("1".equals(r[i + 3]) ? " shown " : " hidden ").append(r[i + 4]).append('/').append(r[i + 5])
              .append(" items");
        return sb.toString();
    }

    /** --hit-feature: unchanged raw hits for this long, and this many polls, before the clicks. */
    private static final long HITS_STEADY_MS = 1500;
    private static final int HITS_STEADY_POLLS = 3;
    /** --hit-feature: and no longer than this for them to settle. */
    private static final long HITS_SETTLE_CAP_MS = 30000;

    /**
     * {@code --hit-feature}: keeps rendering until every store's raw hits at
     * the points have stayed the same for {@link #HITS_STEADY_MS} and
     * {@link #HITS_STEADY_POLLS} polls of 4 frames (a slow runner draws a
     * frame in ~500 ms). A
     * renderer hit-tests the batch of its last feature query, so on a slow
     * runner (a few frames in the settle) a click could find a store not
     * drawn yet, or lines hit as a batch queried before the camera settled
     * left them (2026-12-05, CI). False, with a FAIL line, when they never
     * settle.
     */
    private static boolean settleHits(EglRenderContext ctx, GLMapView view, com.atakmap.map.MapSceneModel scene,
                                      FeatureHits hits, java.util.List<double[]> points) {
        final java.util.List<float[]> pixels = new java.util.ArrayList<>();
        final java.util.List<GeoPoint> geos = new java.util.ArrayList<>();
        for (double[] p : points) {
            final GeoPoint geo = new GeoPoint(p[0], p[1]);
            final android.graphics.PointF at = scene.forward(geo, (android.graphics.PointF) null);
            pixels.add(at == null ? new float[] {Float.NaN, Float.NaN} : new float[] {at.x, at.y});
            geos.add(geo);
        }
        final long start = System.currentTimeMillis();
        String last = hits.rawHits(view, ctx, pixels, geos);
        long since = start;
        int frames = 0, steady = 0;
        while (System.currentTimeMillis() - since < HITS_STEADY_MS || steady < HITS_STEADY_POLLS) {
            if (System.currentTimeMillis() - start > HITS_SETTLE_CAP_MS) {
                System.out.println("render-smoke: FAIL: the feature hits didn't settle in "
                        + HITS_SETTLE_CAP_MS / 1000 + " s (--hit-feature)");
                return false;
            }
            renderFor(ctx, view, 4, 0);
            frames += 4;
            final String now = hits.rawHits(view, ctx, pixels, geos);
            if (now.equals(last)) {
                steady++;
            } else {
                last = now;
                since = System.currentTimeMillis();
                steady = 0;
            }
        }
        System.out.println("render-smoke: feature hits settled after " + frames + " more frame(s)");
        return true;
    }

    /**
     * Renders at least {@code frames} frames and for at least {@code ms}
     * (icons load on the engine's loader threads); the GL errors seen.
     */
    private static int renderFor(EglRenderContext ctx, GLMapView view, int frames, long ms) {
        int errors = 0;
        final long deadline = System.currentTimeMillis() + ms;
        for (int i = 0; i < frames || System.currentTimeMillis() < deadline; i++) {
            ctx.pump();
            view.render();
            NativeEgl.finish();
            while (NativeEgl.getGlError() != 0) errors++;
            try { Thread.sleep(16); } catch (InterruptedException e) { break; }
        }
        return errors;
    }

    private static Envelope union(Envelope a, Envelope b) {
        return new Envelope(Math.min(a.minX, b.minX), Math.min(a.minY, b.minY), 0, Math.max(a.maxX, b.maxX), Math.max(a.maxY, b.maxY), 0);
    }

    /** Pixels that are neither the sentinel nor the engine's black clear. */
    private static long countNonClear(ByteBuffer px, int w, int h) {
        long n = 0;
        for (int i = 0; i < w * h * 4; i += 4) {
            int r = px.get(i) & 0xff, g = px.get(i + 1) & 0xff, b = px.get(i + 2) & 0xff;
            boolean black = r < 8 && g < 8 && b < 8;
            boolean magenta = r == 255 && g == 0 && b == 255;
            if (!black && !magenta) n++;
        }
        return n;
    }

    private static long countColour(ByteBuffer px, int w, int h, int r, int g, int b) {
        long n = 0;
        for (int i = 0; i < w * h * 4; i += 4) {
            if ((px.get(i) & 0xff) == r && (px.get(i + 1) & 0xff) == g && (px.get(i + 2) & 0xff) == b) n++;
        }
        return n;
    }

    private static void writePng(String path, ByteBuffer px, int w, int h) throws IOException {
        java.awt.image.BufferedImage img = new java.awt.image.BufferedImage(w, h, java.awt.image.BufferedImage.TYPE_INT_RGB);
        for (int y = 0; y < h; y++) {                      // GL rows are bottom-up
            for (int x = 0; x < w; x++) {
                int i = ((h - 1 - y) * w + x) * 4;
                img.setRGB(x, y, ((px.get(i) & 0xff) << 16) | ((px.get(i + 1) & 0xff) << 8) | (px.get(i + 2) & 0xff));
            }
        }
        if (!javax.imageio.ImageIO.write(img, "png", new File(path))) throw new IOException("no PNG writer");
    }

    private static void writePpm(String path, ByteBuffer px, int w, int h) throws IOException {
        try (OutputStream os = new FileOutputStream(path)) {
            os.write(("P6\n" + w + " " + h + "\n255\n").getBytes("US-ASCII"));
            byte[] row = new byte[w * 3];
            for (int y = h - 1; y >= 0; y--) {            // GL rows are bottom-up
                for (int x = 0; x < w; x++) {
                    int i = (y * w + x) * 4;
                    row[x * 3] = px.get(i); row[x * 3 + 1] = px.get(i + 1); row[x * 3 + 2] = px.get(i + 2);
                }
                os.write(row);
            }
        }
    }
}
