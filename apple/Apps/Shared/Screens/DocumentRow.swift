import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit
#if os(iOS)
import QuickLook
#endif

struct DocumentRow: View {
    // SwiftUI can keep a row alive during removal animations. Keep its display value
    // instead of a collection-index Binding that becomes invalid when signing dequeues it.
    let item: SignItem
    var onAddDocument: (() -> Void)? = nil
    @State private var editingStamp = false
    @State private var readingImages = false
    @Environment(AppModel.self) private var model

    private var format: Binding<SignFormat> {
        Binding(
            get: { model.signItems.first { $0.id == item.id }?.format ?? item.format },
            set: { value in
                guard let index = model.signItems.firstIndex(where: { $0.id == item.id }) else { return }
                model.signItems[index].format = value
            }
        )
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    var body: some View {
        Group {
        #if os(iOS)
        if dynamicTypeSize.isAccessibilitySize { accessibilityRow }
        else if sizeClass == .compact { compactRow }
        else { standardRow }
        #else
        standardRow
        #endif
        }
        .task(id: item.id) {
            while !Task.isCancelled {
                await model.refreshExistingSignatures().value
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    #if os(iOS)
    private var accessibilityRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.url.lastPathComponent)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .top, spacing: 12) {
                Text(item.sizeText).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                rowOptions
            }
            selectionTags
            existingSignatures
            if let error = item.signingError {
                SigningErrorNotice(message: error, needsInternet: item.needsInternet,
                                   identifier: "sign.error." + item.url.lastPathComponent)
                    .font(.caption)
            }
        }
    }

