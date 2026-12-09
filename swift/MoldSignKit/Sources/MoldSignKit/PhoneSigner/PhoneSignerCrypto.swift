import Foundation

// Phone-signer link encryption (spec/phone-signer.md §3). Built only from P-256 ECDH, HKDF-SHA256 and
// AES-256-GCM (PhoneSignerPrimitives: CryptoKit on Apple, OpenSSL on Linux) so the Kotlin and C# ports use
// their platform libraries; spec/vectors/phone-signer.json gates all of them.

/// A device's long-term key. Hosts keep `rawRepresentation` in the platform credential store.
public struct PhoneSignerIdentityKey: @unchecked Sendable {
    let key: PhoneSignerECKey

    public init() { key = PhoneSignerECKey() }

    public init(rawRepresentation: Data) throws { key = try PhoneSignerECKey(rawRepresentation: rawRepresentation) }

    public var rawRepresentation: Data { key.rawRepresentation }

    /// Compressed point, 33 bytes: what the other device stores and what the QR code carries.
    public var publicKey: Data { key.publicPoint }
}

public enum PhoneSignerHandshakeFailure: Error, Equatable {
    /// The record is not a handshake message of the expected kind and size.
    case malformed
    /// The computer that opened the session is not one this phone is paired with.
    case unknownPeer
    /// A key, the pairing secret or the transcript did not match.
    case authenticationFailed
}

enum PhoneSignerRecordType: UInt8 {
    case sessionOffer = 0x01, sessionAnswer = 0x02, pairingOffer = 0x11, pairingAnswer = 0x12, message = 0x20
    /// Phone → computer instead of an answer: "I am not the phone you are looking for".
    case reject = 0x0F
}

/// Authenticated encryption for one direction pair after a handshake. Records are strictly ordered: a
/// replayed, dropped or altered record fails authentication and the link is closed.
public final class PhoneSignerChannel: @unchecked Sendable {
    private let sendKey: Data
    private let receiveKey: Data
    private let associatedData: Data
    private let lock = NSLock()
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(sendKey: Data, receiveKey: Data, associatedData: Data) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
        self.associatedData = associatedData
    }

    public func seal(_ message: PhoneSignerMessage) throws -> Data { try seal(message.encoded()) }

    public func open(_ record: Data) throws -> PhoneSignerMessage { try PhoneSignerMessage(encoded: openBytes(record)) }

    func seal(_ plaintext: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let sealed = try PhoneSignerPrimitives.seal(plaintext, key: sendKey, nonce: Self.nonce(sent),
                                                    authenticating: associatedData)
        sent += 1
        return Data([PhoneSignerRecordType.message.rawValue]) + sealed
    }

    func openBytes(_ record: Data) throws -> Data {
        let bytes = Data(record)
        guard bytes.count >= 1 + 16, bytes[0] == PhoneSignerRecordType.message.rawValue else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        lock.lock(); defer { lock.unlock() }
        let plaintext = try PhoneSignerPrimitives.open(Data(bytes.dropFirst()), key: receiveKey, nonce: Self.nonce(received),
                                                       authenticating: associatedData)
        received += 1
        return plaintext
    }

    /// Four zero bytes, then the record counter of this direction, big-endian.
    private static func nonce(_ counter: UInt64) -> Data {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
        return bytes
    }
}

enum PhoneSignerKDF {
    static let prologue = Data("eSemnBun phone signer v1".utf8)
    /// Handshake keys are used for one message each, so their nonce is fixed.
    static let zeroNonce = Data(count: 12)

    /// A compressed point that is on the curve, or `malformed`.
    static func publicKey(_ compressed: Data) throws -> Data {
        let point = Data(compressed)
        guard PhoneSignerPrimitives.isPoint(point) else { throw PhoneSignerHandshakeFailure.malformed }
        return point
    }

    /// Raw ECDH x-coordinate (32 bytes), the form every platform library returns.
    static func agree(_ own: PhoneSignerECKey, _ other: Data) throws -> Data { try own.agree(with: other) }

    static func derive(_ material: Data, salt: Data, info: String, count: Int) -> Data {
        PhoneSignerPrimitives.hkdf(material, salt: salt, info: Data(info.utf8), count: count)
    }

