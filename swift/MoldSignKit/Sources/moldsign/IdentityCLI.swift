import Foundation
import MoldSignKit
#if canImport(Glibc)
import Glibc
#endif

/// This is an explicit, one-shot chip read. Signing does not call this command,
/// and neither the desktop vault nor the signing PIN is consulted.
enum IdentityCLI {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    private static func date(_ text: String) throws -> String {
        let parts = text.split(separator: " ")
        guard parts.map(\.count) == [2, 2, 4],
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let day = Int(parts[0]), let month = Int(parts[1]), let year = Int(parts[2]),
              year >= 1900 else { throw Failure("Use DD MM YYYY for both dates.") }
        let calendar = Calendar(identifier: .gregorian)
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar) else { throw Failure("Enter a valid calendar date.") }
        return String(parts[2].suffix(2)) + parts[1] + parts[0]
    }

    static func run(arguments: [String], reader: String?, pinFromStdin: Bool, mode: CLIOutput) throws {
        var options = arguments
        func take(_ flag: String) -> Bool {
            guard let i = options.firstIndex(of: flag) else { return false }
            options.remove(at: i)
            return true
        }
        func destination(_ flag: String) throws -> URL? {
            guard let i = options.firstIndex(of: flag) else { return nil }
            guard i + 1 < options.count, !options[i+1].isEmpty, !options[i+1].hasPrefix("-") else {
                throw Failure("Choose a new output file.")
            }
            let url = URL(fileURLWithPath: options[i+1]).standardizedFileURL
            options.removeSubrange(i...i+1)
            if FileManager.default.fileExists(atPath: url.path) { throw FileProtectionError.outputExists }
            return url
        }
        let mrz = take("--mrz-stdin"), can = take("--can-stdin"), canPrompt = take("--can-prompt")
        let fromStdin = mrz || can
        let output = try destination("--photo-out"), ink = try destination("--handwriting-out")
        guard options.isEmpty, !pinFromStdin, [mrz, can, canPrompt].filter({ $0 }).count <= 1,
              ink == nil || ((can || canPrompt) && ink != output) else {
            throw Failure("Use --mrz-stdin for MD or --can-stdin / --can-prompt for CEI. Choose distinct new files.")
        }

        func field(_ prompt: String) throws -> String {
            if fromStdin && isatty(STDIN_FILENO) != 1 {
                guard let line = readLine(), line.utf8.count <= 32 else {
                    throw Failure(can ? "Provide a six-digit CAN." : "Provide the document number, birth date and expiry on separate lines.")
                }
                return line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard mode != .silent, isatty(STDIN_FILENO) == 1, let raw = getpass(prompt) else {
                throw Failure(can || canPrompt ? "Use --can-stdin with a six-digit CAN." : "Use --mrz-stdin to provide three lines on standard input.")
            }
            defer { memset(raw, 0, strlen(raw)) }
            return String(cString: raw)
        }

        if can || canPrompt {
            let code = try field("CAN (6 digits): ")
            guard RomanianCEIProfile.acceptsCAN(code) else { throw Failure("Provide a six-digit CAN.") }
            let service = SigningService()
            var selected: String?
            service.transportFactory = { name in
                let connection = try PCSCTransport(readerName: name)
                selected = connection.readerName
                return connection
            }
            service.identityTransportFactory = { name in
                let connection = try PCSCTransport(readerName: name, exclusive: true)
                try connection.reset()
                return connection
            }
            let signer = try service.readCertificate(reader: reader)
            guard signer.country == .romania, let selected else { throw Failure("A Romanian CEI is required.") }
            let images = try service.readRomanianImages(reader: selected, expectedCertificate: signer.der, can: code)
            guard let doc = images.document, ink == nil || images.handwriting != nil else {
                throw Failure("The requested CEI data is unavailable.")
            }
            if let output { try ProtectedFileIO.saveNew(doc.portrait, to: output) }
            if let ink, let signature = images.handwriting { try ProtectedFileIO.saveNew(signature, to: ink) }
            describe(doc, birth: doc.birthDate, expiry: doc.expiryDate, photo: output != nil)
            if ink != nil { print("Handwriting saved in the original chip format.") }
            return
        }
        let number = try field("Document number: ").uppercased()
        let birth = try field("Date of birth (DD MM YYYY): ")
        let expiry = try field("Document expiry (DD MM YYYY): ")
        let birthCode = try date(birth), expiryCode = try date(expiry)
        guard TravelDocumentReader.validInput(documentNumber: number, birthDate: birthCode, expiryDate: expiryCode) else {
            throw Failure("Check the document number and both dates.")
        }
        let document: IdentityDocument
        do {
            let connection = try PCSCTransport(readerName: reader, exclusive: true)
            defer { connection.disconnect() }
            try connection.reset()
            document = try TravelDocumentReader.read(transport: connection, documentNumber: number,
                                                     birthDate: birthCode, expiryDate: expiryCode)
        } catch TravelDocumentReader.Failure.integrityFailed {
            throw Failure("Chip integrity check failed. No details or photo were exported.")
        } catch is TravelDocumentReader.Failure {
            throw Failure("The chip could not be read. Check the card and printed details.")
        }
        if let output { try ProtectedFileIO.saveNew(document.portrait, to: output) }
        describe(document, birth: birth, expiry: expiry, photo: output != nil)
    }

    private static func describe(_ document: IdentityDocument, birth: String, expiry: String, photo: Bool) {
        let fullBirth = document.fullBirthDate.map { "\($0.suffix(2)) \($0.dropFirst(4).prefix(2)) \($0.prefix(4))" }
        let fields: [(String, String?)] = [
            ("Surname", document.surname), ("Given names", document.givenNames),
            ("Document number", document.documentNumber), ("Personal number", document.personalNumber),
            (birth.count == 6 && fullBirth == nil ? "Date of birth (YYMMDD)" : "Date of birth", fullBirth ?? birth),
            (expiry.count == 6 ? "Document expiry (YYMMDD)" : "Document expiry", expiry),
            ("Sex", document.sex), ("Nationality", document.nationality), ("Issuing country", document.issuingState),
            ("Place of birth", document.birthPlace), ("Address", document.address)
        ]
        for (label, value) in fields {
            if let value, !value.isEmpty { print("\(label): \(value)") }
        }
        if photo { print("Photo saved in the original chip format.") }
    }
}
