// PreferenceFile.swift — an ATAK .pref file (G3.2b).
//
// The format ATAK 5.5 writes and reads (PreferenceControl.loadSettings):
//
//   <preferences>
//     <preference version="1" name="cot_streams">
//       <entry key="count" class="class java.lang.Integer">1</entry>
//       <entry key="connectString0" class="class java.lang.String">host:8089:ssl</entry>
//       …
//     </preference>
//     <preference version="1" name="com.atakmap.app_preferences"> … </preference>
//   </preferences>
//
// Each entry is kept twice: trimmed by key (`entries`, what the server
// import reads) and as 5.5's loadSettings reads it (`items`, G5 #310): in
// file order, its class attribute, its first text untrimmed, its <element>
// children for a set class.
//
// Hardened like G1's importer (DataPackage.java): a DOCTYPE or entity
// declaration is refused before parsing, and external entities are never
// resolved, so a hostile package gets an error, not a file read.

import Foundation

struct PreferenceFile {
    /// One <preference> block: its name and its entries, in file order.
    struct Block {
        let name: String
        let entries: [String: String]
        /// The <entry> elements as 5.5's DOM walk sees them.
        let items: [Item]
    }

    /// One <entry>: its key and class attributes as written (nil when
    /// absent), the text of its first child node (empty when it has none),
    /// and the text of each <element> child.
    struct Item: Equatable {
        let key: String?
        let className: String?
        let value: String
        let elements: [String]
    }

    let blocks: [Block]

    func block(named name: String) -> Block? { blocks.first { $0.name == name } }

    init(data: Data, name: String) throws {
        let text = String(decoding: data, as: UTF8.self)
        let upper = text.uppercased()
        guard !upper.contains("<!DOCTYPE"), !upper.contains("<!ENTITY") else {
            throw ImportError("\(name): a DOCTYPE or entity declaration is not allowed")
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        guard parser.parse() else {
            throw ImportError("\(name) is not valid XML: \(parser.parserError?.localizedDescription ?? "parse failed")")
        }
        guard reader.root == "preferences" else {
            throw ImportError("\(name): the root element is <\(reader.root ?? "none")>, not <preferences>")
        }
        blocks = reader.blocks
    }

    /// XMLParser's delegate: <preference> children of the root, and the
    /// keyed <entry> elements in each, values trimmed.
    private final class Reader: NSObject, XMLParserDelegate {
        var root: String?
        var blocks: [Block] = []
        private var depth = 0
        private var blockName: String?
        private var entries: [String: String] = [:]
        private var items: [Item] = []
        private var key: String?
        private var text = ""
        // the entry being read, as 5.5 reads it
        private var item: (key: String?, className: String?)?
        private var firstChild: String?
        private var childStarted = false
        private var elements: [String] = []
        private var elementText: String?

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            depth += 1
            switch (depth, element) {
            case (1, _): root = element
            case (2, "preference"):
                blockName = attributes["name"] ?? ""
                entries = [:]
                items = []
            case (3, "entry") where blockName != nil:
                key = attributes["key"].flatMap { $0.isEmpty ? nil : $0 }
                text = ""
                item = (attributes["key"], attributes["class"])
                firstChild = nil
                childStarted = false
                elements = []
            case (4, _) where item != nil:
                // an element child ends the first child's text
                childStarted = true
                if element == "element" { elementText = "" }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if key != nil { text += string }
            if item != nil && depth == 3 && !childStarted { firstChild = (firstChild ?? "") + string }
            if depth == 4, elementText != nil { elementText! += string }
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?,
                    qualifiedName: String?) {
            switch (depth, element) {
            case (4, "element") where elementText != nil:
                // an empty <element> has no first child, and 5.5 skips it
                if let elementText, !elementText.isEmpty { elements.append(elementText) }
                self.elementText = nil
            case (3, "entry"):
                if let key { entries[key] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                key = nil
                if let item {
                    items.append(Item(key: item.key, className: item.className, value: firstChild ?? "",
                                      elements: elements))
                }
                item = nil
            case (2, "preference"):
                if let blockName { blocks.append(Block(name: blockName, entries: entries, items: items)) }
                blockName = nil
            default: break
            }
            depth -= 1
        }
    }
}