    static func hash(_ data: Data) -> Data { PhoneSignerPrimitives.sha256(data) }

    static func seal(_ plaintext: Data, key: Data, authenticating: Data) throws -> Data {
        try PhoneSignerPrimitives.seal(plaintext, key: key, nonce: zeroNonce, authenticating: authenticating)
    }

    static func open(_ sealed: Data, key: Data, authenticating: Data) throws -> Data {
        try PhoneSignerPrimitives.open(sealed, key: key, nonce: zeroNonce, authenticating: authenticating)
    }

    /// What the computer puts in its pairing offer: it fixes `nonce`, and with it the connection code,
    /// before the phone has chosen its key. A computer cannot steer the code afterwards.
    static func commitment(point: Data, nonce: Data) -> Data {
        hash(prologue + Data("pair-commit".utf8) + point + nonce)
    }

    /// The digits the computer shows. `key` is shared; `nonce` stays with the computer until the owner
    /// has typed the code, so the phone cannot produce it on its own.
    static func pairingCode(key: Data, nonce: Data) -> String {
        let mac = PhoneSignerPrimitives.hmac(key: key, nonce)
        var value: UInt64 = 0
        for byte in mac.prefix(8) { value = value << 8 | UInt64(byte) }
        var modulus: UInt64 = 1
        for _ in 0..<PhoneSigner.pairingCodeLength { modulus *= 10 }
        let digits = String(value % modulus)
        return String(repeating: "0", count: PhoneSigner.pairingCodeLength - digits.count) + digits
    }

    /// Two directional keys out of 64 derived bytes.
    static func channel(_ keys: Data, computer: Bool, associatedData: Data) -> PhoneSignerChannel {
        let toPhone = Data(keys.prefix(32))
        let toComputer = Data(keys.suffix(32))
        return PhoneSignerChannel(sendKey: computer ? toPhone : toComputer, receiveKey: computer ? toComputer : toPhone,
                                  associatedData: associatedData)
    }
}

// MARK: - Session between paired devices
//
//   offer  (computer → phone): 01 ‖ Ed ‖ AEAD(k1, SHA256(Sd))        k1 from DH(Ed, Sp)
//   answer (phone → computer): 02 ‖ Ep ‖ AEAD(k2, "")                k2 and both channel keys from
//                                                                     DH(Ed,Sp) ‖ DH(Sd,Sp) ‖ DH(Ed,Ep) ‖ DH(Sd,Ep)
//
// S = long-term keys, E = fresh keys for this session; d = computer, p = phone. The computer's identity is
// readable only by the phone it addresses. Each side proves its long-term key, and the fresh keys keep
// recorded sessions unreadable if a long-term key leaks later.

public struct PhoneSignerComputerHandshake {
    private let identity: PhoneSignerIdentityKey
    private let ephemeral: PhoneSignerECKey
    private let phoneKey: Data
    private let es: Data
    /// First record the computer sends.
    public let offer: Data

    public init(identity: PhoneSignerIdentityKey, phoneKey: Data) throws {
        try self.init(identity: identity, phoneKey: phoneKey, ephemeral: PhoneSignerECKey())
    }

    /// `ephemeral` is fresh for every session; fixed only by the golden vectors.
    init(identity: PhoneSignerIdentityKey, phoneKey: Data, ephemeral: PhoneSignerECKey) throws {
        self.identity = identity
        self.ephemeral = ephemeral
        self.phoneKey = try PhoneSignerKDF.publicKey(phoneKey)
        let point = ephemeral.publicPoint
        es = try PhoneSignerKDF.agree(ephemeral, self.phoneKey)
        let salt = PhoneSignerKDF.hash(PhoneSignerKDF.prologue + Data([PhoneSignerRecordType.sessionOffer.rawValue]) + point)
        let k1 = PhoneSignerKDF.derive(es, salt: salt, info: "m1", count: 32)
        let sealedIdentity = try PhoneSignerKDF.seal(PhoneSignerKDF.hash(identity.publicKey), key: k1, authenticating: point)
        offer = Data([PhoneSignerRecordType.sessionOffer.rawValue]) + point + sealedIdentity
    }

