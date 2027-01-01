import Foundation

/// ISO 7816 secure messaging for a completed PACE session. It never authenticates or reconnects.
final class PACESecureTransport: CardTransport {
    private let base: CardTransport
    private var encryptionKey: Data
    private var macKey: Data
    private var counter = Data(count: 16)
    private var ended = false
    private let lock = NSLock()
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
                let response = try base.transmit(protected)
                try Task.checkCancellation()
                return try unwrap(Data(response))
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
        guard response.count >= 16, response.count <= 4096, response.suffix(2).elementsEqual([0x90, 0]) else {
            throw RomanianCEIError.invalidResponse
        }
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
