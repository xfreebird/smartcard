import Foundation

extension PDFDict {
    /// Different readers can disagree about which of two equivalent keys wins.
    func requireUniqueKeys(_ keys: Set<String>) throws {
        var seen = Set<String>()
        for entry in entries {
            let key = Self.decodedName(entry.key)
            if keys.contains(key), !seen.insert(key).inserted { throw PDFStructure.damaged() }
        }
    }
}

extension PDFStructure {
    struct SignatureField: Equatable {
        let fieldNumber: Int?
        let fieldGeneration: Int?
        let name: String?
        let number: Int
        let generation: Int
    }

    private func fieldValue(_ value: PDFValue?) throws -> PDFValue? {
        guard let ref = value?.refValue else { return value }
        guard generation(of: ref.number) == ref.generation else { throw Self.damaged() }
        return try object(ref.number)
    }

    /// Discover signed AcroForm fields in structural order, including inherited field types.
    /// Unused objects, page contents and text in comments are never signature candidates.
    func signatureFields() throws -> [SignatureField] {
        let root = try self.root()
        guard !rebuilt, !isEncrypted, generation(of: root.number) == root.generation else { throw Self.damaged() }
        let catalog = try self.catalog()
        try catalog.requireUniqueKeys(["/AcroForm"])
        guard let formValue = try fieldValue(catalog["/AcroForm"]) else { return [] }
        if case .null = formValue { return [] }
        guard let form = formValue.dictValue else { throw Self.damaged() }
        try form.requireUniqueKeys(["/Fields"])
        guard let fields = try fieldValue(form["/Fields"]) else { return [] }
        guard let top = fields.arrayValue else { throw Self.damaged() }

        var visited = Set<Int>(), signatures = Set<Int>()
        var result: [SignatureField] = []
        var remaining = entryLimit
        func visit(_ items: [PDFValue], inheritedType: String?, depth: Int) throws {
            guard depth < 64, items.count <= remaining else { throw Self.damaged() }
            remaining -= items.count
            for item in items {
                if let ref = item.refValue, !visited.insert(ref.number).inserted { throw Self.damaged() }
                guard let field = try fieldValue(item)?.dictValue else { throw Self.damaged() }
                try field.requireUniqueKeys(["/FT", "/T", "/V", "/Kids"])
                let type = try fieldValue(field["/FT"])?.nameValue ?? inheritedType
                if type == "/Sig", let value = field["/V"] {
                    switch value {
                    case .null: break  // unsigned field
                    case .ref(let number, let generation):
                        guard signatures.insert(number).inserted, result.count < 1024 else { throw Self.damaged() }
                        let name = try fieldValue(field["/T"])?.textValue
                        result.append(SignatureField(fieldNumber: item.refValue?.number,
                                                     fieldGeneration: item.refValue?.generation,
                                                     name: name, number: number, generation: generation))
                    default: throw Self.damaged()
                    }
                }
                if let kids = try fieldValue(field["/Kids"]) {
                    guard let children = kids.arrayValue else { throw Self.damaged() }
                    try visit(children, inheritedType: type, depth: depth + 1)
                }
            }
        }
        try visit(top, inheritedType: nil, depth: 0)
        return result
    }

    /// The signature has to be a standalone indirect object. Its /Contents token must have a
    /// physical byte range in the file, which a compressed object cannot provide.
    func signatureDictionary(_ field: SignatureField) throws -> (dict: PDFDict, contents: Range<Int>?, end: Int) {
        guard case .offset(let offset, let generation)? = locations[field.number],
              generation == field.generation, bytes.indices.contains(offset) else { throw Self.damaged() }
        var parser = PDFParser(bytes, at: offset)
        let object = try parser.indirectObject()
        guard object.number == field.number, object.generation == generation, object.stream == nil,
              parser.take("endobj"), let dict = object.value.dictValue,
              dict["/Type"] == nil || dict["/Type"]?.nameValue == "/Sig" else { throw Self.damaged() }
        try dict.requireUniqueKeys(["/Type", "/ByteRange", "/Contents"])
        let contents = parser.contentsRange.map { (origin + $0.lowerBound)..<(origin + $0.upperBound) }
        return (dict, contents, origin + parser.position)
    }

