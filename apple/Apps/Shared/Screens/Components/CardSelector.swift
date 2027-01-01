import SwiftUI
import MoldSignKit
#if os(macOS)
import LocalAuthentication

/// The card face shows the next step for its current source. Only a saved
/// document or saved chip access uses owner authentication. A saved PIN is unrelated.
enum CardDetailsAction {
    case setup, readWithAccess, unlock, view, importPhone

    init(visible: Bool, savedCopy: Bool, savedAccess: Bool) {
        if visible { self = .view }
        else if savedCopy { self = .unlock }
        else if savedAccess { self = .readWithAccess }
        else { self = .setup }
    }

    var title: L10n.Key {
        switch self {
        case .importPhone: .phone_preview_get
        case .setup: .card_read_details
        case .readWithAccess: .card_unlock_read
        case .unlock: .identity_preview_open
        case .view: .card_document_view
        }
    }

    var shortTitle: L10n.Key {
        switch self {
        case .importPhone: .phone_preview_short
        case .setup: .card_short_read
        case .readWithAccess, .unlock: .card_short_unlock
        case .view: .card_short_view
        }
    }

    var hint: L10n.Key {
        switch self {
        case .importPhone: .phone_preview_hint
        case .setup: .card_document_start
        case .readWithAccess: .card_document_saved
        case .unlock: .identity_preview_locked
        case .view: .card_view_photo_hint
        }
    }

    var requiresAuthentication: Bool { self == .unlock || self == .readWithAccess }

    static var touchIDAvailable: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
            && context.biometryType == .touchID
    }

    func symbol(touchID: Bool) -> String {
        switch self {
        case .importPhone: "iphone"
        case .setup: "text.viewfinder"
        case .readWithAccess, .unlock: touchID ? "touchid" : "lock.fill"
        case .view: "info.circle"
        }
    }
}

struct CardDetailsLabel: View {
    let action: CardDetailsAction
    let cardWidth: CGFloat
    @State private var touchID = false

    // Both sources reserve the same space, leaving room for the full
    // Romanian and Russian signing status on the other side of the card.
    static func width(for cardWidth: CGFloat) -> CGFloat { max(34, cardWidth * 0.28) }

