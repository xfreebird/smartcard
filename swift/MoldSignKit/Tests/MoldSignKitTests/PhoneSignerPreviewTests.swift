import XCTest
@testable import MoldSignKit

/// The transport handles opaque bytes. Only the host apps decode the certificate-bound IDP document.
final class PhoneSignerPreviewTests: XCTestCase {
    private struct Devices {
        let computer = PhoneSignerIdentityKey()
        let phone = PhoneSignerIdentityKey()
        let certificate = Data("synthetic certificate".utf8)
        let computerLink: LoopbackLink
        let phoneLink: LoopbackLink

        init() { (computerLink, phoneLink) = LoopbackLink.pair() }

        var host: PhoneSignerPhoneHost {
            PhoneSignerPhoneHost(phoneName: "Phone", certificate: { certificate }, sign: { _, _, _ in
                XCTFail("Preview must never use the card")
                throw PhoneSignerFailure(.cardError)
            })
        }

        func serve(_ host: PhoneSignerPhoneHost) -> Task<Void, Error> {
            Task {
                try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phone, computers: [
                    PhoneSignerPeer(key: computer.publicKey, name: "Paired Mac")
                ], host: host)
            }
        }

        func open() async throws -> PhoneSignerComputerSession {
            try await PhoneSignerComputerSession.open(link: computerLink, identity: computer,
                phone: PhoneSignerPeer(key: phone.publicKey, name: "Phone"), computerName: "Renamed Mac")
        }
    }

    private func expect(_ code: PhoneSignerFailureCode, _ request: () async throws -> Data,
                        file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await request()
            XCTFail("Unexpected success", file: file, line: line)
        } catch {
            XCTAssertEqual((error as? PhoneSignerFailure)?.code, code, file: file, line: line)
        }
    }

    func testLargePreviewOnlyAfterSeparateApprovalOverBoundedEncryptedRecords() async throws {
        let devices = Devices(), approvals = TestLog<PhoneSignerPeer>()
        // All 0xff produces the worst-case base64 string for a JSON encoder escaping slashes.
        let bytes = Data(repeating: 0xff, count: PhoneSigner.maxPreviewBytes)
        var host = devices.host
        host.sharePreview = { certificate, peer in
            XCTAssertEqual(certificate, devices.certificate)
            approvals.add(peer)
            return bytes
        }
        let serving = devices.serve(host)
        let session = try await devices.open()
        defer { session.close() }
        XCTAssertTrue(session.supportsPreview)
        XCTAssertTrue(approvals.values.isEmpty)
        XCTAssertEqual(devices.phoneLink.sent.count, 2)
        let received = try await session.requestPreview(certificateDER: devices.certificate)
        XCTAssertEqual(received, bytes)
        XCTAssertEqual(approvals.values.map(\.key), [devices.computer.publicKey])
        XCTAssertEqual(approvals.values.map(\.name), ["Paired Mac"])
        let chunks = devices.phoneLink.sent.dropFirst(2)
        XCTAssertEqual(chunks.count, (bytes.count + PhoneSigner.previewChunkBytes - 1) / PhoneSigner.previewChunkBytes)
        for record in chunks {
            XCTAssertEqual(record.first, PhoneSignerRecordType.message.rawValue)
            XCTAssertLessThanOrEqual(record.count, 17 + PhoneSigner.maxMessageBytes)
            XCTAssertNil(record.range(of: bytes.prefix(32)))
            XCTAssertNil(record.range(of: Data(repeating: 47, count: 32)))
            var stream = PhoneSignerRecordStream()
            var records = [Data]()
            for piece in try PhoneSignerRecordStream.chunks(of: record, size: 20) {
                records += try stream.append(piece)
            }
            XCTAssertEqual(records, [record])
        }
        session.close()
        try await serving.outcome
    }

    func testOlderPhoneNeverReceivesAPreviewRequest() async throws {
        let devices = Devices()
        let serving = devices.serve(devices.host)
        let session = try await devices.open()
        XCTAssertFalse(session.supportsPreview)
        await expect(.unsupported) { try await session.requestPreview(certificateDER: devices.certificate) }
        XCTAssertEqual(devices.computerLink.sent.count, 2)
        session.close()
        try await serving.outcome
    }

    func testCancellationReleasesPreviewEvenWhileBluetoothIsBlocked() async throws {
        let devices = Devices()
        let handshake = try PhoneSignerComputerHandshake(identity: devices.computer, phoneKey: devices.phone.publicKey)
        let reply = try PhoneSignerPhoneHandshake.answer(offer: handshake.offer, identity: devices.phone,
                                                         computers: [devices.computer.publicKey])
        let started = expectation(description: "Carrier started the write")
        let stopped = expectation(description: "Sender stopped without waiting for Bluetooth")
        let blocked = AsyncStream<Void>.makeStream()
        let link = PhoneSignerRecordLink(write: { _ in
            started.fulfill()
            for await _ in blocked.stream { break }
        }, closing: { blocked.continuation.finish() })
        let outbox = PhoneSignerOutbox(link: link, channel: reply.channel)
        let sender = Task {
            defer { stopped.fulfill() }
            try await outbox.sendChunk(.previewChunk(id: "once", certificateSHA256: devices.certificate.sha256().hexString.lowercased(),
                                                     offset: 0, total: 2, bytes: Data([1, 2])))
        }
        await fulfillment(of: [started], timeout: 5)
        sender.cancel()
        await fulfillment(of: [stopped], timeout: 5)
        link.close()
        await outbox.finish()
        do { try await sender.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testDeclineWrongCardAndInvalidSizesReleaseTheSlotWithoutRetrying() async throws {
        let devices = Devices(), current = TestBox<Data>(), approvals = TestLog<Data>()
        current.set(devices.certificate)
        var host = devices.host
        host.certificate = { current.value }
        host.sharePreview = { certificate, _ in
            approvals.add(certificate)
            switch approvals.values.count {
            case 1: throw PhoneSignerFailure(.declined)
            case 2: return Data(count: PhoneSigner.maxPreviewBytes + 1)
            case 3: return Data()
            default:
                current.clear()
                return Data([1])
            }
        }
        let serving = devices.serve(host)
        let session = try await devices.open()
        await expect(.cardChanged) { try await session.requestPreview(certificateDER: Data([0])) }
        XCTAssertEqual(devices.computerLink.sent.count, 2)
        current.set(Data([0]))    // phone changed before its announcement arrived
        await expect(.cardChanged) { try await session.requestPreview(certificateDER: devices.certificate) }
        current.clear()
        await expect(.noCard) { try await session.requestPreview(certificateDER: devices.certificate) }
        XCTAssertTrue(approvals.values.isEmpty)
        current.set(devices.certificate)
        for code in [PhoneSignerFailureCode.declined, .invalidRequest, .invalidRequest, .cardChanged] {
            await expect(code) { try await session.requestPreview(certificateDER: devices.certificate) }
        }
        XCTAssertEqual(approvals.values.count, 4)
        XCTAssertTrue(session.isOpen)
        session.close()
        try await serving.outcome
    }

    func testPhoneRequiresHelloBeforePreview() async throws {
        let devices = Devices()
        var host = devices.host
        host.sharePreview = { _, _ in XCTFail("Must require hello first"); return Data([1]) }
        let serving = devices.serve(host)
        let handshake = try PhoneSignerComputerHandshake(identity: devices.computer, phoneKey: devices.phone.publicKey)
        try await devices.computerLink.send(handshake.offer)
        let channel = try handshake.finish(answer: try await devices.computerLink.receive())
        try await devices.computerLink.send(channel.seal(.previewRequest(
            id: "early", certificateSHA256: devices.certificate.sha256().hexString.lowercased())))
        do { try await serving.value; XCTFail("Expected a refusal") }
        catch { XCTAssertEqual(error as? PhoneSignerHandshakeFailure, .malformed) }
    }

    func testRejectsInvalidChunksAndIgnoresAnotherRequestsBytes() async throws {
        let devices = Devices()
        let opening = Task { try await devices.open() }
        let phone = devices.phoneLink
        defer { phone.close() }
        let reply = try PhoneSignerPhoneHandshake.answer(offer: try await phone.receive(), identity: devices.phone,
                                                         computers: [devices.computer.publicKey])
        try await phone.send(reply.answer)
        let channel = reply.channel
        guard case .hello = try channel.open(try await phone.receive()) else { return XCTFail("Missing hello") }
        try await phone.send(channel.seal(.identity(certificate: devices.certificate, name: "Phone", supportsPreview: true)))
        let session = try await opening.outcome
        let size = PhoneSigner.previewChunkBytes
        let hash = devices.certificate.sha256().hexString.lowercased()
        let other = Data().sha256().hexString.lowercased()
        let badChunks: [(hash: String, offset: Int, total: Int, count: Int)] = [
            (other, 0, 1, 1), (hash, Int.min, 1, 1), (hash, 0, Int.max, 1), (hash, 0, 0, 0),
            (hash, 1, 2, 1), (hash, 0, 3, 2), (hash, 0, size + 1, size + 1),
            (hash, size, size + 2, 2), (hash, size, size + 1, 0)
        ]
        for bad in badChunks {
            let request = Task { try await session.requestPreview(certificateDER: devices.certificate, timeout: 3) }
            guard case .previewRequest(let id, let digest) = try channel.open(try await phone.receive()) else {
                return XCTFail("Missing preview request")
            }
            XCTAssertEqual(digest, hash)
            try await phone.send(channel.seal(.previewChunk(id: "stale", certificateSHA256: hash, offset: 0,
                                                           total: 1, bytes: Data([1]))))
            if bad.offset == size {
                try await phone.send(channel.seal(.previewChunk(id: id, certificateSHA256: hash, offset: 0,
                                                               total: size + 1, bytes: Data(count: size))))
            }
            try await phone.send(channel.seal(.previewChunk(id: id, certificateSHA256: bad.hash, offset: bad.offset,
                                                           total: bad.total, bytes: Data(count: bad.count))))
            await expect(bad.hash == hash ? .invalidRequest : .cardChanged) { try await request.value }
            let cancel = try channel.open(try await phone.receive())
            XCTAssertEqual(cancel, .cancel(id: id))
        }
    }

    func testCancelTimeoutIdentityChangeAndLostLinkWithdrawApproval() async throws {
        enum Stop { case cancel, timeout, identity, disconnect }
        for stop in [Stop.cancel, .timeout, .identity, .disconnect] {
            let devices = Devices(), current = TestBox<Data>(devices.certificate)
            let changes = AsyncStream<Void>.makeStream()
            let asked = expectation(description: "Approval started")
            let dismissed = expectation(description: "Approval dismissed")
            var host = devices.host
            host.certificate = { current.value }
            host.identityChanges = { changes.stream }
            host.sharePreview = { _, _ in
                asked.fulfill()
                defer { dismissed.fulfill() }
                try await Task.sleep(nanoseconds: 10_000_000_000)
                throw PhoneSignerFailure(.declined)
            }
            let serving = devices.serve(host)
            let session = try await devices.open()
            let request = Task {
                try await session.requestPreview(certificateDER: devices.certificate,
                                                 timeout: stop == .timeout ? 0.5 : 5)
            }
            await fulfillment(of: [asked], timeout: 3)
            switch stop {
            case .cancel:
                await expect(.busy) { try await session.requestPreview(certificateDER: devices.certificate) }
                let signing = PhoneSignerSignRequest(batch: "b", index: 0, documents: ["file"],
                    certificateSHA256: devices.certificate.sha256().hexString,
                    digestInfo: XAdESSigner.digestInfoForSHA256(Data().sha256()))
                await expect(.busy) { try await session.sign(signing, certificateDER: devices.certificate) }
                request.cancel()
                do { _ = try await request.value; XCTFail("Expected cancellation") }
                catch { XCTAssertTrue(error is CancellationError) }
            case .timeout:
                await expect(.cancelled) { try await request.value }
            case .identity:
                current.clear()
                changes.continuation.yield()
                await expect(.cardChanged) { try await request.value }
            case .disconnect:
                devices.phoneLink.close()
                await expect(.connectionLost) { try await request.value }
            }
            await fulfillment(of: [dismissed], timeout: 3)
            changes.continuation.finish()
            session.close()
            try await serving.outcome
        }
    }
}
