import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The MoldSign profile uses two fixed prefixes, unqualified attributes and inclusive XML C14N.
/// Keep the parsed nodes and their namespace scopes together so digesting and displaying a value
/// always use the same element. Unsupported XML constructs fail closed.
final class XAdESElement {
    let name: String
    let attributes: [String: String]
    let namespaces: [String: String]
    fileprivate(set) var children: [XAdESElement] = []
    fileprivate var text = ""
    fileprivate var tail = ""

    fileprivate init(_ name: String, attributes: [String: String], namespaces: [String: String]) {
        self.name = name
        self.attributes = attributes
        self.namespaces = namespaces
    }

    func only(_ name: String) -> XAdESElement? {
        let matching = children.filter { $0.name == name }
        return matching.count == 1 ? matching.first : nil
    }

    var value: String? { children.isEmpty ? text : nil }

    var base64: Data? {
        guard let value else { return nil }
        return Data(base64Encoded: value.filter { !" \t\n\r".contains($0) })
    }

    /// Expand empty elements, preserve text between children, and include the namespace bindings
    /// inherited by the root of the signed subset. Comments and processing instructions are refused.
    func canonical() -> Data {
        var result = Data()
        appendCanonical(to: &result, inherited: [:])
        return result
    }

    private func appendCanonical(to result: inout Data, inherited: [String: String]) {
        result.append(contentsOf: "<\(name)".utf8)
        for (prefix, uri) in namespaces.sorted(by: { $0.key < $1.key }) where inherited[prefix] != uri {
            result.append(contentsOf: " xmlns:\(prefix)=\"\(uri)\"".utf8)
        }
        for (key, value) in attributes.sorted(by: { $0.key < $1.key }) {
            result.append(contentsOf: " \(key)=\"\(Self.escaped(value, attribute: true))\"".utf8)
        }
        result.append(0x3e)
        result.append(contentsOf: Self.escaped(text).utf8)
        for child in children {
            child.appendCanonical(to: &result, inherited: namespaces)
            result.append(contentsOf: Self.escaped(child.tail).utf8)
        }
        result.append(contentsOf: "</\(name)>".utf8)
    }

    static func escaped(_ value: String, attribute: Bool = false) -> String {
        // Avoid rebuilding long base64 bodies that contain no XML metacharacters.
        if !attribute && !value.utf8.contains(where: { $0 == 0x26 || $0 == 0x3c || $0 == 0x3e || $0 == 0x0d }) {
            return value
        }
        var output = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">" where !attribute: output += "&gt;"
            case "\"" where attribute: output += "&quot;"
            case "\t" where attribute: output += "&#x9;"
            case "\n" where attribute: output += "&#xA;"
            case "\r": output += "&#xD;"
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}

final class XAdESDocument: NSObject, XMLParserDelegate {
    private static let allowed = ["ds": XAdESSigner.nsDS, "xades": XAdESSigner.nsXAdES]
    private var pending: [String: String] = [:]
    private var stack: [XAdESElement] = []
    private var ids = Set<String>()
    private var root: XAdESElement?
    private var count = 0
    private var failed = false

    static func parse(_ xml: String) -> XAdESElement? {
        // Only UTF-8, no DTD, entity declarations, CDATA or comments, including in signed subsets.
        // Check bytes before the parser sees any declarations. Never follow external references.
        let body = xml.hasPrefix("\u{FEFF}") ? xml.dropFirst() : xml[...]
        let bytes = Data(body.utf8)
        guard !bytes.contains(0), bytes.range(of: Data("<!".utf8)) == nil else { return nil }
        if let header = body.range(of: "<?xml", options: [.anchored, .literal]),
           let end = body.range(of: "?>", options: .literal, range: header.upperBound..<body.endIndex) {
            let declaration = body[header.upperBound..<end.lowerBound]
            if declaration.contains("encoding") &&
                declaration.range(of: #"encoding\s*=\s*['"](?i:utf-8)['"]"#, options: .regularExpression) == nil {
                return nil
            }
        }
        let parser = XMLParser(data: bytes)
        let document = XAdESDocument()
        parser.delegate = document
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), parser.parserError == nil, !document.failed, document.stack.isEmpty else { return nil }
        return document.root
    }

    private func refuse(_ parser: XMLParser) {
        failed = true
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundProcessingInstructionWithTarget target: String, data: String?) {
        refuse(parser)
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        guard Self.allowed[prefix] == namespaceURI else { return refuse(parser) }
        pending[prefix] = namespaceURI
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        count += 1
        guard count <= 32_768, stack.count < 48, attributes.count <= 32,
              attributes.keys.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 && $0 != 58 } }),
              let name = qName, let uri = namespaceURI,
              let prefix = name.split(separator: ":").first.map(String.init),
              Self.allowed[prefix] == uri, name == prefix + ":" + elementName else { return refuse(parser) }
        var namespaces = stack.last?.namespaces ?? [:]
        for (key, binding) in pending { namespaces[key] = binding }
        pending.removeAll()
        guard namespaces[prefix] == uri else { return refuse(parser) }
        if let id = attributes["Id"], id.isEmpty || !ids.insert(id).inserted { return refuse(parser) }
        let node = XAdESElement(name, attributes: attributes, namespaces: namespaces)
        if let parent = stack.last {
            switch name {
            case "ds:Signature": return refuse(parser)
            case "ds:Object", "ds:SignedInfo", "ds:SignatureValue", "ds:KeyInfo":
                guard parent === root else { return refuse(parser) }
            case "xades:QualifyingProperties":
                guard parent.name == "ds:Object" else { return refuse(parser) }
            case "xades:SignedProperties":
                guard parent.name == "xades:QualifyingProperties" else { return refuse(parser) }
            default: break
            }
            parent.children.append(node)
        } else {
            guard root == nil, name == "ds:Signature" else { return refuse(parser) }
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let parent = stack.last else { return }
        if let child = parent.children.last { child.tail += string }
        else { parent.text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        guard let node = stack.popLast(), node.name == qName else { return refuse(parser) }
    }
}
