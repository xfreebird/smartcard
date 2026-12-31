import Foundation

/// The card's three PIN objects that hold the holder's PIN.
///
/// The vendor's driver keeps them equal: its "change PIN" rewrites all three, in `changeOrder`
/// (re/lua_extracted: `token-cosmox-ida` `change_pin`). eSemnBun verifies only `.main` before signing.
public enum CardPINReference: UInt8, CaseIterable, Sendable {
    /// "PIN QSCD" (0A), local to the eSIGN application.
    case signature = 0x0A
    /// "PIN ENC" (0B), local to the Generic application.
    case encryption = 0x0B
    /// "PIN" (03) under the master file.
    case main = 0x03

    /// The vendor's order. The main PIN goes last, so signing keeps working with the current PIN
    /// until the whole change is through.
    public static let changeOrder: [CardPINReference] = [.signature, .encryption, .main]
}

/// Tries left on the main PIN and on the unblocking code, read without spending one.
public struct CardPINStatus: Equatable, Sendable {
    public let triesLeft: Int
    public let maxTries: Int
    /// nil when the card does not disclose the unblocking code's counter.
    public let pukTriesLeft: Int?
    public let pukMaxTries: Int?

    public var isBlocked: Bool { triesLeft == 0 }

    public init(triesLeft: Int, maxTries: Int, pukTriesLeft: Int? = nil, pukMaxTries: Int? = nil) {
        self.triesLeft = triesLeft
        self.maxTries = maxTries
        self.pukTriesLeft = pukTriesLeft
        self.pukMaxTries = pukMaxTries
    }
}

/// What a PIN may look like for a change.
///
/// The card stores each PIN as eight bytes. The vendor's dialog asks for eight digits, and its driver
/// pads a shorter PIN with FF for the main PIN but not for the other two. With eight characters on
/// both sides the padded and the unpadded form are the same bytes, so that is the only case offered.
public enum CardPINRules {
    public static let length = 8

    public static func isValidNew(_ pin: String) -> Bool {
        pin.utf8.count == length && pin.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }

    /// The current PIN can be anything the card was given, as long as it fills the eight bytes.
    public static func isChangeableCurrent(_ pin: String) -> Bool {
        pin.utf8.count == length && pin.utf8.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
    }

    public static func validateChange(current: String, new: String) throws {
        guard isValidNew(new) else { throw PINChangeError.newPINFormat }
        guard isChangeableCurrent(current) else { throw PINChangeError.currentPINLength }
        guard current != new else { throw PINChangeError.newPINSameAsCurrent }
    }
}

public enum PINChangeStep: Equatable, Sendable {
    case checkingCard
    case checkingCurrentPIN
    case changing(CardPINReference)
    case done
}

/// Why a PIN change stopped. `changed` lists the PIN objects that already hold the new PIN: the three
/// changes are separate commands, so a stop in the middle leaves them out of step until the change is
/// run again with the same two PINs.
public enum PINChangeError: Error, Equatable, LocalizedError {
    /// The new PIN is not eight digits. Nothing was sent.
    case newPINFormat
    /// The current PIN is not eight characters. Nothing was sent.
    case currentPINLength
    /// Nothing was sent.
    case newPINSameAsCurrent
    /// The card refused the current PIN. Nothing was changed; one try was spent on the main PIN.
    case wrongPIN(remaining: Int)
    case blocked(at: CardPINReference, changed: [CardPINReference])
    /// This PIN object accepts neither the current nor (when it was safe to ask) the new PIN.
    case differentPIN(at: CardPINReference, remaining: Int, changed: [CardPINReference])
    /// The change command for this PIN went out and no trustworthy answer came back: it holds either
    /// the current or the new PIN. Never retried automatically.
    case outcomeUnknown(at: CardPINReference, changed: [CardPINReference])
    /// The card answered the change, or the check after it, with another status.
    case refused(at: CardPINReference, status: UInt16, changed: [CardPINReference])
    /// The card stopped answering before the change for this PIN was sent.
    case stopped(before: CardPINReference, changed: [CardPINReference])

