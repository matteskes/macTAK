// NetworkLinks.swift — the KML network-link parts of ATAK 5.5's KMLUtil
// and of RemoteResourceResolver's matching (G4.1d).
//
// parseNetworkLinks is 5.5's pull parse, quirks kept:
// - a NetworkLink's name, visibility, open and Link are read inside it; a
//   Link's href, httpQuery (its entities decoded a second time),
//   refreshInterval and refreshMode wherever they come after a Link, as
//   the Link isn't forgotten when its NetworkLink ends;
// - a value is the text right after the start tag, untrimmed, or the
//   default when an element comes first;
// - a refreshInterval that isn't a number stops the parse: the links
//   before it are kept;
// - names are as written, a prefix included ("kml:NetworkLink" isn't one).
// getURL takes only an href holding "http://" or "https://", with
// "?" + httpQuery after it.

import Foundation

public enum NetworkLinks {
    /// KMLUtil.MIN_NETWORKLINK_INTERVAL_SECS and DEFAULT_….
    public static let minimumIntervalSeconds: Int64 = 10
    public static let defaultIntervalSeconds: Int64 = 300
    /// FileSystemUtils.BUF_SIZE: the characters a match reads at a time.
    static let bufferCharacters = 8192

    /// SimpleKML's Link, as parseNetworkLinks fills it.
    public struct Link: Sendable, Equatable {
        public var href: String?
        public var httpQuery: String?
        public var refreshInterval: Float?
        public var refreshMode: String?
    }

    /// SimpleKML's NetworkLink, as parseNetworkLinks fills it.
    public struct NetworkLink: Sendable, Equatable {
        public var id: String?
        public var name: String?
        public var visibility: Bool?
        public var open: Bool?
        public var link: Link?
    }

    /// parseNetworkLinks.
    public static func parse(_ data: Data) -> [NetworkLink] {
        let reader = PullReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        reader.finish()
        return reader.links
    }

    /// getURL: the href when it holds http:// or https://, with its query.
    public static func url(_ link: Link?) -> String? {
        guard let link else {
            NSLog("KMLUtil: Empty KML Link")
            return nil
        }
        guard var url = link.href, !url.isEmpty, url.contains("http://") || url.contains("https://") else {
            NSLog("KMLUtil: Unsupported NetworkLink URL: : \(link.href ?? "null")")
            return nil
        }
        if let q = link.httpQuery, !q.isEmpty { url += "?" + q }
        return url
    }

    /// getNetworkLinkName: "<parent>-<label>", the label the link's name,
    /// else its id, else a random UUID (5.5's address and Link id are never
    /// read).
    public static func name(parent: String, _ link: NetworkLink) -> String {
        let label = link.name ?? link.id ?? UUID().uuidString.lowercased()
        return (parent + "-" + label).trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20)))
    }

    /// RemoteResourceResolver.isNetworkKML: some buffer of the file holds
    /// "<kml" and some holds "<NetworkLink", each read on its own (a match
    /// across two buffers is missed).
    static func isNetworkKML(_ data: Data) -> Bool {
        var isKML = false, isLink = false
        for chunk in characterChunks(data) {
            if chunk.contains("<kml") { isKML = true }
            if chunk.contains("<NetworkLink") { isLink = true }
            if isKML && isLink { return true }
        }
        return false
    }

    /// isNetworkXML: the first buffer holds "<RemoteResource>".
    static func isNetworkXML(_ data: Data) -> Bool {
        characterChunks(data).first?.contains("<RemoteResource>") ?? false
    }

    /// The file as InputStreamReader reads it, a buffer at a time.
    private static func characterChunks(_ data: Data) -> [String] {
        let text = String(decoding: data, as: UTF8.self)
        var out: [String] = []
        var i = text.startIndex
        while i < text.endIndex {
            let end = text.index(i, offsetBy: bufferCharacters, limitedBy: text.endIndex) ?? text.endIndex
            out.append(String(text[i..<end]))
            i = end
        }
        return out
    }

    /// KMLUtil.getKmlFileFromKmzFile: the first entry ending ".kml" copied
    /// to a new temporary file in `tmpDir`; nil when it isn't a zip or
    /// holds none.
    static func kmlFile(fromKMZ kmz: URL, tmpDir: URL) -> URL? {
        guard let data = try? Data(contentsOf: kmz, options: .mappedIfSafe), let zip = try? ZipArchive(data: data),
              let entry = zip.entries.first(where: { !$0.isDirectory && $0.name.hasSuffix(".kml") }),
              let kml = try? zip.contents(of: entry, limit: 256 << 20) else { return nil }
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let base = (entry.name.split(separator: "/").last.map(String.init) ?? "doc")
        let out = tmpDir.appendingPathComponent(FileNames.stripExtension(base) + "-\(UUID().uuidString).kml")
        do { try kml.write(to: out) } catch { return nil }
        return out
    }

    /// FileSystemUtils.isZip.
    static func isZip(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return (try? ZipArchive(data: data)) != nil
    }

    /// fixEncoding: entities decoded again.
    static func fixEncoding(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// XmlPullParser's events, from XMLParser's: a start tag reads the text
    /// right after it (getValue) once the next tag shows what came between.
    private final class PullReader: NSObject, XMLParserDelegate {
        var links: [NetworkLink] = []
        private var nl: NetworkLink?
        private var link: Link?
        /// Whether `nl` holds the Link being filled.
        private var linkInNL = false
        /// The start tag waiting for its value, and the text since it.
        private var pending: String?
        private var text: String?
        private var stopped = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            resolvePending(value: nil)
            guard !stopped else { return }
            if name == "NetworkLink" {
                nl = NetworkLink(id: attributes["id"])
                linkInNL = false
                return
            }
            guard nl != nil else { return }
            switch name {
            case "name", "visibility", "open":
                pending = name
                text = nil
                return
            case "Link":
                link = Link()
                linkInNL = true
                syncLink()
                return
            default: break
            }
            guard link != nil else { return }
            if ["href", "httpQuery", "refreshInterval", "refreshMode"].contains(name) {
                pending = name
                text = nil
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard pending != nil else { return }
            text = (text ?? "") + string
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            guard pending != nil else { return }
            text = (text ?? "") + String(decoding: block, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            resolvePending(value: text)
            guard !stopped else { return }
            if name == "NetworkLink", let done = nl {
                links.append(done)
                nl = nil
                linkInNL = false
            }
        }

        func finish() { resolvePending(value: text) }

        /// getValue for the waiting tag: its text, or the default.
        private func resolvePending(value: String?) {
            guard let tag = pending, !stopped else { return }
            pending = nil
            let v = value
            text = nil
            switch tag {
            case "name": nl?.name = v
            case "visibility": nl?.visibility = (v ?? "1") == "1"
            case "open": nl?.open = (v ?? "1") == "1"
            case "href": link?.href = v
            case "httpQuery": link?.httpQuery = v.map(NetworkLinks.fixEncoding)
            case "refreshInterval":
                guard let f = JavaNumber.parseFloat(v ?? "-1") else {
                    NSLog("KMLUtil: Error parsing XML: refreshInterval \(v ?? "")")
                    stopped = true
                    return
                }
                link?.refreshInterval = f
            case "refreshMode": link?.refreshMode = v
            default: break
            }
            syncLink()
        }

        /// The NetworkLink holds its Link by reference in 5.5.
        private func syncLink() {
            if linkInNL { nl?.link = link }
        }
    }
}
