package mactak.render;

import com.atakmap.coremap.maps.coords.GeoPoint;
import com.atakmap.map.MapRenderer3;
import com.atakmap.map.elevation.ElevationChunk;
import com.atakmap.map.elevation.ElevationManager;
import com.atakmap.map.elevation.ElevationSource;
import com.atakmap.map.layer.control.ElevationSourceControl;
import com.atakmap.map.layer.feature.geometry.Point;
import com.atakmap.map.layer.raster.osm.OSMUtils;
import com.atakmap.math.PointD;

import java.util.Locale;

/**
 * G2.6's two elevation checks for RenderSmoke.
 *
 * <ul>
 * <li>{@link Height} ({@code --expect-height LAT,LON,M[,msl]}): the engine's
 * height at a point ({@link ElevationManager#getElevation}, above the
 * ellipsoid) must be the expected value. With {@code msl} the expectation is
 * above mean sea level, as DTED stores it, and the engine's geoid height
 * there is added before comparing.</li>
 * <li>{@link #terrainDrawn}: the terrain renderer used the elevation. A ray
 * cast from screen points must hit the terrain mesh, at the engine's height
 * for the point it hit. Without elevation in the renderer the ray hits the
 * bare ellipsoid at height 0.</li>
 * </ul>
 */
final class ElevationChecks {

    private ElevationChecks() { }

    /** Height data: the fixtures are planes, which interpolation reproduces exactly. */
    static final double HEIGHT_TOLERANCE_M = 0.5;
    /** The terrain mesh is a level-of-detail approximation of the data. */
    static final double TERRAIN_TOLERANCE_M = 5d;

    record Height(double lat, double lon, double metres, boolean aboveSeaLevel) {

        static Height parse(String spec) {
            final String[] p = spec.split(",");
            if (p.length < 3 || p.length > 4 || (p.length == 4 && !p[3].equals("msl")))
                throw new IllegalArgumentException("want LAT,LON,METRES[,msl], got " + spec);
            return new Height(Double.parseDouble(p[0]), Double.parseDouble(p[1]), Double.parseDouble(p[2]), p.length == 4);
        }

        /** Prints the comparison; returns whether it holds. */
        boolean check() {
            final double got = ElevationManager.getElevation(lat, lon, null);
            final double want = aboveSeaLevel ? metres + ElevationManager.getGeoidHeight(lat, lon) : metres;
            final boolean ok = !Double.isNaN(got) && Math.abs(got - want) <= HEIGHT_TOLERANCE_M;
            System.out.printf(Locale.US, "render-smoke: height (%.5f, %.5f) = %.3f m, want %.3f m (%s): %s%n",
                    lat, lon, got, want, aboveSeaLevel ? "MSL + geoid" : "ellipsoid", ok ? "ok" : "FAIL");
            return ok;
        }
    }

    /**
     * {@code --expect-terrain-height M[,msl]} (#334): the terrain mesh under
     * the centre must be at M metres, above sea level with {@code msl}. With
     * two elevation sources the mesh follows the renderer's cascade (5.5's
     * ElevationSourcesHandler: DTED before a GeoTIFF) while a height query
     * takes the finest, so this checks the mesh against a known height, not
     * against the query. The same expectation at two zooms proves the mesh
     * takes its heights from one source at every level of detail.
     */
    record TerrainHeight(double metres, boolean aboveSeaLevel) {

        static TerrainHeight parse(String spec) {
            final String[] p = spec.split(",");
            if (p.length > 2 || (p.length == 2 && !p[1].equals("msl")))
                throw new IllegalArgumentException("want METRES[,msl], got " + spec);
            return new TerrainHeight(Double.parseDouble(p[0]), p.length == 2);
        }

        /** Prints the comparison; returns whether it holds. */
        boolean check(MapRenderer3 renderer, int w, int h) {
            return compare(renderer, w, h, true);
        }

        /** {@link #check} without printing: the render loop polls it until the tiles land. */
        boolean holds(MapRenderer3 renderer, int w, int h) {
            return compare(renderer, w, h, false);
        }

        private boolean compare(MapRenderer3 renderer, int w, int h, boolean report) {
            final PointD at = new PointD(w / 2d, h / 2d);
            final GeoPoint hit = GeoPoint.createMutable();
            final MapRenderer3.InverseResult result = renderer.inverse(at, hit, MapRenderer3.InverseMode.RayCast, 0,
                    MapRenderer3.DisplayOrigin.UpperLeft);
            final double want = aboveSeaLevel
                    ? metres + ElevationManager.getGeoidHeight(hit.getLatitude(), hit.getLongitude()) : metres;
            final boolean ok = result == MapRenderer3.InverseResult.TerrainMesh
                    && Math.abs(hit.getAltitude() - want) <= TERRAIN_TOLERANCE_M;
            if (report)
                System.out.printf(Locale.US, "render-smoke: terrain mesh at (%.5f, %.5f): %s at %.2f m, want %.2f m (%s): %s%n",
                        hit.getLatitude(), hit.getLongitude(), result, hit.getAltitude(), want,
                        aboveSeaLevel ? "MSL + geoid" : "ellipsoid", ok ? "ok" : "FAIL");
            return ok;
        }
    }