    /// PIN objects that hold the new PIN after this stop.
    public var changed: [CardPINReference] {
        switch self {
        case .newPINFormat, .currentPINLength, .newPINSameAsCurrent, .wrongPIN: return []
        case .blocked(_, let changed), .differentPIN(_, _, let changed), .outcomeUnknown(_, let changed),
             .refused(_, _, let changed), .stopped(_, let changed): return changed
        }
    }

    /// True when the PIN that signing uses may no longer be the one the holder typed as current.
    public var mainPINMayHaveChanged: Bool {
        if changed.contains(.main) { return true }
        if case .outcomeUnknown(.main, _) = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .newPINFormat: return "The new PIN must be 8 digits"
        case .currentPINLength: return "Only an 8-character PIN can be changed here"
        case .newPINSameAsCurrent: return "The new PIN is the same as the current one"
        case .wrongPIN(let remaining): return "Wrong PIN, \(remaining) attempts remaining; nothing was changed"
        case .blocked(let at, _): return "PIN blocked (\(at))"
        case .differentPIN(let at, let remaining, _):
            return "The card's \(at) PIN is not the current PIN (\(remaining) attempts remaining)"
        case .outcomeUnknown(let at, _): return "The card stopped answering while its \(at) PIN was being changed"
        case .refused(let at, let status, _): return String(format: "The card refused the change of its \(at) PIN: %04X", status)
        case .stopped(let before, _): return "The card stopped answering before its \(before) PIN was changed"
        }
    }
}

/// What to tell the holder after a PIN change stopped, in order. Every app maps these to its own words, so
/// the same stop reads the same on every platform.
public enum PINChangeMessage: Equatable, Sendable {
    case newPINFormat, currentPINLength, newPINSameAsCurrent
    /// Nothing was changed.
    case wrongPIN(remaining: Int)
    /// The PIN is blocked and nothing was changed.
    case blocked
    /// One of the card's PIN objects is blocked; the change stopped there.
    case anotherPINBlocked
    /// The card's PIN objects do not hold the same PIN.
    case differentPIN(remaining: Int)
    case refused(status: UInt16)
    /// The card stopped answering.
    case interrupted
    /// The same change, with the same two PINs, finishes it.
    case runAgain
    case signingUsesCurrentPIN
    case signingMayUseNewPIN
}

/// What happens to a PIN the app saved for this card.
public enum SavedPINAction: Equatable, Sendable {
    case keep
    /// The PIN for signing is the new one.
    case replace
    /// It is no longer known which PIN signs: a saved one could spend a try.
    case delete
}

extension PINChangeError {
    public var messages: [PINChangeMessage] {
        let signing: PINChangeMessage = mainPINMayHaveChanged ? .signingMayUseNewPIN : .signingUsesCurrentPIN
        switch self {
        case .newPINFormat: return [.newPINFormat]
        case .currentPINLength: return [.currentPINLength]
        case .newPINSameAsCurrent: return [.newPINSameAsCurrent]
        case .wrongPIN(let remaining): return [.wrongPIN(remaining: remaining)]
        case .blocked(.main, let changed) where changed.isEmpty: return [.blocked]
        case .blocked: return [.anotherPINBlocked, signing]
        case .differentPIN(_, let remaining, _): return [.differentPIN(remaining: remaining), signing]
        case .refused(_, let status, _): return [.refused(status: status), .runAgain, signing]
        case .outcomeUnknown, .stopped: return [.interrupted, .runAgain, signing]
        }
    }

    public var savedPINAction: SavedPINAction {
        if changed.contains(.main) { return .replace }
        return mainPINMayHaveChanged ? .delete : .keep
    }
}

extension CosmoXCard {
    static let signatureADF = Data(hex: "E828BD080FA000000167455349474E")

    func selectSignatureADF() throws {
        let apdu = Data([0x00, 0xA4, 0x04, 0x04, UInt8(Self.signatureADF.count)]) + Self.signatureADF + Data([0x00])
        let (_, sw) = try smTransmit(apdu)
        try checkSW(sw)
    }

