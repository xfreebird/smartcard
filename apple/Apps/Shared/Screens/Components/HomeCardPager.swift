import SwiftUI

/// The selected face stays centered, including at the ends of the reader list.
/// Only an actual swipe can write a scroll position back to the selection.
struct HomeCardPager<Content: View>: View {
    let ids: [String]
    let selected: String
    let enabled: Bool
    let label: (String) -> String
    let select: (String) -> Void
    @ViewBuilder let content: (String, CGFloat) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var showsArrows: Bool { sizeClass == .regular }
    #else
    private var showsArrows: Bool { true }
    #endif

    @State private var visibleID: String?
    @State private var scrolling = false
    @State private var pending = false

    private struct LayoutKey: Equatable {
        let width: CGFloat
        let ids: [String]
        let enabled: Bool
    }

    /// The face, its shadow and the page control, in a selector of this width.
    static func height(width: CGFloat) -> CGFloat { max(1, min(400, width - 72)) / IDCardFace.ratio + 8 + 44 }

    private var index: Int { ids.firstIndex(of: selected) ?? 0 }

    var body: some View {
        // Reserve the face, eight points for its top shadow and a 44-point
        // page control. The bottom shadow can extend into the page control.
        VStack(spacing: -12) {
            Color.clear
                .aspectRatio(IDCardFace.ratio, contentMode: .fit)
                .frame(maxWidth: 400)
                .padding(.horizontal, 36)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .overlay {
                    GeometryReader { geometry in
                        carousel(width: geometry.size.width)
                    }
                }
            pageControl.focusable(enabled)
        }
        .frame(maxWidth: 580)
        .fixedSize(horizontal: false, vertical: true)
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onDisappear { scrolling = false; pending = false }
    }

    private func carousel(width: CGFloat) -> some View {
        let face = max(1, min(400, width - 72))
        let margin = max(0, (width - face) / 2)
        let reduced = reduceMotion
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(ids, id: \.self) { id in
                        content(id, face)
                            .frame(width: face, height: face / IDCardFace.ratio)
                            .allowsHitTesting(id == selected && enabled)
                            .accessibilityHidden(id != selected)
                            .overlay {
                                if id != selected {
                                    // A tap on a peek selects it without invoking its disclosure.
                                    Color.clear.contentShape(Rectangle())
                                        .onTapGesture { choose(id) }
                                        .accessibilityHidden(true)
                                }
                            }
                            .scrollTransition(.interactive, axis: .horizontal) { view, phase in
                                view.scaleEffect(phase.isIdentity || reduced ? 1 : 0.84,
                                                 anchor: phase.value < 0 ? .trailing : .leading)
                                    .opacity(phase.isIdentity ? 1 : 0.6)
                            }
                            .cardPagingTarget(id)
                            .id(id)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .scrollIndicators(.never)   // .hidden still shows a bar when a mouse is connected
            .modifier(CardPaging(visible: $visibleID, interactionChanged: interactionChanged))
            .scrollPosition(id: $visibleID, anchor: .center)
            .scrollDisabled(!enabled)
            .accessibilityIdentifier("home.card.pager")
            .mask {
                if showsArrows && margin > 44 {
                    // Fade only the wide previews, leaving the centered face and shadow untouched.
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: margin - 14)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: margin - 14)
                    }
                } else {
                    Color.black
                }
            }
            .overlay {
                if showsArrows {
                    HStack(spacing: 0) {
                        arrow(-1).frame(width: margin)
                        Spacer(minLength: 0)
                        arrow(1).frame(width: margin)
                    }
                }
            }
            .task(id: LayoutKey(width: width, ids: ids, enabled: enabled)) {
                // A changed reader list or window invalidates an in-flight swipe.
                scrolling = false
                pending = false
                await Task.yield()
                guard !Task.isCancelled, ids.contains(selected) else { return }
                visibleID = selected
                proxy.scrollTo(selected, anchor: .center)
            }
            .onChange(of: selected) { _, id in
                pending = false
                guard id != visibleID, ids.contains(id) else { return }
                withAnimation(reduced ? nil : .snappy(duration: 0.25)) {
                    visibleID = id
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .task(id: pending && !scrolling ? visibleID : nil) {
                guard pending, !scrolling, let id = visibleID else { return }
                if #available(iOS 18, macOS 15, *) {
                    await Task.yield()
                } else {
                    // Earlier systems report drag end before the scroll view finishes snapping.
                    try? await Task.sleep(for: .milliseconds(180))
                }
                guard !Task.isCancelled, pending, !scrolling, id == visibleID else { return }
                pending = false
                choose(id)
            }
        }
    }

    private var pageControl: some View {
        // Keep the selected dot and its neighbors usable on narrow screens.
        let start = min(max(0, index - 2), max(0, ids.count - 5))
        return HStack(spacing: 0) {
            ForEach(Array(ids.enumerated().dropFirst(start).prefix(5)), id: \.element) { offset, id in
                let active = id == selected
                Button { choose(id) } label: {
                    Circle()
                        .fill(active ? Theme.brand : Color.secondary.opacity(0.5))
                        .frame(width: active ? 11 : 8, height: active ? 11 : 8)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel(L10n.text(.ui_count_of_count, offset + 1, ids.count))
                .accessibilityValue(label(id))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("home.card.page.\(offset + 1)")
            }
        }
    }

    private func arrow(_ direction: Int) -> some View {
        let title = L10n.text(direction < 0 ? .ui_previous_card : .ui_next_card)
        let available = ids.indices.contains(index + direction)
        return Button { move(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(Theme.surfaceRaised, in: Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.1)))
                .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || !available)
        .opacity(available ? 1 : 0)
        .accessibilityHidden(!available)
        .accessibilityLabel(title)
        .accessibilityIdentifier(direction < 0 ? "home.card.previous" : "home.card.next")
        .help(title)
    }

    private func interactionChanged(_ active: Bool) {
        scrolling = active
        if active { pending = true }
    }

    private func choose(_ id: String) {
        guard enabled, id != selected, ids.contains(id) else { return }
        select(id)
    }

    private func move(_ direction: Int) {
        let next = index + direction
        if ids.indices.contains(next) { choose(ids[next]) }
    }
}