    private var compactRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: item.format.xades == nil ? "doc.richtext" : "doc.text")
                    .font(.body).foregroundStyle(.secondary).frame(width: 20)
                Text(item.url.lastPathComponent)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(item.sizeText).font(.caption2).foregroundStyle(.secondary).fixedSize()
                rowOptions
            }
            selectionTags.padding(.leading, 28).padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            existingSignatures
            if let error = item.signingError {
                SigningErrorNotice(message: error, needsInternet: item.needsInternet,
                                   identifier: "sign.error." + item.url.lastPathComponent)
                    .font(.caption).padding(.leading, 28)
            }
        }
    }
    #endif

    private var standardRow: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: item.format.xades == nil ? "doc.richtext" : "doc.text")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent).fixedSize(horizontal: false, vertical: true)
                Text(item.sizeText).font(.caption).foregroundStyle(.secondary)
                selectionTags.padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
                existingSignatures
                if let error = item.signingError {
                    SigningErrorNotice(message: error, needsInternet: item.needsInternet,
                                       identifier: "sign.error." + item.url.lastPathComponent)
                        .font(.callout)
                }
            }
            Spacer(minLength: 8)
            rowOptions

        }
    }
    /// Below the choices for the new signature, so those are not read as belonging to an earlier one.
    @ViewBuilder private var existingSignatures: some View {
        if let reports = model.existingSignatures.reports[item.id] {
            ExistingSignaturesView(reports: reports, certificate: model.documentCertificate)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sign.existing." + item.url.lastPathComponent)
        }
    }
    private var stampSummary: String {
        if item.stamp?.isHandwritten == true { return L10n.text(.ro_handwriting) }
        return item.stamp.map { stamp in
            if stamp.allPages { return L10n.text(.file_stamp_all) }
            if !stamp.otherPages.isEmpty { return L10n.text(.file_stamp_pages, PDFStampPages.text(stamp.stampedPages(pageCount: 0))) }
            return "\(L10n.text(.file_stamp_page)) \(stamp.page + 1)"
        } ?? L10n.text(.file_stamp_off)
    }
    @ViewBuilder private var selectionTags: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { tags }
            VStack(alignment: .leading, spacing: 4) { tags }
        }
    }
    /// What the selected card will make of this file: a Romanian card signs the plain forms only.
    private var shownFormat: SignFormat { item.format.available(for: model.cardCountry) }
    @ViewBuilder private var tags: some View {
        Label(shownFormat.label, systemImage: item.format.xades == nil ? "doc.richtext" : "doc.badge.gearshape")
            .accessibilityIdentifier("sign.selectedFormat." + shownFormat.rawValue)
            .font(.caption2).foregroundStyle(Color.blue).padding(.horizontal, 6).padding(.vertical, 3).background(Color.blue.opacity(0.1), in: Capsule())
        if item.format.xades == nil {
            Label(stampSummary, systemImage: "signature")
                .font(.caption2).foregroundStyle(item.stamp == nil ? Color.secondary : Color.green).padding(.horizontal, 6).padding(.vertical, 3).background((item.stamp == nil ? Color.secondary : Color.green).opacity(0.1), in: Capsule())
        }
    }
    private var rowOptions: some View {
        Menu {
            #if os(iOS)
            if let onAddDocument {
                Button(action: onAddDocument) { Label(L10n.text(.guided_add), systemImage: "plus") }
                    .accessibilityIdentifier("sign.addFiles")
                Divider()
            }
            #endif
            Section(L10n.text(.file_signing_type)) {
                ForEach(SignFormat.choices(for: item.url, country: model.cardCountry)) { choice in
                    #if os(macOS)
                    // A menu toggle draws the system check mark; a label's icon is not shown in Mac menus.
                    Toggle(choice.label, isOn: Binding(get: { choice == shownFormat },
                                                       set: { _ in format.wrappedValue = choice }))
                        .accessibilityIdentifier("sign.format." + choice.rawValue)
                    #else
                    Button { format.wrappedValue = choice } label: {
                        if choice == shownFormat { Label(choice.label, systemImage: "checkmark") }
                        else { Text(choice.label) }
                    }.accessibilityIdentifier("sign.format." + choice.rawValue)
                    #endif
                }
            }
            if item.format.xades == nil {
                Button { editingStamp = true } label: {
                    Label(L10n.text(item.stamp?.isHandwritten == true ? .ro_position_handwriting :
                                    item.stamp == nil ? .stamp_add : .stamp_edit), systemImage: "signature")
                }.accessibilityIdentifier("sign.editStamp")
                // A Romanian CEI carries its holder's handwritten signature: one more thing the stamp can show.
                if model.romanianCard != nil {
                    Button { readingImages = true } label: {
                        Label(L10n.text(.ro_use_handwriting), systemImage: "pencil.and.scribble")
                    }
                    .disabled(!model.canReadRomanianImages && model.romanianImages == nil &&
                              model.romanianCard.map { !model.hasRomanianCopy(.signature, $0.der) } != false)
                    .accessibilityIdentifier("sign.handwriting")
                }
            }
            Divider()
            Button(L10n.text(.file_remove), role: .destructive) { model.remove(item) }
                .accessibilityIdentifier("sign.remove")
        } label: {
            #if os(iOS)
            Image(systemName: "ellipsis").nativeButtonIconFrame()
            #else
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
            #endif
        }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            #else
            .nativeButtonStyle(.automatic)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            #endif
            .fixedSize()
            .accessibilityLabel(L10n.text(.file_options))
            .accessibilityIdentifier("sign.options." + item.url.lastPathComponent)
            .disabled(model.currentStep != nil)
                    #if DEBUG
                    .onAppear {
                        let env = ProcessInfo.processInfo.environment
                        if env["MSIGN_QA_STAMP_PREVIEW"] == "1", env["MSIGN_QA_NO_HARDWARE"] == "1",
                           env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
                           model.signItems.first?.id == item.id { editingStamp = true }
                    }
                    #endif
                    .sheet(isPresented: $readingImages) { RomanianImagesSheet(item: item) }
                    .sheet(isPresented: $editingStamp) {
                        PDFStampEditor(url: item.url, initial: item.stamp,
                                       holder: item.stamp?.handwrittenHolder ?? model.documentCertificate?.holder ?? "", save: { value in
                            guard let index = model.signItems.firstIndex(where: { $0.id == item.id }) else { return }
                            model.signItems[index].stamp = value
                        }, onBatch: { value in
                            guard model.currentStep == nil else { return }
                            model.signItems.stampEveryPDF(value, placedOn: item.id)
                        }, country: model.cardCountry)
                    }
    }

}