    var body: some View {
        let title = L10n.text(action.title)
        // Align with the signing status. Use a shorter verb before falling back
        // to the symbol alone. The full action and hint remain available to VoiceOver.
        let scale = min(1, max(0.84, cardWidth / 400))
        let icon = Image(systemName: action.symbol(touchID: touchID))
            .font(.system(size: 15 * scale, weight: .medium))
        let shape = Capsule(style: .circular)
        func label(_ text: String, short: Bool = false) -> some View {
            HStack(spacing: 5 * scale) {
                icon
                Text(text).font(.system(size: (short ? 11.5 : 12) * scale, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, (short || cardWidth < 360 ? 6 : 8) * scale)
            .fixedSize()
        }
        return ViewThatFits(in: .horizontal) {
            label(title)
            label(L10n.text(action.shortTitle), short: true)
            icon.frame(width: 30)
        }
        .frame(height: 28 * scale)
        .foregroundStyle(Theme.brand)
        .background(Theme.surfaceRaised, in: shape)
        .overlay(shape.strokeBorder(Theme.brand.opacity(0.35), lineWidth: 1))
        .clipShape(shape)
        .frame(minWidth: 34, minHeight: 34)
        .contentShape(Rectangle())
        .frame(width: Self.width(for: cardWidth), alignment: .trailing)
        .task(id: action.requiresAuthentication) {
            if action.requiresAuthentication { touchID = CardDetailsAction.touchIDAvailable }
        }
    }
}
#endif

/// Keep physical readers as the carousel pages. Only a deliberate tap chooses a token identity.
struct TokenCertificateMenu: View {
    @Environment(AppModel.self) private var model
    let slot: CardSlot

    var body: some View {
        Menu {
            ForEach(slot.tokenCertificates, id: \.der) { certificate in
                // Native menus can truncate a long name. Put the identifying bytes first.
                let title = [certificate.signingFingerprint, certificate.signingExpiry, certificate.holder,
                             certificate.organizationName].compactMap { $0 }.joined(separator: " · ")
                Button {
                    model.selectTokenCertificate(certificate, in: slot)
                } label: {
                    if slot.certificate == certificate {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: title)
                    }
                }
                .disabled(!certificate.isCurrentlyValid)
            }
        } label: {
            // Expiry is visible on the token. A single line also fits the compact Mac menu.
            HStack(spacing: 9) {
                Image(systemName: "checkmark.seal").foregroundStyle(Theme.brand)
                if let certificate = slot.certificate {
                    Text(verbatim: certificate.fullFingerprint)
                        .font(.caption.monospaced()).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L10n.text(.token_choose_certificate)).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            #if os(macOS)
            .frame(minHeight: 38)
            #else
            .frame(minHeight: 44)
            #endif
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(.primary.opacity(0.12)))
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel(L10n.text(.token_choose_certificate))
        .accessibilityValue(slot.certificate?.signingLabel ?? "")
        .disabled(!model.canChangeSigningMethod)
        .accessibilityIdentifier("signing.token.certificate")
    }
}

/// Horizontally paged identity cards. Selection follows the visible page; dots and VoiceOver
/// provide the same selection without gestures. All geometry is derived from the card width.
struct CardSelector: View {
    enum Size {
        case compact, large, phone
        var maxWidth: CGFloat? {
            switch self {
            case .compact: return 288
            case .large: return 400
            case .phone: return 400
            }
        }
        #if os(macOS)
        func faceWidth(available: CGFloat, multiple: Bool = false) -> CGFloat {
            // Leave room for the shadow or the carousel arrows.
            max(120, min(maxWidth ?? .infinity, available - (multiple ? 88 : 8)))
        }
        #endif
    }

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var size: Size = .large
    var showsConnectionHelp = true
    var home = false
    #if os(iOS)
    var homeDocument: IdentityDocument?
    var homeDetails: MobileIdentityDisclosure?
    #endif
    @State private var showGuide = false
    @State private var changingPINFor: CardSlot?
    @State private var tokenPINHelp: TokenPINHelpContext?
    @State private var savingPINFor: CardSlot?
    @State private var replacingPINFor: CardSlot?
    @State private var removal: SavedCardRemoval?
    @State private var width: CGFloat = 288
    @State private var showingCEI = false
    @State private var visibleReader: String?
    @State private var userIsScrolling = false
    @State private var selectionPending = false
    @State private var selectionCommit: Task<Void, Never>?
    #if os(macOS)
    var presentDocument: ((CardSlot) -> Void)?
    @State private var hoveringCard = false
    @State private var documentCard: CardSlot?
    @State private var savedCopy: CardRecord?
    /// The saved card unlocked from this page. A copy opened in Settings is not shown here.
    @State private var unlockedHere: String?
    @Environment(\.controlActiveState) private var controlState
    private var resumableReader: CardSlot? {
        guard size != .compact, controlState == .key, documentCard == nil,
              !home || !model.waitingForHomeCard else { return nil }
        return model.resumableReaderCard
    }
    #endif
    private var cardWidth: CGFloat {
        #if os(macOS)
        return size.faceWidth(available: width, multiple: model.displayedCards.count > 1)
        #else
        // On Home the page margin is part of the selector: its own width must not depend on the number of cards.
        return max(120, min(size.maxWidth ?? 400, width - (home && size == .phone ? 56 : 8)))
        #endif
    }
    private var selectorMaxWidth: CGFloat? {
        #if os(macOS)
        return size == .compact ? size.maxWidth.map { $0 + (model.displayedCards.count > 1 ? 88 : 0) } : nil
        #else
        return home ? 580 : size.maxWidth
        #endif
    }
    private var sideInset: CGFloat { max(4, (width - cardWidth) / 2) }
    private var cardHeight: CGFloat { cardWidth / IDCardFace.ratio }
    private var selectedIndex: Int { model.displayedCards.firstIndex { $0.reader == model.selectedCard?.reader } ?? 0 }

    var body: some View {
        ZStack(alignment: .top) {
            if home { reservedSpace }
            VStack(spacing: 10) {
                wallet
                underCard
            }
        }
        #if os(iOS)
        .pinChangeDestination($changingPINFor)
        .sheet(item: $savingPINFor) { card in
            if let certificate = card.certificate { MobileSavePINSheet(certificate: certificate) }
        }
        .sheet(item: $replacingPINFor) { card in
            if let certificate = card.certificate { MobileSavePINSheet(certificate: certificate, replacing: true) }
        }
        .sheet(isPresented: $showGuide) { ConnectionGuideView() }
        #elseif os(macOS)
        .sheet(item: $changingPINFor) { ChangePINView(card: $0).environment(model).appPreferences() }
        .sheet(item: $savingPINFor) { SaveSigningPINSheet(card: $0) }
        .sheet(item: $replacingPINFor) { card in
            if let certificate = card.certificate { SaveSigningPINSheet(replacing: certificate) }
        }
        .sheet(item: $savedCopy) { record in
            if model.demoMode { MacDemoDocumentSheet(account: record.id) }
            else { RegisteredCopySheet(record: record, staysOpen: home) }
        }
        .sheet(item: $documentCard) { card in
            IdentityDocumentSheet(card: card)
        }
        #if DEBUG
        .task {
            if model.isScreenshotCapture, size == .large,
               ProcessInfo.processInfo.environment["MSIGN_CAPTURE_SHEET"] == "identity",
               let selected = model.selectedCard, let id = selected.certificate?.sha1Hex,
               model.demoIdentity.documents[id] != nil { documentCard = selected }
        }
        #endif
        .onChange(of: resumableReader, initial: true) { _, card in
            guard let card else { return }
            Task { @MainActor in
                guard resumableReader == card else { return }
                await model.resumeReaderPreview(card)
            }
        }
        #endif
        #if DEBUG
        .task {
            if model.isScreenshotCapture, size == .large, let selected = model.selectedCard, selected.isToken,
               ProcessInfo.processInfo.environment["MSIGN_CAPTURE_SHEET"]?.hasPrefix("tokenPIN-") == true { changingPINFor = selected }
        }
        #endif
        .sheet(item: $tokenPINHelp) { TokenPINHelpSheet(context: $0) }
        .modifier(SavedCardRemovalAlert(removal: $removal))
        .frame(maxWidth: selectorMaxWidth ?? .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(maxWidth: .infinity)
        .onDisappear {
            selectionCommit?.cancel(); userIsScrolling = false; selectionPending = false
            #if os(macOS)
            lockSavedCard()
            #endif
        }
        #if os(macOS)
        .onChange(of: model.homeReaderPage) { lockSavedCard() }
        #endif
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1)
            case .decrement: move(-1)
            @unknown default: break
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: model.selectedCard?.reader)
        #endif
    }

    /// The cards alone, without what belongs under them.
    @ViewBuilder private var wallet: some View {
        if home, let current = model.homeReaderPage, model.homeReaderPages.count > 1 || model.waitingForHomeCard {
            homeWallet(current)
        } else if model.displayedCards.isEmpty {
            EmptyCardFace(content: .init(status: model.status), compact: size == .compact,
                          showsAction: showsConnectionHelp) { showGuide = true }
                .frame(width: cardWidth)
                // Empty-state text and its action can be taller than an ID card in a narrow pane.
                .frame(minHeight: cardHeight)
                .fixedSize(horizontal: false, vertical: true)
                #if os(iOS)
                // Match the single-card pager's space for the shadow on both edges.
                .padding(.vertical, 4)
                #endif
        } else {
            #if os(iOS)
            TabView(selection: Binding(get: { model.selectedCard?.reader ?? "" }, set: { reader in
                // TabView may write back the temporary fallback after a reader disappears.
                if reader != model.selectedCard?.reader { model.selectCard(reader) }
            })) {
                ForEach(model.displayedCards) { card in
                    cardFace(card)
                        .padding(.bottom, model.displayedCards.count > 1 ? 32 : 0)
                        .tag(card.reader)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: model.displayedCards.count > 1 ? .always : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .frame(height: cardHeight + (model.displayedCards.count > 1 ? 36 : 8))
            .allowsHitTesting(model.currentStep == nil)
            #else
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(model.displayedCards) { card in
                        cardFace(card)
                            .frame(width: width)
                            .cardPagingTarget(card.reader)
                            .id(card.reader)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 4)
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollIndicators(.never)   // .hidden still shows a bar when a mouse is connected
            .modifier(CardPaging(visible: $visibleReader, interactionChanged: interactionChanged))
            .scrollPosition(id: $visibleReader, anchor: .center)
            .scrollDisabled(model.currentStep != nil)
            .fixedSize(horizontal: false, vertical: size == .compact)
            .frame(height: size == .compact ? nil : cardHeight + 8)
            .overlay {
                if model.displayedCards.count > 1 {
                    HStack {
                        carouselArrow(-1)
                        Spacer()
                        carouselArrow(1)
                    }
                    .padding(.horizontal, 4)
                    .opacity(hoveringCard ? 1 : 0)
                    .allowsHitTesting(hoveringCard)
                    .accessibilityHidden(!hoveringCard)
                }
            }
            .onHover { hoveringCard = $0 }
            .onAppear { visibleReader = model.selectedCard?.reader }
            .task(id: width) {
                // Content margins and card width are measured after the first layout. Restore the
                // selected item with the native proxy once that geometry is available.
                let target = model.selectedCard?.reader
                await Task.yield()
                guard !Task.isCancelled, let target else { return }
                proxy.scrollTo(target, anchor: .center)
            }
            .onChange(of: visibleReader) { _, reader in
                if selectionPending && !userIsScrolling { commitSelectionWhenSettled() }
            }
            .onChange(of: model.selectedCard?.reader) { _, reader in
                // During a swipe the binding already contains this reader. Only explicit selection
                // changes (keyboard, card replacement) need an imperative scroll.
                guard !userIsScrolling, !selectionPending, visibleReader != reader, let reader else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    visibleReader = reader
                    proxy.scrollTo(reader, anchor: .center)
                }
            }
            }
            #endif
            #if os(macOS)
            if model.displayedCards.count > 1 {
                HStack(spacing: 0) {
                    // A reader may disappear while SwiftUI is still updating its old
                    // children. Capture each card's value rather than a live array index.
                    ForEach(model.displayedCards) { card in
                        Button {
                            guard model.currentStep == nil,
                                  model.displayedCards.contains(where: { $0.reader == card.reader }) else { return }
                            model.selectCard(card.reader)
                        } label: {
                            Circle()
                                .fill(card.reader == model.selectedCard?.reader ? Color.accentColor : Color.secondary.opacity(0.3))
                                .frame(width: 7, height: 7)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.currentStep != nil)
                        .accessibilityLabel(card.isToken ? USBTokenContent(slot: card).accessibilityLabel :
                            IdentityCardContent(card: card, documentExpiry: model.identityDocument(for: card)?.expiryDate).accessibilityLabel)
                        .accessibilityAddTraits(card.reader == model.selectedCard?.reader ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            #endif
        }
    }

    /// Home shows one of these at a time, all of them in the same place.
    @ViewBuilder private var underCard: some View {
        if home && model.waitingForHomeCard && model.homeReaderPage != nil {
            Text(model.homeReaderInstruction)
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .accessibilityIdentifier("home.card.insert")
        } else if let selected = model.selectedCard {
            if selected.tokenCertificates.count > 1 {
                #if os(iOS)
                if model.signingMethod == .reader { TokenCertificateMenu(slot: selected).frame(maxWidth: home ? cardWidth : nil) }
                #else
                TokenCertificateMenu(slot: selected).frame(maxWidth: cardWidth)
                #endif
            }
        }
    }

    /// The room of the tallest state: several cards with their page control, and one row under them. Inserting,
    /// removing or swiping a card then moves nothing below it.
    private var reservedSpace: some View {
        VStack(spacing: 10) {
            Color.clear.frame(height: HomeCardPager<EmptyView>.height(width: min(580, width)))
            ZStack {
                Text(model.homeReaderInstruction).font(.subheadline)
                if let slot = model.displayedCards.first(where: { $0.tokenCertificates.count > 1 }) {
                    TokenCertificateMenu(slot: slot).frame(maxWidth: cardWidth)
                }
            }
            .hidden()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func homeWallet(_ current: HomeCard) -> some View {
        let pages = model.homeReaderPages
        if pages.count > 1 {
            HomeCardPager(ids: pages.map(\.id), selected: current.id,
                          enabled: model.canChangeSigningMethod && model.status != .unavailable,
                          label: { id in
                guard let page = pages.first(where: { $0.id == id }) else { return "" }
                switch page {
                case .inserted(let slot):
                    return slot.isToken ? USBTokenContent(slot: slot).accessibilityLabel : IdentityCardContent(card: slot).accessibilityLabel
                case .saved(let cert): return cert.holder + ", " + L10n.text(.home_card_saved)
                }
            }, select: { id in
                if let page = pages.first(where: { $0.id == id }) { model.selectHomeReaderPage(page) }
            }) { id, width in
                if let page = pages.first(where: { $0.id == id }) {
                    switch page {
                    case .inserted(let slot): cardFace(slot, width: width)
                    case .saved(let cert): savedFace(cert, width: width)
                    }
                }
            }
        } else if case .saved(let cert) = current {
            savedFace(cert, width: cardWidth)
                #if os(iOS)
                // The same place as an inserted card, whose pager leaves room for the shadow.
                .padding(.vertical, 4)
                #endif
        }
    }

    #if os(macOS)
    private func lockSavedCard() {
        guard let id = unlockedHere else { return }
        unlockedHere = nil
        if model.registeredPreview(for: id) != nil { model.clearRegisteredPreview() }
    }
    #endif

    private func savedFace(_ certificate: HomeCard.Certificate, width: CGFloat) -> some View {
        let status = L10n.text(.home_card_saved)
        let cei = certificate.country == .romania && model.homeReaderPage == .saved(certificate)
        #if os(macOS)
        let id = certificate.sha1Hex, front = model.homeReaderPage == .saved(certificate)
        let known = front && IdentityDisplayPrivacy.shared.isActive && model.knownSigningCertificates.contains { $0.der == certificate.der }
        let document = !known ? nil : model.demoMode
            ? (model.demoIdentity.saved.contains(id) ? model.demoIdentity.documents[id] : nil)
            : unlockedHere == id ? model.registeredPreview(for: id) : nil
        let content = document.map { IdentityCardContent.mobile($0, saved: true, sample: model.demoMode) }
            ?? IdentityCardContent(certificate: certificate)
        let hasCopy = model.hasStoredIdentityPreview(certID: id)
        let disclosure = hasCopy || cei ? CardDetailsLabel.width(for: width) : 0
        #else
        let sample = MobileDemoCard(certificate, model: model)
        // Only the page in front can show what was unlocked for it.
        let document = sample?.document ?? (model.homeReaderPage == .saved(certificate) ? homeDocument : nil)
        let content = document.map { IdentityCardContent.mobile($0, saved: true, sample: sample != nil) }
            ?? IdentityCardContent(certificate: certificate)
        let illustration = sample?.illustration
        let portrait = illustration == nil ? document?.portrait : nil
        let disclosure = cei ? width * 0.27 : model.homeReaderPage?.certificate == certificate && homeDetails != nil
            ? homeDetails?.width ?? width * 0.35 : 0
        #endif
        #if os(macOS)
        let face = IDCardFace(card: content, disclosureWidth: disclosure, savedStatus: status,
                              portrait: model.romanianPortrait(for: certificate.der) ?? document?.portrait)
            .privacySensitive(document != nil)
        #else
        let face = IDCardFace(card: content, disclosureWidth: disclosure, savedStatus: status,
                              portrait: portrait, illustration: illustration)
            .privacySensitive(document != nil)
        #endif
        return face
            .frame(width: width, height: width / IDCardFace.ratio)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(content.accessibilityLabel + ", " + status)
            .accessibilityAddTraits(model.homeReaderPage == .saved(certificate) ? .isSelected : [])
            #if os(iOS)
            .overlay { if cei { ceiBadge(certificate, width: width) } else if disclosure > 0 { homeDetails?.onCard } }
            #else
            .overlay(alignment: .bottomTrailing) {
                if cei { ceiBadge(certificate, width: width) }
                else if hasCopy {
                    Button {
                        savedCopy = model.registeredCards.first { $0.id == certificate.sha1Hex }
                        unlockedHere = savedCopy?.id
                    } label: { CardDetailsLabel(action: document == nil ? .unlock : .view, cardWidth: width) }
                        .accessibilityLabel(L10n.text(document == nil ? .identity_preview_open : .identity_details))
                        .buttonStyle(.plain)
                        .padding(.trailing, width * 0.045)
                        .padding(.bottom, max(0, width / IDCardFace.ratio * 0.132 - 17))
                }
            }
            #endif
    }

    @ViewBuilder private func ceiBadge(_ certificate: HomeCard.Certificate, width: CGFloat) -> some View {
        let visible = model.romanianImages?.certificate.der == certificate.der
        let saved = model.hasRomanianCopy(.details, certificate.der) || model.hasRomanianCopy(.signature, certificate.der)
        #if os(macOS)
        let action = CardDetailsAction(visible: visible, savedCopy: saved, savedAccess: false)
        Button { showingCEI = true } label: { CardDetailsLabel(action: action, cardWidth: width) }
            .buttonStyle(.plain).accessibilityLabel(L10n.text(action.title))
            .padding(.trailing, width * 0.045).padding(.bottom, max(0, width / IDCardFace.ratio * 0.132 - 17))
            .sheet(isPresented: $showingCEI) { RomanianImagesSheet(item: model.signItems.first, automaticUnlock: true) }
        #else
        MobileIdentityDisclosure(action: visible ? .view : saved ? .unlock : .scan,
                                 enabled: model.canChangeSigningMethod, width: .constant(width * 0.27)) {
            showingCEI = true
        }.onCard
            .sheet(isPresented: $showingCEI) { RomanianImagesSheet(item: model.signItems.first, automaticUnlock: true) }
        #endif
    }

    @ViewBuilder private func cardFace(_ card: CardSlot, width: CGFloat? = nil) -> some View {
        let cardWidth = width ?? self.cardWidth
        if card.isToken {
            let selected = card.reader == model.selectedCard?.reader
            ZStack(alignment: .topTrailing) {
                USBTokenFace(token: .init(slot: card, busy: selected && model.currentStep != nil),
                             width: cardWidth, reservesOptions: true)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                optionsButton(card, selected: selected)
            }
            .accessibilityElement(children: .contain)
            .contextMenu {
                if selected && model.canChangeSigningMethod { cardOptions(card) }
            }
        } else {
            let selected = card.reader == model.selectedCard?.reader
            // The corner beside the headings, clear of the names, the chip and the status.
            ZStack(alignment: .topTrailing) {
                identityFace(card, cardWidth: cardWidth)
                if selected && !(home && model.waitingForHomeCard) { optionsButton(card, selected: true) }
            }
        }
    }

    private func optionsButton(_ card: CardSlot, selected: Bool) -> some View {
        let ink = card.isToken ? Color.white : IDCardFace.ink
        let title = L10n.text(card.isToken ? .token_options : .card_actions)
        return Menu { cardOptions(card) } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 30, height: 30)
                .background(.white.opacity(card.isToken ? 0.16 : 0.6), in: Circle())
                .overlay(Circle().strokeBorder(ink.opacity(card.isToken ? 0.3 : 0.2)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.button)
        .menuIndicator(.hidden)
        #endif
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("reader.options")
        .help(title)
        .disabled(!model.canChangeSigningMethod || !selected)
        .padding(6)
    }

    private func identityFace(_ card: CardSlot, cardWidth: CGFloat) -> some View {
        let cardHeight = cardWidth / IDCardFace.ratio
        let cei = card.certificate?.country == .romania && card == model.selectedCard
        #if os(macOS)
        let wraps = size == .compact
        let document = model.identityDocument(for: card)
        let sample = model.demoMode && card.certificate.map { model.demoIdentity.documents[$0.sha1Hex] != nil } == true
        let showAction = !wraps && (sample || document != nil || model.canReadIdentityDocument(for: card))
        let actionWidth = showAction ? CardDetailsLabel.width(for: cardWidth) : 0
        let content = IdentityCardContent(card: card, documentExpiry: document?.expiryDate)
        let illustration: CGImage? = nil
        let portrait = IdentityDisplayPrivacy.shared.isActive ? document?.portrait : nil
        #else
        let wraps = false
        let sample = MobileDemoCard(card.certificate, model: model)
        let document = sample?.document ?? (card == model.selectedCard ? homeDocument : nil)
        let showAction = homeDetails != nil && card == model.selectedCard && (!home || !model.waitingForHomeCard)
        let actionWidth = showAction ? (homeDetails?.width ?? cardWidth * 0.35) : 0
        let content = IdentityCardContent(card: card, documentExpiry: document?.expiryDate)
        let illustration = sample?.illustration
        let portrait = illustration == nil ? document?.portrait : nil
        #endif
        return IDCardFace(card: content, busy: model.currentStep != nil && card.reader == model.selectedCard?.reader,
                          disclosureWidth: cei ? cardWidth * 0.28 : actionWidth, inUse: model.displayedCards.count > 1 && card.reader == model.selectedCard?.reader,
                          wrappingWidth: wraps ? cardWidth : nil,
                          portrait: model.romanianPortrait(for: card.certificate?.der) ?? portrait, illustration: illustration)
            .frame(width: cardWidth, height: wraps ? nil : cardHeight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(content.accessibilityLabel)
            .accessibilityAddTraits(card.reader == model.selectedCard?.reader ? .isSelected : [])
            .contextMenu { cardOptions(card) }
            #if os(iOS)
            .privacySensitive(document != nil)
            .overlay {
                if cei, let cert = card.certificate { ceiBadge(cert, width: cardWidth) }
                else if showAction { homeDetails?.onCard }
            }
            #elseif os(macOS)
            .overlay(alignment: .bottomTrailing) {
                if cei, let cert = card.certificate { ceiBadge(cert, width: cardWidth) }
                else if showAction, let id = card.certificate?.sha1Hex {
                    let action = CardDetailsAction(visible: document != nil,
                                                   savedCopy: model.hasStoredIdentityPreview(certID: id),
                                                   savedAccess: model.hasStoredIdentityAccess(certID: id))
                    let title = L10n.text(action.title)
                    let hint = L10n.text(action.hint)
                    Button {
                        if let presentDocument { presentDocument(card) }
                        else { documentCard = card }
                    } label: {
                        CardDetailsLabel(action: action, cardWidth: cardWidth)
                    }
                    .buttonStyle(.plain).disabled(model.currentStep != nil)
                    .accessibilityLabel(title).accessibilityHint(hint)
                    .help(hint).accessibilityIdentifier("card.identity")
                    .padding(.trailing, cardWidth * 0.045)
                    .padding(.bottom, max(0, cardHeight * 0.132 - 17))
                }
            }
            #endif
    }

    @ViewBuilder private func cardOptions(_ card: CardSlot) -> some View {
        if card.isToken {
            ForEach(Array(model.tokenMenu(for: card).items.enumerated()), id: \.offset) { _, item in
                tokenAction(item, card: card)
            }
            Divider()
        } else if model.pinChangeCard == card {
            Button { changingPINFor = card } label: {
                Label(L10n.text(.pin_change_title), systemImage: "rectangle.and.pencil.and.ellipsis")
            }
            .disabled(!model.canChangeCardPIN(for: card))
            .accessibilityIdentifier("reader.changePIN")
            NewPINWithPUKStub()
            if let certificate = card.certificate, certificate.pinAccount().map({ model.hasStoredPIN(certID: $0) }) == true {
                changeSavedPIN(card, enabled: model.canReplaceSavedPIN(for: certificate))
            }
            Divider()
        }
        Button { model.rereadCards() } label: {
            Label(L10n.text(card.isToken ? .token_reread : .ui_read_the_card_again), systemImage: "arrow.clockwise")
        }
    }

    private func changeSavedPIN(_ card: CardSlot, enabled: Bool) -> some View {
        Button { replacingPINFor = card } label: {
            Label(L10n.text(.saved_pin_change) + "…", systemImage: "key")
        }
        .disabled(!enabled)
        .accessibilityIdentifier("reader.changeSavedPIN")
    }

    @ViewBuilder private func tokenAction(_ item: TokenMenuContent.Item, card: CardSlot) -> some View {
        switch item {
        case .changePIN(let enabled, let reason):
            Button { changingPINFor = card } label: {
                Text(L10n.text(.token_change_pin) + "…")
                if let reason { Text(L10n.text(reason)) }
                Image(systemName: "rectangle.and.pencil.and.ellipsis")
            }
            .disabled(!enabled)
            .accessibilityIdentifier("reader.tokenChangePIN")
        case .newPINWithPUK: NewPINWithPUKStub()
        case .savePIN(let enabled):
            Button { savingPINFor = card } label: { Label(L10n.text(.token_save_pin) + "…", systemImage: "key") }
                .disabled(!enabled)
                .accessibilityIdentifier("reader.tokenSavePIN")
        case .changeSavedPIN(let enabled): changeSavedPIN(card, enabled: enabled)
        case .deleteSavedPIN(let account):
            Button(role: .destructive) { removal = .pin(account) } label: {
                Label(L10n.text(.token_delete_saved_pin), systemImage: "trash")
            }
            .accessibilityIdentifier("reader.tokenDeletePIN")
        case .help:
            Button {
                tokenPINHelp = card.certificate.flatMap { TokenPINHelpContext(certificate: $0) }
            } label: { Label(L10n.text(.token_pin_help), systemImage: "questionmark.circle") }
            .accessibilityIdentifier("reader.tokenPINHelp")
        }
    }

    #if os(macOS)
    private func carouselArrow(_ direction: Int) -> some View {
        let title = L10n.text(direction < 0 ? .ui_previous_card : .ui_next_card)
        return Button { move(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(model.currentStep != nil || (direction < 0 ? selectedIndex == 0 : selectedIndex >= model.displayedCards.count - 1))
        .accessibilityLabel(title)
        .help(title)
    }
    #endif

    private func interactionChanged(_ active: Bool) {
        if active {
            selectionCommit?.cancel()
            userIsScrolling = true
            selectionPending = true
        } else if selectionPending {
            userIsScrolling = false
            commitSelectionWhenSettled()
        }
    }

    private func commitSelectionWhenSettled() {
        selectionCommit?.cancel()
        selectionCommit = Task { @MainActor in
            if #available(iOS 18.0, macOS 15.0, *) {
                await Task.yield()
            } else {
                // Older iOS has no native scroll-phase callback; debounce its final binding changes.
                try? await Task.sleep(for: .milliseconds(180))
            }
            guard !Task.isCancelled, !userIsScrolling else { return }
            if let reader = visibleReader, model.currentStep == nil,
               model.displayedCards.contains(where: { $0.reader == reader }) { model.selectCard(reader) }
            selectionPending = false
        }
    }

    private func move(_ delta: Int) {
        if home {
            let pages = model.homeReaderPages
            guard let current = model.homeReaderPage, let index = pages.firstIndex(of: current),
                  pages.indices.contains(index + delta) else { return }
            model.selectHomeReaderPage(pages[index + delta])
            return
        }
        guard !model.displayedCards.isEmpty, model.currentStep == nil else { return }
        let next = min(max(selectedIndex + delta, 0), model.displayedCards.count - 1)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            model.selectCard(model.displayedCards[next].reader)
        }
    }
}

extension IdentityCardContent {
    static func mobile(_ document: IdentityDocument, saved: Bool, sample: Bool = false) -> IdentityCardContent {
        let source = L10n.text(sample ? .demo_card_source : (saved ? .identity_preview_source : .identity_chip))
        let labels = IdentityCardLabels(surname: L10n.text(.ui_surname), givenNames: L10n.text(.ui_given_names),
                                        validUntil: L10n.text(.identity_expiry), issuer: L10n.text(.identity_state),
                                        selected: source, reading: source, signing: source, ready: source)
        return IdentityCardContent(reader: source, surname: document.surname, givenNames: document.givenNames,
                                   validUntil: IdentityCardContent.documentExpiryDate(document.expiryDate),
                                   issuer: document.issuingState, hasIdentity: true, problem: nil,
                                   hueShift: 0, accessibilityLabel: source, labels: labels)
    }
}
