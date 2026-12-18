import UIKit
import UniformTypeIdentifiers

/// "Quiosc" in the share sheet. Takes the web link being shared (Safari, or
/// any app that shares a link or text with a link in it), drops it in the
/// App Group inbox, says so for a moment and closes. The app saves it as an
/// "Ad hoc" story the next time it comes to the front.
final class ShareViewController: UIViewController {
    private let card = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 16
        card.translatesAutoresizingMaskIntoConstraints = false
        card.alpha = 0

        icon.tintColor = .label
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = .init(pointSize: 34, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false

        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(icon)
        card.addSubview(label)
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 240),
            icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            icon.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { @MainActor in
            let found = await Self.findLink(in: extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            if let found {
                ShareInbox.add(.init(url: found.url.absoluteString, title: found.title, sharedAt: Date()))
                show("Saved to Quiosc", symbol: "checkmark.circle.fill")
            } else {
                show("Quiosc can only save web pages", symbol: "xmark.circle")
            }
            try? await Task.sleep(for: .milliseconds(found == nil ? 1600 : 900))
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func show(_ text: String, symbol: String) {
        label.text = text
        icon.image = UIImage(systemName: symbol)
        UIView.animate(withDuration: 0.2) { self.card.alpha = 1 }
    }

    /// The first http(s) link: a URL attachment, else a link inside shared text.
    /// The title is the share's own text when it is not just the link.
    private static func findLink(in items: [NSExtensionItem]) async -> (url: URL, title: String?)? {
        for item in items {
            let hint = [item.attributedContentText?.string, item.attributedTitle?.string]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && !$0.hasPrefix("http") }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) {
                    let url = (loaded as? URL)
                        ?? (loaded as? String).flatMap(URL.init(string:))
                        ?? (loaded as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    if let url, isWeb(url) { return (url, hint) }
                }
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
                   let url = firstLink(in: text) {
                    let rest = text.replacingOccurrences(of: url.absoluteString, with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return (url, rest.isEmpty ? hint : rest)
                }
            }
            if let text = item.attributedContentText?.string, let url = firstLink(in: text) {
                return (url, hint)
            }
        }
        return nil
    }

    private static func isWeb(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return (scheme == "https" || scheme == "http") && url.host != nil
    }

    private static func firstLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap(\.url).first(where: isWeb)
    }
}
