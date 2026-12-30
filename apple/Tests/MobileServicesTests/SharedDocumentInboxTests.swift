import XCTest
@testable import MobileServices

final class SharedDocumentInboxTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The share extension's layout: ShareInbox/<delivery>/<item>/<file>, then `.ready` last.
    private func deliver(_ files: [String: String], ready: Bool) throws -> URL {
        let delivery = root.appendingPathComponent("ShareInbox/\(UUID().uuidString)", isDirectory: true)
        for (name, text) in files {
            let item = delivery.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: item.appendingPathComponent(name))
        }
        if ready { try Data().write(to: delivery.appendingPathComponent(".ready")) }
        return delivery
    }

    func testOnlyCompleteDeliveriesMoveIntoTheAppDocuments() throws {
        let complete = try deliver(["contract.pdf": "pdf", "request.xml": "xml"], ready: true)
        let pending = try deliver(["partial.pdf": "still copying"], ready: false)
        let destination = root.appendingPathComponent("Documents/Shared Imports", isDirectory: true)

        let taken = SharedDocumentInbox.takeDocuments(from: root.appendingPathComponent("ShareInbox"), into: destination)

        XCTAssertEqual(Set(taken.map(\.lastPathComponent)), ["contract.pdf", "request.xml"])
        for url in taken {
            let moved = destination.appendingPathComponent(complete.lastPathComponent).resolvingSymlinksInPath().path
            XCTAssertTrue(url.resolvingSymlinksInPath().path.hasPrefix(moved + "/"), url.path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: complete.path), "the delivery moved")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("\(complete.lastPathComponent)/.ready").path), "the marker is consumed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path), "an unfinished delivery waits")
        XCTAssertEqual(SharedDocumentInbox.takeDocuments(from: root.appendingPathComponent("ShareInbox"), into: destination), [])
    }

    func testMissingInboxAndBlockedDestinationReturnNothing() throws {
        XCTAssertEqual(SharedDocumentInbox.takeDocuments(from: root.appendingPathComponent("absent"), into: root), [])
        let delivery = try deliver(["a.pdf": "a"], ready: true)
        // A file where the destination folder should be: the move fails and the delivery is kept.
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        XCTAssertEqual(SharedDocumentInbox.takeDocuments(from: root.appendingPathComponent("ShareInbox"), into: blocked), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: delivery.appendingPathComponent(".ready").path))
    }

    func testDeliveryCopiesFilesAndIsVisibleOnlyAfterCommit() throws {
        let inbox = root.appendingPathComponent("ShareInbox"), imports = root.appendingPathComponent("imports")
        let source = root.appendingPathComponent("temporary.pdf")
        try Data("pdf".utf8).write(to: source)
        var delivery = try SharedDelivery(inbox: inbox)
        // The same name twice, a name without its extension and a name that tries to leave the folder.
        XCTAssertEqual(try delivery.add(source, suggestedName: "contract.pdf"), "contract.pdf")
        XCTAssertEqual(try delivery.add(source, suggestedName: "contract"), "contract.pdf")
        XCTAssertEqual(try delivery.add(source, suggestedName: "../../escape.pdf"), "escape.pdf")
        XCTAssertEqual(try delivery.add(source, suggestedName: ".."), "document.pdf")
        XCTAssertThrowsError(try delivery.add(root, suggestedName: "folder"))
        XCTAssertEqual(SharedDocumentInbox.takeDocuments(from: inbox, into: imports), [])
        try delivery.commit()
        let taken = SharedDocumentInbox.takeDocuments(from: inbox, into: imports)
        XCTAssertEqual(taken.map(\.lastPathComponent).sorted(), ["contract.pdf", "contract.pdf", "document.pdf", "escape.pdf"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the original stays")
    }

    func testWaitingDeliveriesCountTowardsTheLimits() throws {
        let inbox = root.appendingPathComponent("ShareInbox")
        let large = root.appendingPathComponent("large.pdf"), small = root.appendingPathComponent("small.pdf")
        // Sparse: no space is used, and nothing may read it into memory.
        XCTAssertTrue(FileManager.default.createFile(atPath: large.path, contents: nil))
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(SharedDelivery.maximumBytes))
        try handle.close()
        try Data("x".utf8).write(to: small)

        var first = try SharedDelivery(inbox: inbox)
        _ = try first.add(large, suggestedName: nil)
        XCTAssertThrowsError(try first.add(small, suggestedName: nil)) { XCTAssertEqual($0 as? SharedDelivery.Failure, .overLimit) }
        try first.commit()
        var second = try SharedDelivery(inbox: inbox)
        XCTAssertThrowsError(try second.add(small, suggestedName: nil)) { XCTAssertEqual($0 as? SharedDelivery.Failure, .overLimit) }
        second.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.directory.path))
        first.cancel()

        var many = try SharedDelivery(inbox: inbox)
        for _ in 0..<SharedDelivery.maximumFiles { _ = try many.add(small, suggestedName: nil) }
        XCTAssertThrowsError(try many.add(small, suggestedName: nil))
    }

    func testOnlyOldUnfinishedDeliveriesAreRemoved() throws {
        let complete = try deliver(["a.pdf": "a"], ready: true), pending = try deliver(["b.pdf": "b"], ready: false)
        let inbox = root.appendingPathComponent("ShareInbox")
        SharedDelivery.removeAbandoned(in: inbox)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path), "It may still be copying")
        SharedDelivery.removeAbandoned(in: inbox, now: Date().addingTimeInterval(SharedDelivery.abandonedAfter + 60))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: complete.path))
    }

    func testCopiesGoWhenTheyLeaveTheQueue() throws {
        _ = try deliver(["a.pdf": "a", "b.pdf": "b"], ready: true)
        let imports = root.appendingPathComponent("imports")
        let taken = SharedDocumentInbox.takeDocuments(from: root.appendingPathComponent("ShareInbox"), into: imports)
        let queued = try XCTUnwrap(taken.first { $0.lastPathComponent == "b.pdf" })
        let elsewhere = root.appendingPathComponent("own.pdf")
        try Data().write(to: elsewhere)
        SharedDocumentInbox.removeCopies(in: imports, except: [queued, elsewhere])
        XCTAssertEqual(taken.filter { FileManager.default.fileExists(atPath: $0.path) }, [queued])
        SharedDocumentInbox.removeCopies(in: imports, except: [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: imports.path), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    func testSystemInboxIsEmptyWithoutTheAppGroup() {
        // Test processes have no app-group entitlement, so nothing is taken from a real inbox.
        XCTAssertEqual(SharedDocumentInbox.takeDocuments(), [])
    }
}
