// CotParser.swift — CoT XML into a CotEvent (G3.4).
//
// Follows the kernel's CotContentHandler at the pin, so a peer's event reads
// here as it reads on Android:
//   - uid, type, time, start and stale are required; lat and lon are
//     required when a point is there; hae, ce and le that are missing,
//     unparseable or NaN are unknown
//   - a lat or lon that is there but unparseable ends the parse, and the
//     event read so far comes back: at 0,0, with no detail
//   - an unreadable time, start or stale is now
//   - only the first <detail> counts, and everything under it is kept as a
//     tree, unknown elements included
//   - not as the kernel: at most maxDetailDepth elements deep, <detail>
//     itself included; anything deeper is dropped with its subtree, and the
//     rest of the event is kept (#364). Writing, comparing and freeing a
//     CotDetail recurse once per level, so an unbounded tree crashes.
//   - type, how and version are trimmed as Java's String.trim() does, and
//     an empty how is "m-g-g"
//   - a leaf keeps its text (CDATA included), trimmed as String.trim()
//     does; an element with children keeps none.
// Unlike the kernel, a DOCTYPE refuses the whole event (no entity expansion
// at all, as G1's CotEvent did: dev/g1/headless CotEventSelfTest).

import Foundation

public enum CotParseError: Error, Equatable, CustomStringConvertible {
    case doctype
    case notAnEvent(root: String)
    case missing(String)
    case malformed(String)

    public var description: String {
        switch self {
        case .doctype: return "CoT with a DOCTYPE is refused"
        case let .notAnEvent(root): return "not a CoT event (root <\(root)>)"
        case let .missing(what): return "CoT event without \(what)"
        case let .malformed(why): return "malformed CoT: \(why)"
        }
    }
}

extension CotEvent {
    public static func parse(_ xml: String, now: Date = Date()) throws -> CotEvent {
        if xml.range(of: "<!DOCTYPE", options: .caseInsensitive) != nil { throw CotParseError.doctype }
        let reader = Reader(now: now)
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let parsed = parser.parse()
        if let failure = reader.failure { throw failure }
        if reader.stopped, let event = reader.event { return event }
        guard parsed else {
            throw CotParseError.malformed(parser.parserError.map { "\($0.localizedDescription)" } ?? "unknown")
        }
        guard let event = reader.event else { throw CotParseError.notAnEvent(root: "") }
        return event
    }
}

private final class Reader: NSObject, XMLParserDelegate {
    let now: Date
    var event: CotEvent?
    var failure: CotParseError?
    /// Set when the kernel's parseXML would catch a handler's exception and
    /// return the event as far as it got.
    var stopped = false
    private var depth = 0
    /// The open elements under <detail>, <detail> itself first.
    private var details: [CotDetail] = []
    private var text = ""
    private var detailDone = false
    /// How many elements deep a detail tree goes, <detail> itself included.
    static let maxDetailDepth = 256
    /// How deep inside an element too deep to keep the parser is, 0 when
    /// it isn't in one.
    private var dropping = 0

    init(now: Date) { self.now = now }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        depth += 1
        text = ""
        if depth == 1 {
            guard name == "event" else { return fail(parser, .notAnEvent(root: name)) }
            startEvent(parser, attributes)
        } else if dropping > 0 || details.count >= Self.maxDetailDepth {
            if dropping == 0, !details.isEmpty {
                NSLog("CotParser: detail deeper than \(Self.maxDetailDepth) elements dropped")
            }
            if !details.isEmpty || dropping > 0 { dropping += 1 }
        } else if !details.isEmpty {
            details.append(detail(name, attributes))
        } else if depth == 2, name == "point" {
            startPoint(parser, attributes)
        } else if depth == 2, name == "detail", !detailDone {
            details.append(detail(name, attributes))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    /// kXML's next() hands CDATA over as text, joined with the text around it.
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
        if dropping > 0 {
            dropping -= 1
            text = ""
            return
        }
        guard var done = details.popLast() else { return }
        let trimmed = JavaNumber.trimmed(text)
        if done.children.isEmpty, !trimmed.isEmpty { done.innerText = trimmed }
        text = ""
        if details.isEmpty {
            event?.detail = done
            detailDone = true
        } else {
            details[details.count - 1].add(done)
        }
    }

    /// The kernel's CotEvent setters: setUID refuses a uid that is blank
    /// after String.trim() but keeps it untrimmed; setType and setVersion
    /// keep the value trimmed; setHow keeps it trimmed and turns an empty one
    /// into "m-g-g". A missing how stays unset, which isValid refuses.
    private func startEvent(_ parser: XMLParser, _ a: [String: String]) {
        guard let uid = a["uid"], !JavaNumber.trimmed(uid).isEmpty else { return fail(parser, .missing("uid")) }
        guard let type = a["type"].map(JavaNumber.trimmed), !type.isEmpty else { return fail(parser, .missing("type")) }
        for key in ["time", "start", "stale"] where a[key] == nil { return fail(parser, .missing(key)) }
        let time = a["time"].flatMap(Cot.parseTime) ?? now
        var e = CotEvent(uid: uid, type: type, time: time,
                         start: a["start"].flatMap(Cot.parseTime) ?? now,
                         stale: a["stale"].flatMap(Cot.parseTime) ?? now,
                         how: a["how"].map(Self.how) ?? "")
        if let v = a["version"].map(JavaNumber.trimmed), !v.isEmpty { e.version = v }
        e.opex = a["opex"]; e.qos = a["qos"]; e.access = a["access"]
        e.caveat = a["caveat"]; e.releasableTo = a["releasableTo"]
        event = e
    }

    private static func how(_ value: String) -> String {
        let how = JavaNumber.trimmed(value)
        return how.isEmpty ? "m-g-g" : how
    }

    /// The kernel's _doubleOrThrow for lat and lon, _doubleOrFallback for
    /// hae, ce and le, all read with Double.parseDouble's rules, so
    /// " 1.5 " and "1.5d" are numbers and "nan" and "inf" aren't. A lat or
    /// lon that is there but unparseable throws in the kernel, so the event
    /// keeps its 0,0 point and gets no detail. A missing one is NaN there,
    /// which isValid refuses, so it is refused here.
    private func startPoint(_ parser: XMLParser, _ a: [String: String]) {
        let lat = a["lat"].map(JavaNumber.parseDouble)
        let lon = a["lon"].map(JavaNumber.parseDouble)
        if lat == .some(nil) || lon == .some(nil) { return stop(parser) }
        guard let lat = lat ?? nil else { return fail(parser, .missing("point lat")) }
        guard let lon = lon ?? nil else { return fail(parser, .missing("point lon")) }
        func optional(_ key: String) -> Double { a[key].flatMap(JavaNumber.parseDouble) ?? CotPoint.unknown }
        event?.point = CotPoint(lat: lat, lon: lon, hae: optional("hae"), ce: optional("ce"), le: optional("le"))
    }

    /// XMLParser hands attributes over as a dictionary, which loses their
    /// order; the kernel loses it too (a HashMap), so sorting by name costs
    /// nothing a peer could see and keeps the result stable.
    private func detail(_ name: String, _ a: [String: String]) -> CotDetail {
        var d = CotDetail(name)
        for key in a.keys.sorted() { d[key] = a[key] }
        return d
    }

    /// The kernel's parseXML catches what the handler throws and returns
    /// the event read so far.
    private func stop(_ parser: XMLParser) {
        stopped = true
        parser.abortParsing()
    }

    private func fail(_ parser: XMLParser, _ error: CotParseError) {
        if failure == nil { failure = error }
        parser.abortParsing()
    }
}
