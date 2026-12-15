import CoreMotion
import UIKit
import SwiftUI

// MARK: - Double-shake fixture (Swift without UIKit)
/// A shake is a pair of opposed impulses, not two sensor samples. The second
/// shake must be separated by a brief quiet period to avoid counting one long shake twice.
struct LAMDoubleShake {
    private struct Impulse {
        let axis: Int
        let sign: Double
        let time: Double
    }

    private var impulse: Impulse?
    private var lastMotionTime: Double?
    private var firstShake: Double?
    private var secondAllowed = false
    private var previousSample: Double?
    private var lastTrigger: Double?

    mutating func reset() { self = Self() }

    mutating func observe(x: Double, y: Double, z: Double, at time: Double) -> Bool {
        guard x.isFinite, y.isFinite, z.isFinite, time.isFinite else { return false }
        if let previousSample {
            if time <= previousSample { return false } // Repeated Core Motion reading.
            if time - previousSample > 0.30 {
                impulse = nil
                lastMotionTime = nil
                firstShake = nil
                secondAllowed = false
            }
        }
        previousSample = time
        if let lastTrigger, time - lastTrigger < 2.0 { return false }
        if let firstShake, time - firstShake > 2.20 {
            self.firstShake = nil
            impulse = nil
            secondAllowed = false
        }

        let vectors = [x, y, z]
        let axis = abs(x) >= abs(y) ? (abs(x) >= abs(z) ? 0 : 2) : (abs(y) >= abs(z) ? 1 : 2)
        let peak = vectors[axis]
        if abs(peak) <= 0.38, let lastMotionTime, time - lastMotionTime >= 0.12 {
            if firstShake != nil { secondAllowed = true }
        }
        if abs(peak) > 0.38 { lastMotionTime = time }
        if firstShake != nil, !secondAllowed { return false }
        if let current = impulse {
            let duration = time - current.time
            if duration > 0.42 {
                impulse = nil
            } else if duration >= 0.07, vectors[current.axis] * current.sign <= -0.90 {
                impulse = nil
                if let firstShake {
                    guard time - firstShake >= 0.24 else { return false }
                    self.firstShake = nil
                    secondAllowed = false
                    lastTrigger = time
                    return true
                }
                firstShake = time
                secondAllowed = false
                return false
            } else {
                return false
            }
        }
        if abs(peak) >= 0.90 { impulse = Impulse(axis: axis, sign: peak >= 0 ? 1 : -1, time: time) }
        return false
    }
}
// MARK: - Foreground-only Core Motion listener

final class LAMFeedbackWindow: UIWindow {
    private let motion = CMMotionManager()
    private var poll: Timer?
    private var shakes = LAMDoubleShake()

    override func becomeKey() {
        super.becomeKey()
        startReportMotion()
    }

    override func resignKey() {
        stopReportMotion()
        super.resignKey()
    }

    func startReportMotion() {
        guard isKeyWindow, windowScene?.activationState == .foregroundActive,
              poll == nil, motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates()
        let timer = Timer(timeInterval: 1.0 / 30.0, target: self,
                          selector: #selector(sampleReportMotion(_:)), userInfo: nil, repeats: true)
        poll = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stopReportMotion() {
        poll?.invalidate()
        poll = nil
        motion.stopDeviceMotionUpdates()
        shakes.reset()
    }

    @objc private func sampleReportMotion(_ timer: Timer) {
        guard timer === poll else { return }
        guard isKeyWindow, windowScene?.activationState == .foregroundActive else {
            stopReportMotion()
            return
        }
        guard let sample = motion.deviceMotion else { return }
        let acceleration = sample.userAcceleration // Gravity is excluded; nothing is stored.
        if shakes.observe(x: acceleration.x, y: acceleration.y, z: acceleration.z, at: sample.timestamp) {
            LAMBugReporter.present(in: self)
        }
    }
}

@MainActor
enum LAMBugReporter {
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
