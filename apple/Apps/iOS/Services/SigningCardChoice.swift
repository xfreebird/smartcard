import SwiftUI

/// Home pages through cards. Document review keeps the compact method and card choices.
struct SigningCardChoice: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    var size: CardSelector.Size = .phone
    var compact = false
    var signing = false
    var inlineReaderCards = false
    var homeIdle = false
    var shortWorkspace = false
    @State private var showsGuide = false
    @State private var showsReaderGuide = false
    @State private var showsReaderCards = false
    @State private var changingPINFor: CardSlot?
    private var nfc: Bool {
        #if DEBUG && targetEnvironment(simulator)
        // Present the phone’s default artwork in the offline preview without enabling NFC.
        if signing && !compact, let sample = model.identitySample,
           ["home", "home-empty", "home-locked", "home-multiple"].contains(sample) { return true }
        #endif
        return model.signingMethod == .nfc
    }
    private var readerHero: Bool { signing && !compact && !nfc }

    private var homeWidth: CGFloat {
        guard shortWorkspace else { return .infinity }
        let multiple = model.homeReaderPages.count > 1 || (nfc && !model.knownSigningCertificates.isEmpty)
        return multiple ? 400 : 336
    }

    var body: some View {
        VStack(spacing: compact || shortWorkspace ? 12 : (signing && sizeClass == .compact ? 16 : 24)) {
            if !compact {
                if signing {
                    MobileIdentityHome(nfc: nfc, idle: homeIdle && !showsGuide && !showsReaderGuide)
                        .frame(maxWidth: homeWidth)
                        .padding(.horizontal, sizeClass == .compact ? -24 : 0)
                }
                VStack(spacing: 10) {
                    Text(L10n.text(signing ? .guided_start : .guided_card_title))
                        .font(signing && (sizeClass == .compact || shortWorkspace) ? .title2.bold() : .largeTitle.bold())
                        .multilineTextAlignment(.center)
                    Text(L10n.text(signing ? .guided_start_body : .guided_card_body))
                        .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                Menu {
                    Button { model.selectSigningMethod(.nfc) } label: {
                        Label(L10n.text(.guided_contactless), systemImage: "wave.3.right")
                    }.disabled(!model.nfcAvailable).accessibilityIdentifier("signing.method.nfc")
                    Button { model.selectSigningMethod(.reader) } label: {
                        Label(L10n.text(.guided_reader), systemImage: "creditcard")
                    }.accessibilityIdentifier("signing.method.reader")
                } label: {
                    choiceRow(icon: nfc ? "wave.3.right" : "creditcard",
                              title: L10n.text(nfc ? .guided_contactless : .guided_reader),
                              caption: L10n.text(.guided_method_caption))
                }.accessibilityIdentifier("signing.method")
                .accessibilityLabel(L10n.text(nfc ? .guided_contactless : .guided_reader))
                .disabled(!model.canChangeSigningMethod)

                if nfc && !model.knownSigningCertificates.isEmpty && !(signing && !compact) {
                    Divider().padding(.leading, 56)
                    Menu {
                        Button(L10n.text(.nfc_use_another_card)) {
                            if signing { model.selectHomeNFCCard(nil) }
                            else { model.useAnotherNFCCard() }
                        }
                            .accessibilityIdentifier("signing.nfc.anotherCard")
                        ForEach(model.knownSigningCertificates, id: \.sha1Hex) { certificate in
                            Button("\(certificate.holder) · \(certificate.sha1Hex.suffix(8))") {
                                if signing { model.selectHomeNFCCard(certificate) }
                                else { model.selectNFCCard(certificate.sha1Hex) }
                            }
                            .accessibilityIdentifier("signing.nfc.identity.\(certificate.sha1Hex)")
                        }
                    } label: {
                        choiceRow(icon: "person.crop.circle", title: (signing ? model.documentNFCCertificate : model.nfcCertificate)?.holder ?? L10n.text(.nfc_card_any))
                    }.disabled(!model.canChangeSigningMethod).accessibilityIdentifier("signing.nfc.card")
                } else if !nfc && !inlineReaderCards && !readerHero {
                    Divider().padding(.leading, 56)
                    Button { showsReaderCards = true } label: {
                        choiceRow(icon: model.status.cardPresent ? "person.crop.circle" : "cable.connector",
                                  title: (signing ? model.documentCertificate : model.certificate)?.holder ?? model.status.title,
                                  caption: signing && model.waitingForHomeCard ? L10n.text(.home_card_saved)
                                     : model.certificate == nil ? nil : model.selectedCard?.reader)
                    }.disabled(!model.canChangeSigningMethod).accessibilityIdentifier("signing.reader.cards")
                    if let selected = model.selectedCard, selected.tokenCertificates.count > 1,
                       !signing || !model.waitingForHomeCard {
                        Divider().padding(.leading, 56)
                        TokenCertificateMenu(slot: selected).padding(.horizontal, 16).padding(.vertical, 8)
                    }
                }
            }
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.04)))
            .buttonStyle(.plain)
            if !nfc && inlineReaderCards {
                VStack(spacing: 10) {
                    CardSelector(size: size, showsConnectionHelp: false)
                        .accessibilityIdentifier("signing.reader.cards")
                    if model.displayedCards.count > 1 {
                        Text(L10n.text(.guided_reader_swipe))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
            if readerHero, !model.waitingForHomeCard, let card = model.pinChangeCard {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { readerActions(card) }
                    VStack(spacing: 0) { readerActions(card) }
                }
            } else {
                helpButton
            }
        }
        .frame(maxWidth: 560)
        .pinChangeDestination($changingPINFor)
        .sheet(isPresented: $showsGuide) { NFCGuideView() }
        .sheet(isPresented: $showsReaderGuide) { ConnectionGuideView() }
        .sheet(isPresented: $showsReaderCards) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 16) {
                        CardSelector(size: .large, home: signing)
                        if model.displayedCards.count > 1 {
                            Text(L10n.text(.guided_reader_swipe))
                                .font(.subheadline).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }.padding(24)
                }
                    .navigationTitle(L10n.text(.settings_card_reader)).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text(.ui_done)) { showsReaderCards = false }
                    } }
            }.presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func readerActions(_ card: CardSlot) -> some View {
        Button { changingPINFor = card } label: {
            Label(L10n.text(.pin_change_title), systemImage: "rectangle.and.pencil.and.ellipsis")
                .font(.subheadline).frame(minHeight: 44)
        }
        .tint(Theme.brand)
        .disabled(!model.canChangeCardPIN(for: card))
        .accessibilityIdentifier("reader.changePIN")
        helpButton
    }

    private var helpButton: some View {
        Button { if nfc { showsGuide = true } else { showsReaderGuide = true } } label: {
            Label(L10n.text(.nfc_how_it_works), systemImage: "questionmark.circle")
                .font(.subheadline).frame(minHeight: 44)
        }.tint(Theme.brand).accessibilityIdentifier("signing.nfc.help")
    }

    private func choiceRow(icon: String, title: String, caption: String? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.brand).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }.padding(16).frame(minHeight: signing && !compact ? 88 : 62).contentShape(Rectangle())
    }
}