    /// Checks the phone's answer; the returned channel is ready for `hello`.
    public func finish(answer: Data) throws -> PhoneSignerChannel {
        let bytes = Data(answer)
        if bytes.first == PhoneSignerRecordType.reject.rawValue { throw PhoneSignerHandshakeFailure.unknownPeer }
        guard bytes.count == 1 + 33 + 16, bytes[0] == PhoneSignerRecordType.sessionAnswer.rawValue else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        let phonePoint = Data(bytes.dropFirst().prefix(33))
        let phoneEphemeral = try PhoneSignerKDF.publicKey(phonePoint)
        let transcript = PhoneSignerKDF.hash(PhoneSignerKDF.prologue + offer
                                             + Data([PhoneSignerRecordType.sessionAnswer.rawValue]) + phonePoint)
        let ss = try PhoneSignerKDF.agree(identity.key, phoneKey)
        let ee = try PhoneSignerKDF.agree(ephemeral, phoneEphemeral)
        let se = try PhoneSignerKDF.agree(identity.key, phoneEphemeral)
        let material = es + ss + ee + se
        let keys = PhoneSignerKDF.derive(material, salt: transcript, info: "session", count: 96)
        _ = try PhoneSignerKDF.open(Data(bytes.suffix(16)), key: Data(keys.prefix(32)), authenticating: transcript)
        return PhoneSignerKDF.channel(Data(keys.suffix(64)), computer: true, associatedData: transcript)
    }
}

public enum PhoneSignerPhoneHandshake {
    /// True when the first record of a link starts pairing rather than a session.
    public static func isPairingOffer(_ record: Data) -> Bool {
        Data(record).first == PhoneSignerRecordType.pairingOffer.rawValue
    }

    /// Answers a session offer. `computers` are the paired computers' public keys; the one that opened
    /// the session is returned. The computer is proven only by its first channel message, so the phone
    /// shows nothing before that message opens.
    public static func answer(offer: Data, identity: PhoneSignerIdentityKey,
                              computers: [Data]) throws -> (answer: Data, channel: PhoneSignerChannel, computer: Data) {
        try answer(offer: offer, identity: identity, computers: computers, ephemeral: PhoneSignerECKey())
    }

    static func answer(offer: Data, identity: PhoneSignerIdentityKey, computers: [Data],
                       ephemeral: PhoneSignerECKey) throws -> (answer: Data, channel: PhoneSignerChannel, computer: Data) {
        let bytes = Data(offer)
        guard bytes.count == 1 + 33 + 48, bytes[0] == PhoneSignerRecordType.sessionOffer.rawValue else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        let point = Data(bytes.dropFirst().prefix(33))
        let computerEphemeral = try PhoneSignerKDF.publicKey(point)
        let es = try PhoneSignerKDF.agree(identity.key, computerEphemeral)
        let salt = PhoneSignerKDF.hash(PhoneSignerKDF.prologue + Data([PhoneSignerRecordType.sessionOffer.rawValue]) + point)
        let k1 = PhoneSignerKDF.derive(es, salt: salt, info: "m1", count: 32)
        let keyHash = try PhoneSignerKDF.open(Data(bytes.suffix(48)), key: k1, authenticating: point)
        guard let computer = computers.first(where: { PhoneSignerKDF.hash($0) == keyHash }) else {
            throw PhoneSignerHandshakeFailure.unknownPeer
        }
        let computerKey = try PhoneSignerKDF.publicKey(computer)
        let ownPoint = ephemeral.publicPoint
        let transcript = PhoneSignerKDF.hash(PhoneSignerKDF.prologue + bytes
                                             + Data([PhoneSignerRecordType.sessionAnswer.rawValue]) + ownPoint)
        let ss = try PhoneSignerKDF.agree(identity.key, computerKey)
        let ee = try PhoneSignerKDF.agree(ephemeral, computerEphemeral)
        let se = try PhoneSignerKDF.agree(ephemeral, computerKey)
        let material = es + ss + ee + se
        let keys = PhoneSignerKDF.derive(material, salt: transcript, info: "session", count: 96)
        let confirmation = try PhoneSignerKDF.seal(Data(), key: Data(keys.prefix(32)), authenticating: transcript)
        return (Data([PhoneSignerRecordType.sessionAnswer.rawValue]) + ownPoint + confirmation,
                PhoneSignerKDF.channel(Data(keys.suffix(64)), computer: false, associatedData: transcript), computer)
    }

