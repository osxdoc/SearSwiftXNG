import Foundation
@preconcurrency import libxml2

/// XPath access to HTML and XML through the system libxml2, the parser that SearXNG's lxml is built on.
final class HTMLDocument {
    private let doc: xmlDocPtr

    init?(html: Data) {
        let options = Int32(HTML_PARSE_RECOVER.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_NONET.rawValue)
        guard !html.isEmpty, let doc = html.withUnsafeBytes({
            htmlReadMemory($0.bindMemory(to: CChar.self).baseAddress, Int32($0.count), nil, "UTF-8", options)
        }) else { return nil }
        self.doc = doc
    }

    init?(xml: Data) {
        let options = Int32(XML_PARSE_RECOVER.rawValue | XML_PARSE_NOERROR.rawValue | XML_PARSE_NOWARNING.rawValue | XML_PARSE_NONET.rawValue)
        guard !xml.isEmpty, let doc = xml.withUnsafeBytes({
            xmlReadMemory($0.bindMemory(to: CChar.self).baseAddress, Int32($0.count), nil, nil, options)
        }) else { return nil }
        self.doc = doc
    }

    convenience init?(html: String) { self.init(html: Data(html.utf8)) }

    deinit { xmlFreeDoc(doc) }

    func nodes(_ xpath: String) -> [Node] { evaluate(xpath, at: UnsafeMutableRawPointer(doc).assumingMemoryBound(to: xmlNode.self)) }
    func first(_ xpath: String) -> Node? { nodes(xpath).first }

    fileprivate func evaluate(_ xpath: String, at node: xmlNodePtr) -> [Node] {
        guard let context = xmlXPathNewContext(doc) else { return [] }
        defer { xmlXPathFreeContext(context) }
        context.pointee.node = node
        guard let object = xmlXPathEvalExpression(xpath, context) else {
            assertionFailure("invalid XPath \(xpath)")
            return []
        }
        defer { xmlXPathFreeObject(object) }
        guard let set = object.pointee.nodesetval, set.pointee.nodeNr > 0 else { return [] }
        return (0..<Int(set.pointee.nodeNr)).compactMap { i in set.pointee.nodeTab[i].map { Node(document: self, pointer: $0) } }
    }

    /// An element, attribute or text node. Keeps its document alive.
    struct Node {
        fileprivate let document: HTMLDocument
        fileprivate let pointer: xmlNodePtr

        func nodes(_ xpath: String) -> [Node] { document.evaluate(xpath, at: pointer) }
        func first(_ xpath: String) -> Node? { nodes(xpath).first }

        var raw: String {
            guard let content = xmlNodeGetContent(pointer) else { return "" }
            defer { xmlFree(content) }
            return String(cString: content)
        }

        /// Text with whitespace collapsed, SearXNG's extract_text.
        var text: String { raw.collapsed }

        func text(_ xpath: String) -> String { nodes(xpath).map(\.text).joined().collapsed }
    }
}

/// SearXNG's html_to_text: visible text only.
func htmlToText(_ html: String) -> String {
    guard html.contains(where: { $0 == "<" || $0 == "&" }) else { return html.collapsed }
    guard let doc = HTMLDocument(html: "<div>" + html.replacing("<br", with: " <br") + "</div>") else { return html.collapsed }
    return doc.nodes("//text()[not(ancestor::script or ancestor::style)]").map(\.raw).joined().collapsed
}

/// shortcut: strips the common inline marks only, use a real Markdown parser if posts look wrong.
func markdownToText(_ markdown: String) -> String {
    let plain = markdown
        .replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.1) }
        .replacing(/(?m)^\s{0,3}(#{1,6}|>|[-*+])\s+/, with: "")
        .replacing(/\*\*|__|~~|`+/, with: "")
    return htmlToText(plain)
}