    /// Tries left on the main PIN and the unblocking code. No PIN is sent and no try is spent: this is the
    /// vendor driver's GET DATA for the objects' control parameters (`get_DOCP`).
    public func readPINStatus() throws -> CardPINStatus {
        try requireLocalReader()
        try selectMF()
        guard let pin = try pinCounters(reference: CardPINReference.main.rawValue) else { throw CardError.cardNotResponding }
        let puk = try pinCounters(reference: 0x04)
        return CardPINStatus(triesLeft: pin.left, maxTries: pin.max, pukTriesLeft: puk?.left, pukMaxTries: puk?.max)
    }

    private func pinCounters(reference: UInt8) throws -> (left: Int, max: Int)? {
        let command = Data([0x00, 0xCB, 0x3F, 0xFF, 0x0A, 0x4D, 0x08, 0x70, 0x06, 0xBF, 0x81, reference, 0x02, 0xA0, 0x80, 0x00])
        let (data, sw) = try smTransmit(command)
        guard sw == Data([0x90, 0x00]) else { return nil }
        return Self.pinCounters(inControlParameters: data, reference: reference)
    }

    /// 70 { BF 81 <reference> { A0 { 80 stored length, 9A maximum tries, 9B tries left, … } } }.
    /// Anything else reads as no answer, never as a number.
    static func pinCounters(inControlParameters data: Data, reference: UInt8) -> (left: Int, max: Int)? {
        guard let template = BERTLV.first(0x70, in: data),
              let object = BERTLV.first(0xBF8100 | UInt32(reference), in: template),
              let parameters = BERTLV.first(0xA0, in: object),
              let maximum = BERTLV.first(0x9A, in: parameters), maximum.count == 1,
              let left = BERTLV.first(0x9B, in: parameters), left.count == 1 else { return nil }
        return (Int(left[left.startIndex]), Int(maximum[maximum.startIndex]))
    }

    /// Changes the holder's PIN on all three PIN objects, as the vendor's software does.
    ///
    /// Requires `authenticate()`. Order: read the certificate and compare it (another card never
    /// receives a PIN), read the counters, check the current PIN with the command signing uses, then
    /// for the signature, encryption and main PIN: select its application, CHANGE REFERENCE DATA,
    /// VERIFY with the new PIN. Stops at the first thing that is not a plain success and never repeats
    /// a command. Running it again with the same two PINs finishes a change that stopped half-way.
    ///
    /// - Returns: the counters after the change, nil when the card could not be read once more.
    @discardableResult
    public func changePIN(current: String, new: String, expectedCertificateDER: Data?,
                          progress: ((PINChangeStep) -> Void)? = nil) throws -> CardPINStatus? {
        try CardPINRules.validateChange(current: current, new: new)
        try requireLocalReader()
        let currentBytes = Data(current.utf8), newBytes = Data(new.utf8)

        progress?(.checkingCard)
        try selectMF()
        try selectGenericADF()
        let certificate = try readCertificate()
        if let expectedCertificateDER, certificate != expectedCertificateDER { throw CardError.cardChanged }
        let before = try readPINStatus()
        guard !before.isBlocked else { throw PINChangeError.blocked(at: .main, changed: []) }

        progress?(.checkingCurrentPIN)
        try selectGenericADF()
        do { try verifyPIN(current) }
        catch CardError.wrongPIN(let remaining?) { throw PINChangeError.wrongPIN(remaining: remaining) }
        catch CardError.pinBlocked { throw PINChangeError.blocked(at: .main, changed: []) }

        var changed: [CardPINReference] = []
        let order = CardPINReference.changeOrder
        for (index, reference) in order.enumerated() {
            progress?(.changing(reference))
            do { try selectHome(of: reference) }
            catch { throw PINChangeError.stopped(before: reference, changed: changed) }

            let status: UInt16
            do { status = try pinCommand(0x24, p2: reference.rawValue | 0x80, data: currentBytes + newBytes) }
            catch { throw PINChangeError.outcomeUnknown(at: reference, changed: changed) }

            var alreadyNew = false
            switch status {
            case 0x9000:
                changed.append(reference)
            case 0x6983, 0x6984:
                throw PINChangeError.blocked(at: reference, changed: changed)
            case 0x6300...0x63FF:
                // An earlier change that stopped half-way leaves this PIN already new. Ask only when a
                // wrong guess still leaves a try.
                let remaining = Int(status & 0x0F)
                guard remaining >= 2 else {
                    throw PINChangeError.differentPIN(at: reference, remaining: remaining, changed: changed)
                }
                alreadyNew = true
            default:
                throw PINChangeError.refused(at: reference, status: status, changed: changed)
            }

            // The vendor verifies the new PIN after each change; the same command tells an already
            // changed PIN from a different one.
            let confirmation: UInt16
            do {
                if reference == .main { try selectMF() }
                confirmation = try pinCommand(0x20, p2: reference == .main ? reference.rawValue : reference.rawValue | 0x80,
                                              data: newBytes)
            } catch {
                if alreadyNew { throw PINChangeError.outcomeUnknown(at: reference, changed: changed) }
                // The card confirmed this change under the session's MAC; only the check after it is missing.
                if index == order.count - 1 { break }
                throw PINChangeError.stopped(before: order[index + 1], changed: changed)
            }
            switch confirmation {
            case 0x9000:
                if alreadyNew { changed.append(reference) }
            case 0x6300...0x63FF where alreadyNew:
                throw PINChangeError.differentPIN(at: reference, remaining: Int(confirmation & 0x0F), changed: changed)
            case 0x6983, 0x6984:
                throw PINChangeError.blocked(at: reference, changed: changed)
            default:
                throw PINChangeError.refused(at: reference, status: confirmation, changed: changed)
            }
        }
        progress?(.done)
        return try? readPINStatus()
    }

