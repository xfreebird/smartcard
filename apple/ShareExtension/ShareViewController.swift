import UIKit
import UniformTypeIdentifiers

/// Saves shared files to the app group. iOS does not allow a share extension to
/// bring its containing app to the foreground; the user opens it after saving.
final class ShareViewController: UIViewController {
    private let status = UILabel()
    private let detail = UILabel()
    private let symbol = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let documents = UIStackView()
    private let nextSteps = UIStackView()
    private let done = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 24, leading: 24, bottom: 24, trailing: 24)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let brand = label("eSemnBun", style: .headline)
        brand.textAlignment = .center
        symbol.image = UIImage(systemName: "square.and.arrow.down")
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 48, weight: .medium)
        symbol.tintColor = .systemBlue
        symbol.contentMode = .scaleAspectFit
        symbol.isAccessibilityElement = false
        symbol.heightAnchor.constraint(equalToConstant: 64).isActive = true
        status.font = .preferredFont(forTextStyle: .title2)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        status.textAlignment = .center
        status.accessibilityTraits = .header
        status.text = NSLocalizedString("share_preparing", comment: "")
        detail.font = .preferredFont(forTextStyle: .body)
        detail.adjustsFontForContentSizeCategory = true
        detail.numberOfLines = 0
        detail.textAlignment = .center
        detail.textColor = .secondaryLabel
        detail.text = NSLocalizedString("share_preparing_detail", comment: "")
        documents.axis = .vertical
        documents.spacing = 12
        documents.isHidden = true
        nextSteps.axis = .vertical
        nextSteps.spacing = 16
        nextSteps.isHidden = true
        nextSteps.addArrangedSubview(label(NSLocalizedString("share_next", comment: ""), style: .headline))
        for (index, key) in ["share_step_close", "share_step_open"].enumerated() {
            let number = label(String(index + 1), style: .headline)
            number.textColor = .systemBlue
            number.textAlignment = .center
            number.widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
            number.setContentHuggingPriority(.required, for: .horizontal)
            number.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [number, label(NSLocalizedString(key, comment: ""), style: .body)])
            row.spacing = 12
            row.alignment = .top
            nextSteps.addArrangedSubview(row)
        }
        spinner.startAnimating()
        let stack = UIStackView(arrangedSubviews: [brand, symbol, spinner, status, detail, documents, nextSteps])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        var configuration: UIButton.Configuration
        if #available(iOS 26, *) {
            configuration = .prominentGlass()
        } else {
            configuration = .filled()
        }
        configuration.title = NSLocalizedString("share_done", comment: "")
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20)
        done.configuration = configuration
        done.isEnabled = false
        done.translatesAutoresizingMaskIntoConstraints = false
        done.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(done)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            done.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            done.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            done.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 52)
        ])
        isModalInPresentation = true
        receiveFiles()
    }

    private func label(_ text: String, style: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    private func receiveFiles() {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.data.identifier) }
        guard !providers.isEmpty, let inbox = SharedDelivery.inbox(),
              let delivery = try? SharedDelivery(inbox: inbox) else { finish(success: false); return }
        receive(providers[...], into: delivery, names: [])
    }

    /// One file at a time: the system's temporary copies do not pile up, and nothing is read into memory (R-06).
    private func receive(_ providers: ArraySlice<NSItemProvider>, into delivery: SharedDelivery, names: [String]) {
        guard let provider = providers.first else {
            do {
                try delivery.commit()
                finish(success: true, names: names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
            } catch { fail(delivery, error) }
            return
        }
        _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.data.identifier) { url, error in
            // The provider's temporary URL is valid only during this callback.
            var next = delivery
            let result = Result {
                guard let url else { throw error ?? SharedDelivery.Failure.notAFile }
                return try next.add(url, suggestedName: provider.suggestedName)
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let name): self.receive(providers.dropFirst(), into: next, names: names + [name])
                case .failure(let error): self.fail(next, error)
                }
            }
        }
    }

    private func fail(_ delivery: SharedDelivery, _ error: Error) {
        delivery.cancel()
        if case SharedDelivery.Failure.overLimit = error { finish(success: false, failure: "share_over_limit") }
        else { finish(success: false) }
    }

    private func finish(success: Bool, names: [String] = [], failure: String = "share_failed") {
        DispatchQueue.main.async {
            self.spinner.stopAnimating()
            self.spinner.isHidden = true
            self.symbol.image = UIImage(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            self.symbol.tintColor = success ? .systemGreen : .systemOrange
            self.status.text = NSLocalizedString(success ? "share_saved_title" : "share_failed_title", comment: "")
            self.detail.text = NSLocalizedString(success ? "share_saved_detail" : failure, comment: "")
            self.documents.isHidden = !success
            self.nextSteps.isHidden = !success
            for name in names {
                let icon = UIImageView(image: UIImage(systemName: "doc.text"))
                icon.tintColor = .secondaryLabel
                icon.contentMode = .scaleAspectFit
                icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
                let filename = self.label(name, style: .subheadline)
                filename.lineBreakMode = .byTruncatingMiddle
                filename.numberOfLines = 2
                let row = UIStackView(arrangedSubviews: [icon, filename])
                row.spacing = 12
                row.alignment = .center
                row.isLayoutMarginsRelativeArrangement = true
                row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
                row.backgroundColor = .secondarySystemBackground
                row.layer.cornerRadius = 14
                self.documents.addArrangedSubview(row)
            }
            self.done.isEnabled = true
            self.isModalInPresentation = false
            UIAccessibility.post(notification: .screenChanged, argument: self.status)
        }
    }

    @objc private func close() { extensionContext?.completeRequest(returningItems: nil) }
}
