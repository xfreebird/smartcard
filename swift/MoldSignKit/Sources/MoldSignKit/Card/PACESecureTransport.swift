import Foundation

/// ISO 7816 secure messaging for a completed PACE session. It never authenticates or reconnects.
final class PACESecureTransport: CardTransport {
    private let base: CardTransport
    private var encryptionKey: Data
    private var macKey: Data
    private var counter = Data(count: 16)
    private var ended = false
    private var lastBareRefusal: UInt16?
    private let lock = NSLock()
    /// The last answer, when it was two bytes outside the protected form that are not success: the card left
    /// the channel and says why. The channel still fails that command (`invalidResponse`) and ends; this is
    /// for a caller that must tell such a refusal from an answer that is not the protocol's.
    var bareRefusal: UInt16? { lock.withLock { lastBareRefusal } }
    var readerName: String { base.readerName }

    init(base: CardTransport, encryptionKey: Data, macKey: Data) {
        self.base = base; self.encryptionKey = encryptionKey; self.macKey = macKey
    }
    deinit { clearKeys() }
    private func clearKeys() {
        encryptionKey.resetBytes(in: 0..<encryptionKey.count)
        macKey.resetBytes(in: 0..<macKey.count)
    }
    func disconnect() { lock.withLock { ended = true; clearKeys() } } // Caller owns the NFC/reader connection.

    private func increment() throws -> Data {
        var bytes = [UInt8](counter)
        for index in stride(from: 15, through: 0, by: -1) {
            bytes[index] &+= 1
            if bytes[index] != 0 { counter = Data(bytes); return counter }
        }
        throw RomanianCEIError.consumed
    }

    func transmit(_ command: Data) throws -> Data {
        try lock.withLock {
            guard !ended else { throw RomanianCEIError.consumed }
            do {
                try Task.checkCancellation()
                let protected = try wrap(Data(command))
                var response = Data(try base.transmit(protected))
                // Through a reader's contacts a card may keep a protected answer and say only "61 xx, so many
                // bytes wait": GET RESPONSE brings it, in parts when it is long. That is how the answer travels,
                // not a refusal. An answer that comes with its body is judged as it is; over NFC all do.
                if base.isLocalReader, response.count == 2, response[0] == 0x61 {
                    var parts = Data()
                    repeat {
                        parts += response.dropLast(2)
                        guard parts.count <= 4096 else { throw RomanianCEIError.invalidResponse }
                        response = Data(try base.transmit(Data([0, 0xC0, 0, 0, response[response.count - 1]])))
                    } while response.count >= 2 && response[response.count - 2] == 0x61
                    response = parts + response
                }
                try Task.checkCancellation()
                lastBareRefusal = nil
                if response.count == 2, !response.elementsEqual([0x90, 0]) {
                    lastBareRefusal = UInt16(response[0]) << 8 | UInt16(response[1])
                }
                return try unwrap(response)
            } catch {
                ended = true; clearKeys()
                throw error
            }
        }
    }

    private func wrap(_ command: Data) throws -> Data {
        guard command.count >= 4, command.count <= 261, command[0] & 0x0C == 0 else { throw RomanianCEIError.invalidInput }
        var data = Data(), le: UInt8?
        if command.count == 5 { le = command[4] }
        else if command.count > 5 {
            let count = Int(command[4])
            guard count > 0, command.count == 5 + count || command.count == 6 + count else { throw RomanianCEIError.invalidInput }
            data = command.subdata(in: 5..<(5 + count))
            if command.count == 6 + count { le = command.last }
        }
        let ssc = try increment()
        let header = Data([command[0] | 0x0C, command[1], command[2], command[3]])
        var objects = Data()
        if !data.isEmpty {
            let iv = try CEIPrimitives.aes(ssc, key: encryptionKey, iv: nil, encrypt: true)
            let ciphertext = try CEIPrimitives.aes(AES.iso9797Pad(data), key: encryptionKey, iv: iv, encrypt: true)
            objects += DER.tlv(0x87, Data([1]) + ciphertext)
        }
        if let le { objects += DER.tlv(0x97, Data([le])) }
        let authenticated = AES.iso9797Pad(ssc + AES.iso9797Pad(header) + objects)
        objects += DER.tlv(0x8E, Data(try CEIPrimitives.cmac(authenticated, key: macKey).prefix(8)))
        guard objects.count <= 255 else { throw RomanianCEIError.invalidInput }
        return header + Data([UInt8(objects.count)]) + objects + Data([0])
    }

    private func unwrap(_ response: Data) throws -> Data {
        let ssc = try increment()
        guard response.count >= 16, response.count <= 4096 else { throw RomanianCEIError.invalidResponse }
        let outer = Data(response.suffix(2))
        let body = Data(response.dropLast(2))
        var offset = 0, encrypted: Data?
        let first = try DER.element(body, at: offset)
        if first.tag == 0x87 {
            guard first.content.count > 1, body[first.content.lowerBound] == 1,
                  (first.content.count - 1) % 16 == 0 else { throw RomanianCEIError.invalidResponse }
            encrypted = Data(body[(first.content.lowerBound + 1)..<first.content.upperBound])
            offset = first.range.upperBound
        }
        let status = try DER.element(body, at: offset)
        guard status.tag == 0x99, status.content.count == 2 else { throw RomanianCEIError.invalidResponse }
        let mac = try DER.element(body, at: status.range.upperBound)
        guard mac.tag == 0x8E, mac.content.count == 8, mac.range.upperBound == body.count else { throw RomanianCEIError.invalidResponse }
        let expected = Data(try CEIPrimitives.cmac(AES.iso9797Pad(ssc + body.prefix(status.range.upperBound)), key: macKey).prefix(8))
        guard CEIPrimitives.equal(Data(body[mac.content]), expected) else { throw CardError.macVerificationFailed }
        // What the card says about the command (a wrong PIN, for one) travels inside, under the MAC. The
        // status outside is success or repeats it: cards do either, and anything else is not believed.
        guard outer.elementsEqual([0x90, 0]) || outer.elementsEqual(body[status.content]) else {
            throw RomanianCEIError.invalidResponse
        }
        var plaintext = Data()
        if let encrypted {
            let iv = try CEIPrimitives.aes(ssc, key: encryptionKey, iv: nil, encrypt: true)
            let padded = try CEIPrimitives.aes(encrypted, key: encryptionKey, iv: iv, encrypt: false)
            var end = padded.count
            while end > 0, padded[end - 1] == 0 { end -= 1 }
            guard end > 0, padded[end - 1] == 0x80, padded.count - end < 16 else { throw RomanianCEIError.invalidResponse }
            plaintext = Data(padded.prefix(end - 1))
        }
        return plaintext + Data(body[status.content])
    }
}
