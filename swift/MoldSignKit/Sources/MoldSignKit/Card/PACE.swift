import Foundation

/// Explicitly supported TR-03110 ECDH Generic Mapping / AES-CBC-CMAC suites.
struct PACEParameters: Equatable {
    let protocolOID: Data
    let parameterID: UInt8
    let keyLength: Int
    static let prefix = Data(hex: "04007F000702020402")

    init(cardAccess: Data) throws {
        let bytes = Data(cardAccess)
        guard bytes.count <= 4096 else { throw RomanianCEIError.invalidResponse }
        let root = try DER.element(bytes, at: 0)
        guard root.tag == 0x31, root.range.upperBound == bytes.count else { throw RomanianCEIError.invalidResponse }
        var candidates: [PACEParameters] = [], position = root.content.lowerBound, entries = 0
        while position < root.content.upperBound {
            entries += 1
            let entry = try DER.element(bytes, at: position)
            guard entries <= 32, entry.tag == 0x30, entry.range.upperBound <= root.content.upperBound else {
                throw RomanianCEIError.invalidResponse
            }
            position = entry.range.upperBound
            let oid = try DER.element(bytes, at: entry.content.lowerBound)
            guard oid.tag == 6, oid.range.upperBound <= entry.content.upperBound else { throw RomanianCEIError.invalidResponse }
            let value = Data(bytes[oid.content])
            guard value.count == 10, value.prefix(9) == Self.prefix, let suite = value.last,
                  (2...4).contains(suite) else { continue }
            let version = try DER.element(bytes, at: oid.range.upperBound)
            guard version.tag == 2, bytes[version.content].elementsEqual([2]),
                  version.range.upperBound < entry.content.upperBound else { throw RomanianCEIError.invalidResponse }
            let parameter = try DER.element(bytes, at: version.range.upperBound)
            guard parameter.tag == 2, parameter.content.count == 1,
                  parameter.range.upperBound == entry.content.upperBound else { throw RomanianCEIError.invalidResponse }
            let id = bytes[parameter.content.lowerBound]
            guard [12, 13, 15, 16].contains(id) else { continue }
            candidates.append(.init(protocolOID: value, parameterID: id, keyLength: [2: 16, 3: 24, 4: 32][suite]!))
        }
        guard let selected = candidates.max(by: { $0.keyLength < $1.keyLength }) else { throw RomanianCEIError.unsupportedPACE }
        self = selected
    }

    private init(protocolOID: Data, parameterID: UInt8, keyLength: Int) {
        self.protocolOID = protocolOID; self.parameterID = parameterID; self.keyLength = keyLength
    }

    func derive(_ secret: Data, counter: UInt8) throws -> Data {
        Data(try CEIPrimitives.hash(secret + Data([0, 0, 0, counter]), bits: keyLength == 16 ? 160 : 256).prefix(keyLength))
    }

    func token(publicPoint: Data, key: Data) throws -> Data {
        let content = DER.tlv(6, protocolOID) + DER.tlv(0x86, publicPoint)
        // 7F49 is an application-class, two-byte tag; the payload remains ordinary DER length encoding.
        let encoded = Data([0x7F]) + DER.tlv(0x49, content)
        return Data(try CEIPrimitives.cmac(encoded, key: key).prefix(8))
    }
}

enum PACE {
    static func readParameters(on transport: CardTransport) throws -> PACEParameters {
        _ = try CEIAPDU.checked(Data([0, 0xA4, 0, 0x0C, 2, 0x3F, 0]), on: transport)
        return try PACEParameters(cardAccess: CEIAPDU.file(0x011C, tag: 0x31, on: transport))
    }

    /// The caller has selected the national application. One attempt; no BAC or other profile fallback.
    static func establish(on transport: CardTransport, parameters: PACEParameters, can: String, reportCANRejection: Bool = false) throws -> PACESecureTransport {
        guard RomanianCEIProfile.acceptsCAN(can) else { throw RomanianCEIError.invalidInput }
        let agreement = try PACEAgreement(parameterID: parameters.parameterID)
        let setup = DER.tlv(0x80, parameters.protocolOID) + DER.tlv(0x83, Data([2])) + DER.tlv(0x84, Data([parameters.parameterID]))
        _ = try CEIAPDU.checked(Data([0, 0x22, 0xC1, 0xA4, UInt8(setup.count)]) + setup, on: transport)

        func generalAuthenticate(_ tag: UInt8?, _ value: Data, expecting: UInt8, final: Bool = false) throws -> Data {
            let container = DER.tlv(0x7C, tag.map { DER.tlv($0, value) } ?? Data())
            guard container.count <= 255 else { throw RomanianCEIError.invalidInput }
            let response = try CEIAPDU.checked(Data([final ? 0 : 0x10, 0x86, 0, 0, UInt8(container.count)]) + container + Data([0]), on: transport)
            let outer = try DER.element(response, at: 0)
            guard outer.tag == 0x7C, outer.range.upperBound == response.count else { throw RomanianCEIError.invalidResponse }
            let inner = try DER.element(response, at: outer.content.lowerBound)
            guard inner.tag == expecting, inner.range.upperBound == outer.content.upperBound else { throw RomanianCEIError.invalidResponse }
            return Data(response[inner.content])
        }

        let encryptedNonce = try generalAuthenticate(nil, Data(), expecting: 0x80)
        guard encryptedNonce.count >= 16, encryptedNonce.count <= 64, encryptedNonce.count % 16 == 0 else {
            throw RomanianCEIError.invalidResponse
        }
        var password = Data(can.utf8)
        var passwordKey = Data()
        var nonce = Data(), secret = Data(), encryptionKey = Data(), macKey = Data()
        defer {
            password.resetBytes(in: 0..<password.count); passwordKey.resetBytes(in: 0..<passwordKey.count)
            nonce.resetBytes(in: 0..<nonce.count); secret.resetBytes(in: 0..<secret.count)
            encryptionKey.resetBytes(in: 0..<encryptionKey.count); macKey.resetBytes(in: 0..<macKey.count)
        }
        passwordKey = try parameters.derive(password, counter: 3)
        nonce = try CEIPrimitives.aes(encryptedNonce, key: passwordKey, iv: Data(count: 16), encrypt: false)
        let mappingPoint = try agreement.publicPoint()
        let cardMappingPoint = try generalAuthenticate(0x81, mappingPoint, expecting: 0x82)
        try agreement.map(nonce: nonce, peer: cardMappingPoint)
        let publicPoint = try agreement.publicPoint()
        let cardPoint = try generalAuthenticate(0x83, publicPoint, expecting: 0x84)
        secret = try agreement.sharedSecret(peer: cardPoint)
        encryptionKey = try parameters.derive(secret, counter: 1)
        macKey = try parameters.derive(secret, counter: 2)
        let terminalToken = try parameters.token(publicPoint: cardPoint, key: macKey)
        let cardToken: Data
        do {
            cardToken = try generalAuthenticate(0x85, terminalToken, expecting: 0x86, final: true)
        } catch CardError.apduError(0x6300) where reportCANRejection {
            // Only an explicit rejection of the final CAN proof invalidates a saved number.
            throw ContactlessEID.Failure.accessNumberRejected
        }
        let expected = try parameters.token(publicPoint: publicPoint, key: macKey)
        guard CEIPrimitives.equal(cardToken, expected) else { throw CardError.macVerificationFailed }
        return PACESecureTransport(base: transport, encryptionKey: encryptionKey, macKey: macKey)
    }
}
