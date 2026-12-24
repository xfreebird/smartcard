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
        let fromStdin = options.contains("--mrz-stdin")
        if let index = options.firstIndex(of: "--mrz-stdin") { options.remove(at: index) }
        var output: URL?
        if let index = options.firstIndex(of: "--photo-out"), index + 1 < options.count,
           !options[index + 1].hasPrefix("-"), !options[index + 1].isEmpty {
            output = URL(fileURLWithPath: options[index + 1])
            options.removeSubrange(index...(index + 1))
        }
        guard options.isEmpty, !pinFromStdin else {
            throw Failure("Use card [--mrz-stdin] [--photo-out NEW_FILE]. No PIN is needed.")
        }
        if let output, FileManager.default.fileExists(atPath: output.path) {
            throw FileProtectionError.outputExists
        }

        func field(_ prompt: String) throws -> String {
            if fromStdin && isatty(STDIN_FILENO) != 1 {
                guard let line = readLine(), line.utf8.count <= 32 else {
                    throw Failure("Provide the document number, birth date and expiry on separate lines.")
                }
                return line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard mode != .silent, isatty(STDIN_FILENO) == 1, let raw = getpass(prompt) else {
                throw Failure("Use --mrz-stdin to provide three lines on standard input.")
            }
            defer { memset(raw, 0, strlen(raw)) }
            return String(cString: raw)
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
        let fullBirth = document.fullBirthDate.map { "\($0.suffix(2)) \($0.dropFirst(4).prefix(2)) \($0.prefix(4))" }
        let fields: [(String, String?)] = [
            ("Surname", document.surname), ("Given names", document.givenNames),
            ("Document number", document.documentNumber), ("Personal number", document.personalNumber),
            ("Date of birth", fullBirth ?? birth), ("Document expiry", expiry),
            ("Sex", document.sex), ("Nationality", document.nationality), ("Issuing country", document.issuingState),
            ("Place of birth", document.birthPlace), ("Address", document.address)
        ]
        for (label, value) in fields {
            if let value, !value.isEmpty { print("\(label): \(value)") }
        }
        if output != nil { print("Photo saved in the original chip format.") }
    }
}
