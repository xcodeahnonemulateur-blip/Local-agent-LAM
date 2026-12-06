import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private struct Selection {
        let provider: NSItemProvider
        let identifier: String
        let kind: LAMShareInbox.Kind
    }

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let statusLabel = UILabel()
    private let saveButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var selection: Selection?
    private var isSaving = false
    private var didSave = false
    private var didFinish = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        configureView()

        let incoming = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let selections = incoming.flatMap { $0.attachments ?? [] }.compactMap(Self.selection(for:))
        guard selections.count == 1, let incomingSelection = selections.first else {
            detailLabel.text = "Sélectionne une seule image, vidéo ou adresse web."
            saveButton.isHidden = true
            return
        }
        selection = incomingSelection
        switch incomingSelection.kind {
        case .image: detailLabel.text = "Enregistre cette image sur cet iPhone."
        case .movie: detailLabel.text = "Enregistre cette vidéo sur cet iPhone."
        case .webURL: detailLabel.text = "Enregistre uniquement le lien, sans télécharger la page ni la vidéo."
        }
        statusLabel.text = "Aucun contenu n’est envoyé en ligne par Local Agent."
    }

    private func configureView() {
        titleLabel.text = "Partager vers Local Agent"
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits.insert(.header)

        detailLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.numberOfLines = 0

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0

        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.title = "Enregistrer dans Local Agent"
        buttonConfig.titleLineBreakMode = .byWordWrapping
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        saveButton.configuration = buttonConfig
        saveButton.addTarget(self, action: #selector(saveOrFinish), for: .touchUpInside)
        saveButton.accessibilityIdentifier = "lam.share.save"

        cancelButton.setTitle("Annuler", for: .normal)
        cancelButton.addTarget(self, action: #selector(cancel), for: .touchUpInside)

        spinner.hidesWhenStopped = true
        let stack = UIStackView(arrangedSubviews: [titleLabel, detailLabel, statusLabel, spinner, saveButton, cancelButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -22)
        ])
    }

    private static func selection(for provider: NSItemProvider) -> Selection? {
        // Prefer a concrete movie or image representation over incidental text or file URLs.
        let offered = provider.registeredTypeIdentifiers.compactMap { identifier in
            UTType(identifier).map { (identifier, $0) }
        }
        for (requested, kind) in [(UTType.movie, LAMShareInbox.Kind.movie), (.image, .image)] {
            if let match = offered.first(where: { $0.1.conforms(to: requested) }) {
                return Selection(provider: provider, identifier: match.0, kind: kind)
            }
        }
        if offered.contains(where: { $0.1 == .url }) {
            return Selection(provider: provider, identifier: UTType.url.identifier, kind: .webURL)
        }
        return nil
    }

    @objc private func saveOrFinish() {
        guard !didFinish, !isSaving else { return }
        if didSave {
            didFinish = true
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            return
        }
        guard let selection else { return }
        isSaving = true
        saveButton.isEnabled = false
        cancelButton.isEnabled = false
        statusLabel.text = "Enregistrement local en cours…"
        spinner.startAnimating()
        let displayName = selection.provider.suggestedName
        let kind = selection.kind
        let identifier = selection.identifier

        if kind == .webURL {
            _ = selection.provider.loadObject(ofClass: NSURL.self) { [weak self] value, error in
                let result = Result {
                    guard let url = value as? URL else { throw error ?? LAMShareInbox.InboxError.invalidItem }
                    try LAMShareInbox.enqueueWebURL(url, displayName: displayName)
                }
                DispatchQueue.main.async { self?.handleSave(result) }
            }
        } else {
            _ = selection.provider.loadFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, error in
                let result = Result {
                    guard let url else { throw error ?? LAMShareInbox.InboxError.invalidItem }
                    // Temporary representation is only valid during this callback.
                    try LAMShareInbox.enqueueAttachment(url, kind: kind,
                                                       preferredExtension: UTType(identifier)?.preferredFilenameExtension,
                                                       displayName: displayName)
                }
                DispatchQueue.main.async { self?.handleSave(result) }
            }
        }
    }

    private func handleSave(_ result: Result<Void, Error>) {
        isSaving = false
        spinner.stopAnimating()
        saveButton.isEnabled = true
        switch result {
        case .success:
            didSave = true
            selection = nil
            detailLabel.text = "Ajouté sur cet iPhone."
            statusLabel.text = "Ouvre Local Agent pour continuer. Rien n’a été analysé ni envoyé."
            saveButton.configuration?.title = "Terminé"
            cancelButton.isHidden = true
        case .failure(let error):
            statusLabel.text = (error as? LAMShareInbox.InboxError)?.errorDescription
                ?? "Impossible d’accéder à ce contenu. Réessaie depuis l’app d’origine."
            cancelButton.isEnabled = true
        }
        UIAccessibility.post(notification: .announcement, argument: statusLabel.text)
    }

    @objc private func cancel() {
        guard !didFinish, !isSaving else { return }
        didFinish = true
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }
}
