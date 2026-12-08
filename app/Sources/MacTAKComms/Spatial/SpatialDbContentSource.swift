// SpatialDbContentSource.swift — the file overlays' content sources (G4.1a),
// ported from ATAK 5.5's com.atakmap.spatial.file: SpatialDbContentSource
// and the eight sources WktMapComponent registers on its one feature store
// (KmlFileSpatialDb, ShapefileSpatialDb, GpxFileSpatialDb, GMLSpatialDb,
// GeoJSONSpatialDb, FalconViewSpatialDb for LPT and DRW, MvtSpatialDb).
//
// A source says which files are its own (processAccept) and which engine
// provider parses them (getProviderHint). The parsing and the features stay
// in the engine (EngineBridge.addOverlay); nothing here reads a feature.
//
// What the overlays/ scan, the importers and the Overlay Manager's File
// Overlays need is here; the rest of 5.5's source (importData's notices,
// its overlay's list and its content handlers) is FileOverlays' (G4.1c).

import Foundation

/// What a content source does with a file in a scan: 5.5's PROCESS_* flags.
public enum ProcessAccept: Equatable, Sendable {
    /// PROCESS_ACCEPT: parse the file.
    case accept
    /// PROCESS_REJECT: leave it.
    case reject
    /// PROCESS_RECURSE: look inside the directory.
    case recurse
}

/// One of WktMapComponent's content sources.
public struct SpatialDbContentSource: Sendable, Equatable {
    /// getType: the feature-set type its provider gives ("kml", "shp", ...).
    public let type: String
    /// getGroupName: the Overlay Manager group ("KML", "Shapefile", ...).
    public let groupName: String
    /// getContentType.
    public let contentType: String
    /// getIconPath: an asset:// URI, an Android drawable's (OverlayTree.drawable),
    /// or nil for one macTAK doesn't ship yet.
    public let iconPath: String?
    /// getFileMimeType.
    public let fileMimeType: String
    /// getSupportedMIMETypes: the file MIME type, and KMZ's for KML.
    public var supportedMIMETypes: Set<String> {
        type == "kml" ? [fileMimeType, Self.kmzMimeType] : [fileMimeType]
    }
    /// getFileDirectoryName: every source in 5.5 keeps its files in overlays/.
    public let fileDirectoryName = Self.overlaysDirectory
    /// The lower-case name endings it parses.
    let extensions: [String]
    /// The entry endings that make a .zip its own (SHP, GML, GeoJSON), or none.
    let zipEntryExtension: String?
    /// The provider for a plain file, and for a .zip.
    let provider: String
    let zipProvider: String?

    /// 5.5's FileSystemUtils.OVERLAYS_DIRECTORY.
    public static let overlaysDirectory = "overlays"
    /// KmlFileSpatialDb.KMZ_FILE_MIME_TYPE.
    public static let kmzMimeType = "application/vnd.google-earth.kmz"

    /// _notificationId: the error notices' ids, four used in turn.
    private static let notificationIds = NotificationIdRecycler(baseId: 85000, max: 4)
    /// getNotificationId: notifyUserOfError's id, and the remote downloads' failures.
    public static func getNotificationId() -> String { notificationIds.getNotificationId() }

