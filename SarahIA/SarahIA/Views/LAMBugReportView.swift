import UIKit
import SwiftUI

// MARK: - Double-shake timing (shared by the source-level test)
struct LAMDoubleShake {
    private var first: Double?
    private var lastTrigger: Double?

    mutating func reset() { first = nil; lastTrigger = nil }

    mutating func record(at now: Double) -> Bool {
        if let lastTrigger, now >= lastTrigger, now - lastTrigger < 0.8 { return false }
        if let first {
            let delta = now - first
            if (0.25...2.2).contains(delta) {
                self.first = nil
                lastTrigger = now
                return true
            }
            if delta >= 0 && delta < 0.25 { return false }
        }
        first = now
        return false
    }
}
// MARK: - UIKit shake handling

/// Count only completed iOS shake events in the active app window.
final class LAMFeedbackWindow: UIWindow {
    private var shakes = LAMDoubleShake()

    override func resignKey() {
        shakes.reset()
        super.resignKey()
    }

    override func motionCancelled(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { shakes.reset() }
        super.motionCancelled(motion, with: event)
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        guard motion == .motionShake else {
            super.motionEnded(motion, with: event)
            return
        }
        guard isKeyWindow, windowScene?.activationState == .foregroundActive,
              (UserDefaults.standard.object(forKey: LAMBugReporter.shakeKey) as? Bool ?? true) else {
            shakes.reset()
            super.motionEnded(motion, with: event)
            return
        }
        guard shakes.record(at: ProcessInfo.processInfo.systemUptime) else { return }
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
    @Environment(\.dismiss) private var dismiss
    @AppStorage(LAMBugReporter.shakeKey) private var shakeEnabled = true
    @State private var screenshot: UIImage?
    @State private var description = ""
    @State private var reporterName = ""
    @State private var showShare = false

    init(screenshot: UIImage?) { _screenshot = State(initialValue: screenshot) }

    private var build: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "LAM \(version) (\(number)) · iOS \(UIDevice.current.systemVersion)"
    }
    private var trimmed: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var reportText: String {
        let name = reporterName.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let signature = name.isEmpty ? "" : "\n\nNom : \(name)"
        return "\(trimmed)\(signature)\n\n\(build)"
    }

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
                    TextField("Ton nom (facultatif)", text: $reporterName)
                        .accessibilityIdentifier("lam.report.name")
                        .onChange(of: reporterName) { value in
                            if value.count > 80 { reporterName = String(value.prefix(80)) }
                        }
                    Text(build).font(.footnote).foregroundColor(.secondary)
                }
                Section {
                    Toggle("Secouer deux fois pour signaler", isOn: $shakeEnabled)
                        .accessibilityIdentifier("lam.report.shake")
                    Button("Partager le rapport…") { showShare = true }
                        .disabled(trimmed.isEmpty)
                        .accessibilityIdentifier("lam.report.share")
                    Text("Rien n’est envoyé tant que tu n’as pas choisi de partager le rapport.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Signaler un problème")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showShare) {
            LAMBugReportShare(text: reportText, screenshot: screenshot)
        }
    }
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