    /// The application a PIN object lives in. For the main PIN the vendor also reads the counters there
    /// before the change (`change_pin_main` → `get_pin_puk_docp`).
    private func selectHome(of reference: CardPINReference) throws {
        switch reference {
        case .signature: try selectSignatureADF()
        case .encryption: try selectGenericADF()
        case .main: _ = try readPINStatus()
        }
    }

    /// VERIFY (20) or CHANGE REFERENCE DATA (24) under secure messaging; returns the card's status word.
    private func pinCommand(_ instruction: UInt8, p2: UInt8, data: Data) throws -> UInt16 {
        let (_, sw) = try smTransmit(Data([0x00, instruction, 0x00, p2, UInt8(data.count)]) + data)
        guard sw.count == 2 else { throw CardError.cardNotResponding }
        return UInt16(sw[sw.startIndex]) << 8 | UInt16(sw[sw.startIndex + 1])
    }
}

/// BER-TLV lookup for the card's object descriptions, whose tags run to three bytes (BF 81 03).
enum BERTLV {
    /// Content of the first element with `tag` among the elements of `data`; nil when absent or malformed.
    static func first(_ tag: UInt32, in data: Data) -> Data? {
        let bytes = [UInt8](data)
        var position = 0
        while position < bytes.count {
            var current = UInt32(bytes[position])
            position += 1
            if current & 0x1F == 0x1F {
                var more = true
                while more {
                    guard position < bytes.count, current <= 0xFFFF else { return nil }
                    more = bytes[position] & 0x80 != 0
                    current = current << 8 | UInt32(bytes[position])
                    position += 1
                }
            }
            guard position < bytes.count else { return nil }
            var length = Int(bytes[position])
            position += 1
            if length == 0x81 || length == 0x82 {
                let count = length - 0x80
                guard position + count <= bytes.count else { return nil }
                length = bytes[position..<(position + count)].reduce(0) { $0 << 8 | Int($1) }
                position += count
            } else if length >= 0x80 {
                return nil
            }
            guard position + length <= bytes.count else { return nil }
            if current == tag { return Data(bytes[position..<(position + length)]) }
            position += length
        }
        return nil
    }
}
