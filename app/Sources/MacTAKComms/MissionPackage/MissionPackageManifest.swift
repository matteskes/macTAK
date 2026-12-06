// MissionPackageManifest.swift — ATAK 5.5's com.atakmap.android.
// missionpackage.file MissionPackageManifest, MissionPackageConfiguration,
// MissionPackageContents, MissionPackageContent and NameValuePair (G4.5b):
// a data package's MANIFEST/manifest.xml.
//
//   <MissionPackageManifest version="2">
//      <Configuration>
//         <Parameter name="uid" value="…"/>
//         <Parameter name="name" value="…"/>
//      </Configuration>
//      <Contents>
//         <Content ignore="false" zipEntry="a/b.kml">
//            <Parameter name="contentType" value="KML"/>
//         </Content>
//      </Contents>
//   </MissionPackageManifest>
//
// As 5.5 (SimpleXML's Persister, which is strict):
// - version, Configuration, Contents, zipEntry and each Parameter's name
//   and value are required; an element or attribute it doesn't know fails
//   the whole manifest;
// - the manifest is valid when its configuration has more than one
//   parameter, a uid and a name among them; a content is valid when it
//   has a zipEntry;
// - a parameter counts only when its name and value aren't empty;
// - contents equal in zipEntry, ignore and parameters are kept once;
// - a content is CoT when its isCoT parameter is "true" or its zipEntry
//   ends .cot, in any case;
// - entries are found relative to the manifest's directory
//   (setManifestLocation, getZipPath).

import Foundation

/// NameValuePair.
public struct NameValuePair: Sendable, Equatable {
    public var name: String
    public var value: String

    public init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    public var isValid: Bool { !name.isEmpty && !value.isEmpty }
}

/// MissionPackageConfiguration's parameters, which MissionPackageContent
/// shares.
public struct MissionPackageParameters: Sendable, Equatable {
    public private(set) var list: [NameValuePair] = []

    public init(_ list: [NameValuePair] = []) { self.list = list }

    /// getParameter: the first valid one of that name.
    public subscript(name: String) -> String? {
        guard !name.isEmpty else { return nil }
        return list.first { $0.isValid && $0.name == name }?.value
    }

    public func has(_ name: String) -> Bool { self[name] != nil }

    /// setParameter: an invalid one is ignored; one of that name is updated.
    public mutating func set(_ name: String, _ value: String) {
        let p = NameValuePair(name, value)
        guard p.isValid else { return }
        if let i = list.firstIndex(where: { $0.name == name }) { list[i].value = value } else { list.append(p) }
    }

    public mutating func remove(_ name: String) { list.removeAll { $0.name == name } }
}

/// MissionPackageContent.
public struct MissionPackageContent: Sendable, Equatable {
    public static let parameterUID = "uid"
    public static let parameterName = "name"
    public static let parameterLocalPath = "localpath"
    public static let parameterLocalIsCoT = "isCoT"
    public static let parameterContentType = "contentType"
    public static let parameterVisible = "visible"
    public static let parameterReferenceContent = "refContent"

    /// zipEntry: the entry's path, relative to the manifest's directory.
    public var manifestUid: String
    public var ignore = false
    public var parameters = MissionPackageParameters()

    public init(_ manifestUid: String, ignore: Bool = false) {
        self.manifestUid = manifestUid
        self.ignore = ignore
    }

    public var isValid: Bool { !manifestUid.isEmpty }

    public var isCoT: Bool {
        guard isValid else { return false }
        if parameters[Self.parameterLocalIsCoT]?.lowercased() == "true" { return true }
        return manifestUid.lowercased().hasSuffix(".cot")
    }
}

/// MissionPackageConfiguration.ImportInstructions.
public enum ImportInstructions: Sendable, Equatable {
    case importDelete, importNoDelete, noImportDelete, noImportNoDelete

    public var isImport: Bool { self == .importDelete || self == .importNoDelete }
    public var isDelete: Bool { self == .importDelete || self == .noImportDelete }
}

/// MissionPackageManifest.
public struct MissionPackageManifest: Sendable, Equatable {
    public static let parameterUID = "uid"
    public static let parameterName = "name"
    public static let parameterOnReceiveImport = "onReceiveImport"
    public static let parameterOnReceiveDelete = "onReceiveDelete"
    /// MissionPackageBuilder.MANIFEST_PATH and MANIFEST_XML.
    public static let manifestPath = "MANIFEST"
    public static let manifestXML = "MANIFEST/manifest.xml"

    public var version = 2
    public var configuration = MissionPackageParameters()
    public var contents: [MissionPackageContent] = []
    /// The package's path on disk (setPath).
    public var path: String
    /// The manifest's directory in the zip, with its slash; empty in a
    /// well-formed package.
    public private(set) var baseDirectory = ""

    /// MissionPackageManifest(name, uid, dir): a new manifest; its path is
    /// dir/<name>.zip.
    public init(name: String?, uid: String = UUID().uuidString, dir: String?) {
        configuration.set(Self.parameterUID, uid)
        if let name, !name.isEmpty { configuration.set(Self.parameterName, name) }
        path = (dir ?? "null") + "/" + (name ?? "null") + ".zip"
    }

    private init(path: String) { self.path = path }

    public var uid: String? { configuration[Self.parameterUID] }
    public var name: String? { configuration[Self.parameterName] }

    public var isValid: Bool {
        configuration.list.count > 1 && configuration.has(Self.parameterName) && configuration.has(Self.parameterUID)
    }