    /// processAccept: a readable file it parses is accepted, a directory is
    /// looked into, anything else rejected. A .zip is the SHP, GML or
    /// GeoJSON source's only when an entry's name ends in its extension.
    public func processAccept(_ file: URL, depth: Int) -> ProcessAccept {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: file.path, isDirectory: &isDirectory) else { return .reject }
        if isDirectory.boolValue { return .recurse }
        guard fm.isReadableFile(atPath: file.path) else { return .reject }
        let lc = file.lastPathComponent.lowercased()
        if extensions.contains(where: { lc.hasSuffix($0) }) { return .accept }
        if let zipEntryExtension, lc.hasSuffix(".zip"), Self.zip(file, hasEntryEndingIn: zipEntryExtension) {
            return .accept
        }
        return .reject
    }

    /// getProviderHint: the engine provider to parse `file` with. A .zip
    /// goes to the source's zipped provider (processFile wraps it in a
    /// ZipVirtualFile), which 5.5 registers for SHP and GML only.
    public func providerHint(for file: URL) -> String {
        if let zipProvider, file.lastPathComponent.lowercased().hasSuffix(".zip") { return zipProvider }
        return provider
    }

    /// containsShpFile and its GML and GeoJSON twins: any entry ending so.
    /// A file that isn't a zip has none.
    static func zip(_ file: URL, hasEntryEndingIn ext: String) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              let archive = try? ZipArchive(data: data) else { return false }
        return archive.entries.contains { $0.name.lowercased().hasSuffix(ext) }
    }

    // MARK: - WktMapComponent's sources

    public static let kml = SpatialDbContentSource(
        type: "kml", groupName: "KML", contentType: "KML", iconPath: "asset://icons/kml.png",
        fileMimeType: "application/vnd.google-earth.kml+xml",
        extensions: [".kml", ".kmz"], zipEntryExtension: nil, provider: "ogr", zipProvider: nil)
    public static let shapefile = SpatialDbContentSource(
        type: "shp", groupName: "Shapefile", contentType: "Shapefile", iconPath: "asset://icons/esri.png",
        fileMimeType: "application/octet-stream",
        extensions: [".shp"], zipEntryExtension: ".shp", provider: "ogr", zipProvider: "shp-zipped")
    public static let gpx = SpatialDbContentSource(
        type: "GPX", groupName: "GPX", contentType: "GPX", iconPath: "asset://icons/gpx.png",
        fileMimeType: "application/gpx+xml",
        extensions: [".gpx"], zipEntryExtension: nil, provider: "ogr", zipProvider: nil)
    public static let gml = SpatialDbContentSource(
        type: "GML", groupName: "GML", contentType: "GML", iconPath: "asset://icons/esri.png",
        fileMimeType: "application/octet-stream",
        extensions: [".gml"], zipEntryExtension: ".gml", provider: "ogr", zipProvider: "gml-zipped")
    public static let geoJSON = SpatialDbContentSource(
        type: "GeoJSON", groupName: "GeoJSON", contentType: "GeoJSON", iconPath: "asset://icons/esri.png",
        fileMimeType: "application/octet-stream",
        extensions: [".geojson"], zipEntryExtension: ".geojson", provider: "ogr", zipProvider: "geojson-zipped")
    // FalconViewSpatialDb's icons are Android resources (G4.3)
    public static let lpt = SpatialDbContentSource(
        type: "lpt", groupName: "LPT", contentType: "LPT", iconPath: OverlayTree.drawable("ic_falconview_lpt"),
        fileMimeType: "application/x-msaccess",
        extensions: [".lpt"], zipEntryExtension: nil, provider: "falconview", zipProvider: nil)
    public static let drw = SpatialDbContentSource(
        type: "drw", groupName: "DRW", contentType: "DRW", iconPath: OverlayTree.drawable("ic_falconview_drw"),
        fileMimeType: "application/x-msaccess",
        extensions: [".drw"], zipEntryExtension: nil, provider: "falconview", zipProvider: nil)
    // MvtSpatialDb's icon is an Android resource too (G4.4b)
    public static let mvt = SpatialDbContentSource(
        type: "MVT", groupName: "Mapbox Vector Tiles", contentType: "MVT", iconPath: OverlayTree.drawable("ic_mvt"),
        fileMimeType: "application/vnd.mapbox-vector-tile",
        extensions: [".mvt", ".mbtiles"], zipEntryExtension: nil, provider: "MVT", zipProvider: nil)

    /// WktMapComponent's sources in the order its scan visits them: its
    /// HashMap<String, ContentSource>'s, keyed by type. The order decides
    /// which source takes a .zip that holds both a .shp and a .gml first.
    public static let all: [SpatialDbContentSource] = [lpt, gml, drw, shapefile, mvt, kml, geoJSON, gpx]
}
