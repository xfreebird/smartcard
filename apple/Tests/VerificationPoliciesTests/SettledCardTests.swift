#if os(macOS)
import SwiftUI
import XCTest
@testable import DesignSystem

/// The card row's macOS 14 path (MAC-28), used directly so that it is tested on every macOS version: after a scroll the
/// card in the middle must be the chosen one.
@MainActor
final class SettledCardTests: XCTestCase {
    private final class Row: ObservableObject {
        @Published var visible: String? = "A"
        var interactions: [Bool] = []
    }

    private struct RowView: View {
        @ObservedObject var row: Row

        var body: some View {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(["A", "B", "C"], id: \.self) { id in
                        Text(id).frame(width: 300, height: 200).reportsCardCenter(id).id(id)
                    }
                }
            }
            .modifier(SettledCard(visible: $row.visible) { row.interactions.append($0) })
            .frame(width: 300, height: 200)
        }
    }

    private var window: NSWindow!
    private var row: Row!

    override func setUp() async throws {
        _ = NSApplication.shared
        row = Row()
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 200), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RowView(row: row))
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
    }

    override func tearDown() async throws { window.close() }

    func testAScrollChoosesTheCardInTheMiddle() async throws {
        try await scroll(to: 290)
        XCTAssertEqual(row.visible, "B")
        try await scroll(to: 600)
        XCTAssertEqual(row.visible, "C")
        try await scroll(to: 20)
        XCTAssertEqual(row.visible, "A")
        XCTAssertEqual(row.interactions, [true, false, true, false, true, false])
    }

    func testAVerticalScrollIsNotAnInteraction() async throws {
        send(dx: 0, dy: -30, phase: .began)
        send(dx: 0, dy: 0, phase: .ended)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(row.interactions, [])
        XCTAssertEqual(row.visible, "A")
    }

    func testRestingFingersKeepTheInteractionGoing() async throws {
        send(dx: -30, dy: 0, phase: .began)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(row.interactions, [true])
        send(dx: 0, dy: 0, phase: .ended)
        try await finished(1)
    }

    /// Scrolls the row as AppKit would between the first and last event of a swipe.
    private func scroll(to offset: CGFloat) async throws {
        let done = row.interactions.filter { !$0 }.count + 1
        send(dx: -30, dy: 0, phase: .began)
        let scrollView = try XCTUnwrap(scrollView(in: XCTUnwrap(window.contentView)))
        scrollView.contentView.scroll(to: NSPoint(x: offset, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        send(dx: 0, dy: 0, phase: .ended)
        try await finished(done)
    }

    private func finished(_ count: Int) async throws {
        for _ in 0..<100 where row.interactions.filter({ !$0 }).count < count { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(row.interactions.filter { !$0 }.count, count, "the row came to rest")
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }

    /// A trackpad event in the middle of the window, sent through the application like a real one.
    private func send(dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase) {
        NSApp.sendEvent(TrackpadEvent(window: window, dx: dx, dy: dy, phase: phase))
    }
}

/// An `NSEvent` made from a `CGEvent` does not keep a position inside a window, so this one states its own.
private final class TrackpadEvent: NSEvent {
    private let target: NSWindow
    private let delta: CGPoint
    private let gesture: NSEvent.Phase

    init(window: NSWindow, dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase) {
        target = window
        delta = CGPoint(x: dx, y: dy)
        gesture = phase
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { target }
    override var windowNumber: Int { target.windowNumber }
    override var locationInWindow: NSPoint { NSPoint(x: target.frame.width / 2, y: target.frame.height / 2) }
    override var scrollingDeltaX: CGFloat { delta.x }
    override var scrollingDeltaY: CGFloat { delta.y }
    override var deltaX: CGFloat { delta.x }
    override var deltaY: CGFloat { delta.y }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var phase: NSEvent.Phase { gesture }
    override var momentumPhase: NSEvent.Phase { [] }
}
#endif