    /// getMapItems: the CoT contents not ignored.
    public var mapItems: [MissionPackageContent] { contents.filter { $0.isCoT && !$0.ignore } }

    /// getImportInstructions: import unless onReceiveImport says false;
    /// delete only when onReceiveDelete says true.
    public var importInstructions: ImportInstructions {
        let delete = configuration[Self.parameterOnReceiveDelete]?.lowercased() == "true"
        let doImport = configuration[Self.parameterOnReceiveImport].map { $0.lowercased() == "true" } ?? true
        switch (doImport, delete) {
        case (true, true): return .importDelete
        case (true, false): return .importNoDelete
        case (false, true): return .noImportDelete
        case (false, false): return .noImportNoDelete
        }
    }

    /// setManifestLocation: the directory the manifest sits in.
    public mutating func setManifestLocation(_ location: String?) {
        baseDirectory = location.map { $0.replacingOccurrences(of: Self.manifestXML, with: "") } ?? ""
    }

    /// getZipPath.
    public func zipPath(_ zipEntry: String) -> String { baseDirectory + zipEntry }

    /// addContent (MissionPackageContents.setContent): an invalid content is
    /// refused; an equal one is replaced.
    @discardableResult
    public mutating func addContent(_ content: MissionPackageContent) -> Bool {
        guard content.isValid else { return false }
        contents.removeAll { $0 == content }
        contents.append(content)
        return true
    }

    // MARK: - XML

    /// fromXml: nil when the text is empty or SimpleXML would refuse it.
    public static func fromXml(_ xml: String, path: String) -> MissionPackageManifest? {
        guard !xml.isEmpty else { return nil }
        let reader = ManifestReader()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = reader
        guard parser.parse(), !reader.failed, let version = reader.version,
              reader.sawConfiguration, reader.sawContents else {
            NSLog("MissionPackageManifest: Failed to load manifest")
            return nil
        }
        var manifest = MissionPackageManifest(path: path)
        manifest.version = version
        manifest.configuration = MissionPackageParameters(reader.configuration)
        // removeDuplicateContents
        for c in reader.contents where !manifest.contents.contains(c) { manifest.contents.append(c) }
        return manifest
    }

    /// toXml: with `local` false, each content's localpath and isCoT are
    /// left out, as a sent package's are. Empty when the manifest is
    /// invalid.
    public func toXml(local: Bool) -> String {
        guard isValid else { return "" }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<MissionPackageManifest version=\"\(version)\">\n   <Configuration>\n"
        for p in configuration.list { out += "      " + Self.parameterXML(p) + "\n" }
        out += "   </Configuration>\n   <Contents>\n"
        for c in contents {
            let params = c.parameters.list.filter {
                local || ($0.name != MissionPackageContent.parameterLocalPath
                          && $0.name != MissionPackageContent.parameterLocalIsCoT)
            }
            let open = "      <Content ignore=\"\(c.ignore)\" zipEntry=\"\(Self.escape(c.manifestUid))\""
            if params.isEmpty {
                out += open + "/>\n"
            } else {
                out += open + ">\n"
                for p in params { out += "         " + Self.parameterXML(p) + "\n" }
                out += "      </Content>\n"
            }
        }
        out += "   </Contents>\n</MissionPackageManifest>"
        return out
    }

    private static func parameterXML(_ p: NameValuePair) -> String {
        "<Parameter name=\"\(escape(p.name))\" value=\"\(escape(p.value))\"/>"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// SimpleXML's strict read of the manifest's elements and attributes.
private final class ManifestReader: NSObject, XMLParserDelegate {
    var version: Int?
    var configuration: [NameValuePair] = []
    var contents: [MissionPackageContent] = []
    var sawConfiguration = false, sawContents = false
    var failed = false
    private var path: [String] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let parent = path.last
        path.append(name)
        switch (parent, name) {
        case (nil, "MissionPackageManifest"):
            guard allowed(attributes, ["version"]), let v = attributes["version"].flatMap({ Int($0) }) else {
                return fail(parser)
            }
            version = v
        case ("MissionPackageManifest", "Configuration"):
            guard attributes.isEmpty, !sawConfiguration else { return fail(parser) }
            sawConfiguration = true
        case ("MissionPackageManifest", "Contents"):
            guard attributes.isEmpty, !sawContents else { return fail(parser) }
            sawContents = true
        case ("Contents", "Content"):
            guard allowed(attributes, ["zipEntry", "ignore"]), let entry = attributes["zipEntry"] else {
                return fail(parser)
            }
            let ignore = attributes["ignore"]
            // SimpleXML reads a boolean as Boolean.valueOf: "true" in any case
            contents.append(MissionPackageContent(entry, ignore: ignore?.lowercased() == "true"))
        case ("Configuration", "Parameter"), ("Content", "Parameter"):
            guard allowed(attributes, ["name", "value"]), let n = attributes["name"], let v = attributes["value"] else {
                return fail(parser)
            }
            if parent == "Configuration" {
                configuration.append(NameValuePair(n, v))
            } else if !contents.isEmpty {
                // the list keeps what was read; setParameter's rules apply on set
                var c = contents.removeLast()
                c.parameters = MissionPackageParameters(c.parameters.list + [NameValuePair(n, v)])
                contents.append(c)
            }
        default:
            fail(parser)
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        path.removeLast()
    }

    private func allowed(_ attributes: [String: String], _ names: Set<String>) -> Bool {
        Set(attributes.keys).isSubset(of: names)
    }

    private func fail(_ parser: XMLParser) {
        failed = true
        parser.abortParsing()
    }
}
