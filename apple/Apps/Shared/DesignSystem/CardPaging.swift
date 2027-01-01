import SwiftUI

/// Use the native behavior directly so SwiftUI registers view-aligned scroll targets as well as snapping.
/// Every card in the row carries `cardPagingTarget(_:)`.
struct CardPaging: ViewModifier {
    @Binding var visible: String?
    let interactionChanged: (Bool) -> Void
    #if os(iOS)
    @State private var legacyHorizontalDrag = false
    #endif

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            #if compiler(>=6.2)
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
                .onScrollPhaseChange { _, phase in phaseChanged(phase) }
            #else
            // Xcode 16 can target older systems but does not contain the iOS 26 anchor overload.
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
                .onScrollPhaseChange { _, phase in phaseChanged(phase) }
            #endif
        } else if #available(iOS 18.0, macOS 15.0, *) {
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
                .onScrollPhaseChange { _, phase in phaseChanged(phase) }
        } else {
            #if os(macOS)
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .modifier(SettledCard(visible: $visible, interactionChanged: interactionChanged))
            #else
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .simultaneousGesture(DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        if abs(value.translation.width) > abs(value.translation.height) {
                            legacyHorizontalDrag = true
                            interactionChanged(true)
                        }
                    }
                    .onEnded { _ in
                        if legacyHorizontalDrag { legacyHorizontalDrag = false; interactionChanged(false) }
                    })
            #endif
        }
    }

    @available(iOS 18.0, macOS 15.0, *)
    private func phaseChanged(_ phase: ScrollPhase) {
        switch phase {
        case .tracking, .interacting, .decelerating: interactionChanged(true)
        case .idle: interactionChanged(false)
        default: break
        }
    }
}

extension View {
    /// Names a card of a `CardPaging` row.
    @ViewBuilder func cardPagingTarget(_ id: String) -> some View {
        #if os(macOS)
        if #available(macOS 15, *) {
            self
        } else {
            reportsCardCenter(id)
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
extension View {
    func reportsCardCenter(_ id: String) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: CardCenters.self, value: [id: geometry.frame(in: .named(CardCenters.space)).midX])
        })
    }
}

private struct CardCenters: PreferenceKey {
    static let space = "cardPaging"
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// macOS 14 has no scroll phases, a trackpad or wheel scroll is not a drag gesture, and `scrollPosition(id:)` kept its
/// old value after a scroll there. Without this a swipe would show one card while another stays chosen for
/// signing (MAC-28). Once the row rests, the card in the middle becomes the visible one. SettledCardTests runs it on
/// newer systems too.
struct SettledCard: ViewModifier {
    @Binding var visible: String?
    let interactionChanged: (Bool) -> Void

    /// Changes with every scrolled point; not view state, so nothing is redrawn for it.
    private final class Layout {
        var centers: [String: CGFloat] = [:]
        var width: CGFloat = 0
        var centered: String? { centers.min { abs($0.value - width / 2) < abs($1.value - width / 2) }?.key }
    }
    @State private var layout = Layout()
    @State private var settling: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(CardCenters.space))
            .onPreferenceChange(CardCenters.self) { [layout] in layout.centers = $0 }
            .background(GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size.width, initial: true) { layout.width = $1 }
            })
            .background(ScrollEvents { active in
                settling?.cancel()
                if active { interactionChanged(true) } else { settling = Task { await settle() } }
            })
            .onDisappear { settling?.cancel() }
    }

    @MainActor private func settle() async {
        var before: [String: CGFloat]
        repeat {
            before = layout.centers
            try? await Task.sleep(for: .milliseconds(80))
            if Task.isCancelled { return }
        } while layout.centers != before
        if let centered = layout.centered { visible = centered }
        interactionChanged(false)
    }
}

/// Reports horizontal scroll events over this view, from the first one until they stop.
private struct ScrollEvents: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView() }
    func updateNSView(_ view: ReaderView, context: Context) { view.changed = changed }
    static func dismantleNSView(_ view: ReaderView, coordinator: ()) { view.stop() }

    final class ReaderView: NSView {
        var changed: ((Bool) -> Void)?
        private var active = false
        private var monitor: Any?
        private var end: Task<Void, Never>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            finish()
        }

        private func handle(_ event: NSEvent) {
            if !active {
                guard event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)),
                      abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
                active = true
                changed?(true)
            }
            end?.cancel()
            // Fingers still on the trackpad: the swipe goes on, even while they rest.
            guard event.phase.isDisjoint(with: [.began, .changed, .stationary]) else { return }
            end = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))   // momentum events or the next wheel step
                if !Task.isCancelled { self?.finish() }
            }
        }

        private func finish() {
            end?.cancel()
            guard active else { return }
            active = false
            changed?(false)
        }
    }
}
#endif