    /// Answers a pairing offer with this phone's key and name, readable only by the computer whose code
    /// was scanned. The computer is stored only after the owner typed the connection code it shows and
    /// `check` accepted it.
    public static func answerPairing(offer: Data, identity: PhoneSignerIdentityKey, pairing: PhoneSignerPairingOffer,
                                     phoneName: String) throws -> (answer: Data, channel: PhoneSignerChannel,
                                                                    check: PhoneSignerPairingCheck) {
        try answerPairing(offer: offer, identity: identity, pairing: pairing, phoneName: phoneName,
                          ephemeral: PhoneSignerECKey())
    }

    static func answerPairing(offer: Data, identity: PhoneSignerIdentityKey, pairing: PhoneSignerPairingOffer,
                              phoneName: String, ephemeral: PhoneSignerECKey) throws
        -> (answer: Data, channel: PhoneSignerChannel, check: PhoneSignerPairingCheck) {
        let bytes = Data(offer)
        guard bytes.count == 1 + 33 + 32, bytes[0] == PhoneSignerRecordType.pairingOffer.rawValue else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        let computerPoint = Data(bytes.dropFirst().prefix(33))
        let computerEphemeral = try PhoneSignerKDF.publicKey(computerPoint)
        let computerKey = try PhoneSignerKDF.publicKey(pairing.computerKey)
        let ownPoint = ephemeral.publicPoint
        let transcript = PhoneSignerKDF.hash(PhoneSignerKDF.prologue + bytes
                                             + Data([PhoneSignerRecordType.pairingAnswer.rawValue]) + ownPoint)
        let ee = try PhoneSignerKDF.agree(ephemeral, computerEphemeral)
        let se = try PhoneSignerKDF.agree(ephemeral, computerKey)
        let shared = pairing.secret + ee + se
        let k = PhoneSignerKDF.derive(shared, salt: transcript, info: "pair-m2", count: 32)
        let sealed = try PhoneSignerKDF.seal(identity.publicKey + Data(PhoneSigner.deviceName(phoneName).utf8), key: k,
                                             authenticating: transcript)
        let final = PhoneSignerKDF.hash(transcript + sealed)
        let es = try PhoneSignerKDF.agree(identity.key, computerEphemeral)
        let keys = PhoneSignerKDF.derive(shared + es, salt: final, info: "pair-session", count: 64)
        let codeKey = PhoneSignerKDF.derive(shared + es, salt: final, info: "pair-code", count: 32)
        return (Data([PhoneSignerRecordType.pairingAnswer.rawValue]) + ownPoint + sealed,
                PhoneSignerKDF.channel(keys, computer: false, associatedData: final),
                PhoneSignerPairingCheck(commitment: Data(bytes.suffix(32)), point: computerPoint, key: codeKey))
    }
}

/// The phone's last check before it stores a computer.
public struct PhoneSignerPairingCheck: Sendable {
    let commitment: Data
    let point: Data
    let key: Data

    /// True when `nonce` is the one the computer committed to in its offer and `code`, as the owner
    /// typed it, is the connection code that follows from it.
    public func accepts(code: String, nonce: Data) -> Bool {
        PhoneSignerKDF.commitment(point: point, nonce: Data(nonce)) == commitment
            && PhoneSignerKDF.pairingCode(key: key, nonce: Data(nonce)) == code
    }
}

// MARK: - Pairing
//
//   offer  (computer → phone): 11 ‖ Ed ‖ SHA256(P ‖ "pair-commit" ‖ Ed ‖ nonce)
//   answer (phone → computer): 12 ‖ Ep ‖ AEAD(k, Sp ‖ phone name)   k from secret ‖ DH(Ed,Ep) ‖ DH(Sd,Ep)
//
// The phone knows Sd and the one-time secret from the scanned code, so only it can produce the answer and
// only the computer that showed the code can read it. The computer then shows a short connection code
// (from the shared keys and its nonce) that the owner types on the phone: the computer checks the digits,
// reveals the nonce, and the phone checks both against the commitment.