/// The same card, palette and proportions for NFC and a physical reader.

struct NFCSymbol: View {
    var body: some View { SigningCardIllustration() }
}

struct NFCGuideView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            NFCGuideContent()
            .navigationTitle(L10n.text(.nfc_how_it_works))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(L10n.text(.ui_done)) { dismiss() }.accessibilityIdentifier("nfc.help.close")
            } }
        }
        .accessibilityIdentifier("nfc.help")
    }
}

struct CardHelpSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.documentSigningWorkspace) private var forDocument
    let usesReader: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text(.ui_card_problems))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("signing.help.cardProblems")
            CardTroubleshooting(usesReader: usesReader)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if (forDocument ? model.documentCertificate : model.signingCertificate) != nil {
                NavigationLink {
                    CardScreen(detailsOnly: true)
                } label: {
                    Label(L10n.text(.card_details_title), systemImage: "person.text.rectangle")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.brand)
                .accessibilityIdentifier("help.cardDetails")
            }
        }
    }
}

struct NFCGuideContent: View {
    var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    NFCSymbol().frame(maxWidth: .infinity)
                    step(1, .nfc_guide_document, .nfc_guide_document_body)
                    step(2, .nfc_guide_pin, .nfc_guide_pin_body)
                    step(3, .nfc_guide_tap, .nfc_guide_tap_ios)
                    Label(L10n.text(.nfc_guide_result), systemImage: "checkmark.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Divider()
                    CardHelpSection(usesReader: false)
                }.padding(24).frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
    }
    private func step(_ number: Int, _ title: L10n.Key, _ detail: L10n.Key) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text("\(number)").font(.headline).foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32).background(Color.accentColor.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text(title)).font(.headline)
                Text(L10n.text(detail)).font(.body).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}

struct SigningHelpPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.signingMethod == .nfc { NFCGuideContent() }
            else { ReaderGuideContent() }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(L10n.text(.nfc_how_it_works))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.help.page")
    }
}