    /// An earlier signed prefix must be a complete revision of this PDF with the same field
    /// bound to the same bytes. A later update cannot retroactively create that binding.
    func containsSignature(_ field: SignatureField, inRevision pdf: Data) -> Bool {
        if pdf.count == origin + bytes.count { return hasCompleteTrailer }
        guard let revision = try? PDFStructure(pdf, allowRebuild: false), revision.hasCompleteTrailer,
              revision.origin == origin, let offset = revision.lastXRefOffset, revisionOffsets.contains(offset),
              revision.locations[field.number] == locations[field.number],
              let fields = try? revision.signatureFields() else { return false }
        return fields.contains(field)
    }

    /// The file adds nothing to this signed revision except certificates, OCSP responses and CRLs in the catalog's
    /// /DSS (ISO 32000-2 §12.8.4.3), as the vendor's application does after signing. Nothing a reader displays can
    /// differ: every signed object keeps its place, the catalog differs only in /DSS, each new object belongs to
    /// the /DSS and no signed object refers to one. Anything unexpected answers false.
    func addsOnlyValidationData(to pdf: Data) -> Bool {
        guard hasCompleteTrailer, !isEncrypted,
              let revision = try? PDFStructure(pdf, allowRebuild: false), revision.hasCompleteTrailer,
              revision.origin == origin, let offset = revision.lastXRefOffset, revisionOffsets.contains(offset),
              let root = try? root(), let signedRoot = try? revision.root(), root == signedRoot,
              generation(of: root.number) == root.generation, revision.generation(of: root.number) == root.generation,
              trailer["/Info"]?.serialized == revision.trailer["/Info"]?.serialized,
              let current = try? catalog(), let signed = try? revision.catalog() else { return false }
        let rest = { (catalog: PDFDict) in PDFDict(catalog.entries.filter { PDFDict.decodedName($0.key) != "/DSS" }) }
        guard current.entries.count - rest(current).entries.count <= 1,
              PDFValue.dict(rest(current)).serialized == PDFValue.dict(rest(signed)).serialized else { return false }

        var added = Set<Int>(), introduced = Set<Int>()
        for (number, location) in locations where location != revision.locations[number] && number != 0 && number != root.number {
            guard number >= revision.nextObjectNumber, revision.locations[number] == nil else { return false }
            introduced.insert(number)
            // The cross-reference stream of the update is an object too.
            if case .offset(let offset, _) = location, revisionOffsets.contains(offset) { continue }
            added.insert(number)
        }
        var listed = Set<Int>()
        if let reference = current["/DSS"] {
            guard let store = (try? resolve(reference))?.dictValue,
                  (try? store.requireUniqueKeys(["/Type", "/Certs", "/OCSPs", "/CRLs"])) != nil else { return false }
            if let number = reference.refValue?.number { listed.insert(number) }
            for entry in store.entries {
                switch PDFDict.decodedName(entry.key) {
                case "/Type": continue
                case "/Certs", "/OCSPs", "/CRLs":
                    guard let items = (try? resolve(entry.value))?.arrayValue else { return false }
                    if let number = entry.value.refValue?.number { listed.insert(number) }
                    for item in items {
                        guard let number = item.refValue?.number else { return false }
                        listed.insert(number)
                    }
                default: return false
                }
            }
        }
        guard added.isSubset(of: listed) else { return false }
        // A signed page could name an object that did not exist yet.
        return revision.locations.keys.allSatisfy { number in
            guard let value = try? revision.object(number) else { return false }
            return !value.refers(to: introduced)
        }
    }
}

private extension PDFValue {
    func refers(to numbers: Set<Int>) -> Bool {
        switch self {
        case .ref(let number, _): return numbers.contains(number)
        case .array(let items): return items.contains { $0.refers(to: numbers) }
        case .dict(let dict): return dict.entries.contains { $0.value.refers(to: numbers) }
        default: return false
        }
    }
}