public struct PhoneSignerComputerPairing {
    private let identity: PhoneSignerIdentityKey
    private let ephemeral: PhoneSignerECKey
    private let nonce: Data
    public let pairing: PhoneSignerPairingOffer
    /// First record the computer sends.
    public let offer: Data

    /// What the computer knows once a phone answered the offer.
    public struct Answer {
        public let channel: PhoneSignerChannel
        public let phoneKey: Data
        public let phoneName: String
        /// The digits to show; the owner types them on the phone.
        public let code: String
        /// Sent to the phone only after it returned the right code.
        public let nonce: Data
    }

    /// A fresh code for `computerName`.
    public init(identity: PhoneSignerIdentityKey, computerName: String) {
        self.init(identity: identity, computerName: computerName, ephemeral: PhoneSignerECKey(),
                  secret: PhoneSignerPrimitives.random(PhoneSignerPairingOffer.secretBytes),
                  nonce: PhoneSignerPrimitives.random(16))
    }

    /// Everything random is passed in; fixed only by the golden vectors.
    init(identity: PhoneSignerIdentityKey, computerName: String, ephemeral: PhoneSignerECKey, secret: Data, nonce: Data) {
        self.identity = identity
        self.ephemeral = ephemeral
        self.nonce = nonce
        pairing = PhoneSignerPairingOffer(computerKey: identity.publicKey, secret: secret, computerName: computerName)
        let point = ephemeral.publicPoint
        offer = Data([PhoneSignerRecordType.pairingOffer.rawValue]) + point
            + PhoneSignerKDF.commitment(point: point, nonce: nonce)
    }

    public func finish(answer: Data) throws -> Answer {
        let bytes = Data(answer)
        if bytes.first == PhoneSignerRecordType.reject.rawValue { throw PhoneSignerHandshakeFailure.unknownPeer }
        guard bytes.count >= 1 + 33 + 33 + 1 + 16, bytes.count <= 1 + 33 + 33 + 4 * PhoneSigner.maxNameLength + 16,
              bytes[0] == PhoneSignerRecordType.pairingAnswer.rawValue else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        let phonePoint = Data(bytes.dropFirst().prefix(33))
        let sealed = Data(bytes.dropFirst(34))
        let phoneEphemeral = try PhoneSignerKDF.publicKey(phonePoint)
        let transcript = PhoneSignerKDF.hash(PhoneSignerKDF.prologue + offer
                                             + Data([PhoneSignerRecordType.pairingAnswer.rawValue]) + phonePoint)
        let ee = try PhoneSignerKDF.agree(ephemeral, phoneEphemeral)
        let se = try PhoneSignerKDF.agree(identity.key, phoneEphemeral)
        let shared = pairing.secret + ee + se
        let k = PhoneSignerKDF.derive(shared, salt: transcript, info: "pair-m2", count: 32)
        let plain = try PhoneSignerKDF.open(sealed, key: k, authenticating: transcript)
        let phoneKey = Data(plain.prefix(33))
        guard plain.count > 33, let name = String(data: Data(plain.dropFirst(33)), encoding: .utf8),
              !name.isEmpty, name.unicodeScalars.count <= PhoneSigner.maxNameLength else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        let final = PhoneSignerKDF.hash(transcript + sealed)
        let es = try PhoneSignerKDF.agree(ephemeral, try PhoneSignerKDF.publicKey(phoneKey))
        let keys = PhoneSignerKDF.derive(shared + es, salt: final, info: "pair-session", count: 64)
        let codeKey = PhoneSignerKDF.derive(shared + es, salt: final, info: "pair-code", count: 32)
        return Answer(channel: PhoneSignerKDF.channel(keys, computer: true, associatedData: final), phoneKey: phoneKey,
                      phoneName: name, code: PhoneSignerKDF.pairingCode(key: codeKey, nonce: nonce), nonce: nonce)
    }
}