    /**
     * Ray-cast from the centre and from points a quarter of the height above
     * and below it: each must hit the terrain mesh at the engine's height for
     * that point. Prints each; returns whether all hold.
     */
    static boolean terrainDrawn(MapRenderer3 renderer, int w, int h) {
        return terrainDrawn("render-smoke", renderer, w, h);
    }

    /** {@link #terrainDrawn}, printing under the caller's tag. */
    static boolean terrainDrawn(String tag, MapRenderer3 renderer, int w, int h) {
        return terrainCheck(tag, renderer, w, h, true);
    }

    /** {@link #terrainDrawn} without printing: the render loop polls it until the tiles land. */
    static boolean terrainUnderRays(MapRenderer3 renderer, int w, int h) {
        return terrainCheck(null, renderer, w, h, false);
    }

    /**
     * #340 diagnostic: what the terrain renderer's own elevation source
     * gives under the frame's centre, queried at three tile levels'
     * resolutions. Data here with the mesh still flat means the tiles were
     * not rebuilt; no data means the renderer's source can't see the cell.
     */
    static void reportRendererSource(String tag, MapRenderer3 renderer, ElevationSourceControl control, int w, int h) {
        final GeoPoint at = GeoPoint.createMutable();
        renderer.inverse(new PointD(w / 2d, h / 2d), at, MapRenderer3.InverseMode.RayCast, 0,
                MapRenderer3.DisplayOrigin.UpperLeft);
        final ElevationSource source = control == null ? null : control.getElevationSource();
        if (source == null) {
            System.out.println(tag + ": #340: the renderer has no elevation source set");
            return;
        }
        final StringBuilder levels = new StringBuilder();
        for (int level : new int[] { 8, 12, 14 })
            levels.append(", level ").append(level).append(": ")
                    .append(sample(source, at.getLatitude(), at.getLongitude(), level));
        System.out.printf(Locale.US, "%s: #340: the renderer's source \"%s\" at (%.5f, %.5f)%s%n",
                tag, source.getName(), at.getLatitude(), at.getLongitude(), levels);
    }

    /** One point queried from {@code source} at tile {@code level}'s resolution: chunks found and the first height. */
    private static String sample(ElevationSource source, double lat, double lng, int level) {
        final ElevationSource.QueryParameters params = new ElevationSource.QueryParameters();
        params.spatialFilter = new Point(lng, lat);
        params.targetResolution = OSMUtils.mapnikTileResolution(level);
        int chunks = 0;
        double height = Double.NaN;
        final ElevationSource.Cursor cursor = source.query(params);
        try {
            while (cursor.moveToNext()) {
                chunks++;
                final ElevationChunk chunk = cursor.get();
                if (chunk != null && Double.isNaN(height))
                    height = chunk.sample(lat, lng);
            }
        } finally {
            cursor.close();
        }
        return String.format(Locale.US, "%d chunk(s), %.2f m", chunks, height);
    }

    private static boolean terrainCheck(String tag, MapRenderer3 renderer, int w, int h, boolean report) {
        boolean all = true;
        for (float fy : new float[] { 0.5f, 0.25f, 0.75f }) {
            final PointD at = new PointD(w / 2d, h * fy);
            final GeoPoint hit = GeoPoint.createMutable();
            final MapRenderer3.InverseResult result = renderer.inverse(at, hit, MapRenderer3.InverseMode.RayCast, 0,
                    MapRenderer3.DisplayOrigin.UpperLeft);
            final double ground = ElevationManager.getElevation(hit.getLatitude(), hit.getLongitude(), null);
            final boolean ok = result == MapRenderer3.InverseResult.TerrainMesh
                    && !Double.isNaN(ground) && Math.abs(hit.getAltitude() - ground) <= TERRAIN_TOLERANCE_M;
            if (report)
                System.out.printf(Locale.US, "%s: terrain at pixel (%.0f, %.0f): %s, (%.5f, %.5f) at %.2f m, ground %.2f m: %s%n",
                        tag, at.x, at.y, result, hit.getLatitude(), hit.getLongitude(), hit.getAltitude(), ground, ok ? "ok" : "FAIL");
            all &= ok;
        }
        return all;
    }
}
