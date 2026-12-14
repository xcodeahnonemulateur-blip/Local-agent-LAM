import UIKit
import SwiftUI
import MessageUI

/// Owns the system shake event for this scene. No movement sensors run in the background.
final class LAMFeedbackWindow: UIWindow {
    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        guard motion == .motionShake,
              UserDefaults.standard.bool(forKey: LAMBugReporter.shakeKey) else {
            super.motionEnded(motion, with: event)
            return
        }
        LAMBugReporter.present(in: self)
    }
}

@MainActor
enum LAMBugReporter {
    nonisolated static let shakeKey = "lam.report.shakeEnabled"

    static func present() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow && $0 is LAMFeedbackWindow }) as? LAMFeedbackWindow else { return }
        present(in: window)
    }

    static func present(in window: LAMFeedbackWindow) {
        guard window.isKeyWindow, window.windowScene?.activationState == .foregroundActive,
              !window.isHidden, let root = window.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController { presenter = next }
        guard !(presenter is LAMBugReportHost),
              !(presenter is MFMailComposeViewController),
              !(presenter is UIActivityViewController),
              !(presenter is UIAlertController),
              !presenter.isBeingPresented, !presenter.isBeingDismissed,
              presenter.viewIfLoaded?.window === window else { return }

        // Only this scene's in-app window, not the keyboard, other apps or a recording.
        // Do not attach an image if a secure input is active or UIKit could not draw it.
        let screenshot = containsSecureEntry(window) ? nil : snapshot(window)
        let sheet = LAMBugReportHost(rootView: LAMBugReportView(screenshot: screenshot))
        // The feedback always belongs to this presenter; repeat shakes must not stack sheets.
        sheet.modalPresentationStyle = .pageSheet
        presenter.present(sheet, animated: true)
    }

    private static func containsSecureEntry(_ view: UIView) -> Bool {
        if let field = view as? UITextField, field.isSecureTextEntry, field.isFirstResponder {
            return true
        }
        return view.subviews.contains { containsSecureEntry($0) }
    }

    private static func snapshot(_ window: UIWindow) -> UIImage? {
        let rect = window.bounds
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.screen.scale, 1400 / max(rect.width, rect.height))
        format.opaque = true
        var valid = false
        let image = UIGraphicsImageRenderer(bounds: rect, format: format).image { _ in
            valid = window.drawHierarchy(in: rect, afterScreenUpdates: false)
        }
        return valid ? image : nil
    }
}

private final class LAMBugReportHost: UIHostingController<LAMBugReportView> {}

private struct LAMBugReportView: View {
    private enum Destination: String, Identifiable {
        case mail, share
        var id: String { rawValue }
    }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(LAMBugReporter.shakeKey) private var shakeEnabled = false
    @State private var screenshot: UIImage?
    @State private var description = ""
    @State private var destination: Destination?

    init(screenshot: UIImage?) { _screenshot = State(initialValue: screenshot) }

    private var supportEmail: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "LAMBugReportEmail") as? String else { return nil }
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else { return nil }
        return address
    }
    private var build: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "LAM \(version) (\(number)) · iOS \(UIDevice.current.systemVersion)"
    }
    private var trimmed: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var reportText: String { "\(trimmed)\n\n\(build)" }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Capture d’écran facultative")) {
                    if let screenshot {
                        Image(uiImage: screenshot)
                            .resizable().scaledToFit().frame(maxHeight: 220)
                            .frame(maxWidth: .infinity).clipped()
                            .accessibilityLabel("Aperçu de la capture d’écran")
                        Button(role: .destructive) { self.screenshot = nil } label: {
                            Label("Retirer la capture", systemImage: "xmark.circle")
                        }
                        .accessibilityIdentifier("lam.report.removeCapture")
                    } else {
                        Text("Aucune capture jointe").foregroundColor(.secondary)
                    }
                    Text("Vérifiez que la capture ne montre rien de privé avant de la partager.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section(header: Text("Décrivez le problème")) {
                    Text("Que faisiez-vous ? Quelles étapes font réapparaître le bug ?")
                        .font(.footnote).foregroundColor(.secondary)
                    TextEditor(text: $description).frame(minHeight: 105)
                        .accessibilityLabel("Description du problème")
                        .accessibilityIdentifier("lam.report.description")
                        .onChange(of: description) { value in
                            if value.count > 5000 { description = String(value.prefix(5000)) }
                        }
                    Text(build).font(.footnote).foregroundColor(.secondary)
                }
                Section {
                    Toggle("Secouer l’iPhone pour signaler", isOn: $shakeEnabled)
                        .accessibilityIdentifier("lam.report.shake")
                    if let supportEmail {
                        Text("Destinataire : \(supportEmail)").font(.footnote).textSelection(.enabled)
                    }
                    if supportEmail != nil && MFMailComposeViewController.canSendMail() {
                        Button("Préparer l’e-mail") { destination = .mail }.disabled(trimmed.isEmpty)
                    }
                    Button("Partager le rapport…") { destination = .share }
                        .disabled(trimmed.isEmpty)
                        .accessibilityIdentifier("lam.report.share")
                    Text("Rien n’est envoyé avant votre action dans Mail ou dans la fenêtre de partage.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Signaler un problème")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
        .sheet(item: $destination) { target in
            if target == .mail, let supportEmail {
                LAMBugReportMail(to: supportEmail, body: reportText, screenshot: screenshot)
            } else {
                LAMBugReportShare(text: reportText, screenshot: screenshot)
            }
        }
    }
}

private struct LAMBugReportMail: UIViewControllerRepresentable {
    let to: String
    let body: String
    let screenshot: UIImage?
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            controller.dismiss(animated: true)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients([to])
        controller.setSubject("LAM · Signalement de bug")
        controller.setMessageBody(body, isHTML: false)
        if let data = screenshot?.jpegData(compressionQuality: 0.82) {
            controller.addAttachmentData(data, mimeType: "image/jpeg", fileName: "capture-lam.jpg")
        }
        return controller
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}
}

private struct LAMBugReportShare: UIViewControllerRepresentable {
    let text: String
    let screenshot: UIImage?
    func makeUIViewController(context: Context) -> UIActivityViewController {
        var items: [Any] = [text]
        if let screenshot { items.append(screenshot) }
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
