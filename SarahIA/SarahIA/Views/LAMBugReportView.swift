import CoreMotion
import UIKit
import SwiftUI

// MARK: - Deliberate shake fixture (Swift without UIKit)
/// One deliberate back-and-forth shake is two opposing impulses in one gesture.
/// Ignore weak motion, isolated bumps, repeated samples and a long continuous shake.
struct LAMSingleShake {
    private struct Impulse {
        let axis: Int
        let sign: Double
        let time: Double
    }

    private var impulse: Impulse?
    private var previousSample: Double?
    private var lastTrigger: Double?
    private var lastStrongMotion: Double?

    mutating func reset() { self = Self() }

    mutating func observe(x: Double, y: Double, z: Double, at time: Double) -> Bool {
        guard x.isFinite, y.isFinite, z.isFinite, time.isFinite else { return false }
        if let previousSample {
            guard time > previousSample else { return false }
            if time - previousSample > 0.30 { impulse = nil }
        }
        previousSample = time

        let vectors = [x, y, z]
        let axis = abs(x) >= abs(y) ? (abs(x) >= abs(z) ? 0 : 2) : (abs(y) >= abs(z) ? 1 : 2)
        let peak = vectors[axis]
        let quietBeforeSample = lastStrongMotion.map { time - $0 >= 0.20 } ?? true
        if abs(peak) > 0.48 { lastStrongMotion = time }
        if let lastTrigger {
            guard time - lastTrigger >= 1.50, quietBeforeSample else { return false }
            self.lastTrigger = nil
        }

        if let current = impulse {
            let duration = time - current.time
            if duration > 0.42 {
                impulse = nil
            } else if duration >= 0.07, vectors[current.axis] * current.sign <= -1.05 {
                impulse = nil
                lastTrigger = time
                return true
            } else {
                return false
            }
        }
        if abs(peak) >= 1.10 {
            impulse = Impulse(axis: axis, sign: peak >= 0 ? 1 : -1, time: time)
        }
        return false
    }
}
// MARK: - Bounded local report draft (Foundation-only fixture)
struct LAMReportDraft: Codable, Equatable {
    static let maxCaptureBytes = 450_000
    static let maxFileBytes = 950_000
    var version = 1
    var name = ""
    var message = ""
    var captures: [Data] = []
    var isArmed = false

    var isEmpty: Bool { name.isEmpty && message.isEmpty && captures.isEmpty && !isArmed }
    var isValid: Bool {
        version == 1 && name.utf8.count <= 512 && message.utf8.count <= 20_000
            && captures.count <= 2 && captures.allSatisfy { !$0.isEmpty && $0.count <= Self.maxCaptureBytes }
            && (!isArmed || captures.count < 2)
    }

    var shouldCaptureOnShake: Bool { isEmpty || isArmed }

    mutating func armCapture() -> Bool {
        guard captures.count < 2, !isArmed else { return false }
        isArmed = true
        return true
    }

    mutating func capture(_ data: Data?, triggeredByShake: Bool) -> Bool {
        guard (isEmpty || (triggeredByShake && isArmed)), captures.count < 2,
              let data, !data.isEmpty, data.count <= Self.maxCaptureBytes else { return false }
        captures.append(data)
        isArmed = false
        return true
    }

    static func bounded(_ value: String, characters: Int, bytes: Int) -> String {
        let prefix = String(value.prefix(characters))
        guard prefix.utf8.count > bytes else { return prefix }
        var utf8 = Array(prefix.utf8.prefix(bytes))
        while !utf8.isEmpty {
            if let valid = String(bytes: utf8, encoding: .utf8) { return valid }
            utf8.removeLast()
        }
        return ""
    }
}

struct LAMReportDraftDisk {
    let directory: URL
    var file: URL { directory.appendingPathComponent("draft-v1.plist", isDirectory: false) }

    func read() throws -> LAMReportDraft {
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= LAMReportDraft.maxFileBytes else { throw CocoaError(.fileReadCorruptFile) }
            let data = try Data(contentsOf: file)
            guard data.count <= LAMReportDraft.maxFileBytes else { throw CocoaError(.fileReadCorruptFile) }
            let value = try PropertyListDecoder().decode(LAMReportDraft.self, from: data)
            guard value.isValid else { throw CocoaError(.fileReadCorruptFile) }
            return value
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return LAMReportDraft()
        }
    }

    func write(_ value: LAMReportDraft) throws {
        guard value.isValid else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(value)
        guard data.count <= LAMReportDraft.maxFileBytes else { throw CocoaError(.fileWriteUnknown) }
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
    }

    func clear() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
    }
}

// MARK: - SwiftUI draft store
@MainActor
private final class LAMReportDraftStore: ObservableObject {
    static let shared = LAMReportDraftStore()
    @Published private(set) var draft = LAMReportDraft()
    @Published private(set) var storageUnavailable = false
    private(set) var didLoad = false

    private var disk: LAMReportDraftDisk? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            .map { LAMReportDraftDisk(directory: $0.appendingPathComponent("LAMLocalBugReport", isDirectory: true)) }
    }

    @discardableResult
    func loadIfNeeded() -> Bool {
        if didLoad { return true }
        do {
            guard let disk else { throw CocoaError(.fileReadUnknown) }
            draft = try disk.read()
            didLoad = true
            storageUnavailable = false
            return true
        } catch {
            storageUnavailable = true
            return false
        }
    }

    @discardableResult
    func change(requireSave: Bool = false, _ update: (inout LAMReportDraft) -> Void) -> Bool {
        guard loadIfNeeded() else { return false }
        var next = draft
        update(&next)
        guard next != draft || storageUnavailable else { return true }
        do {
            guard let disk else { throw CocoaError(.fileWriteUnknown) }
            if next.isEmpty { try disk.clear() } else { try disk.write(next) }
            draft = next
            storageUnavailable = false
            return true
        } catch {
            // Keep entered text and previews in memory if a write fails, but never arm an
            // additional screen capture unless the arm state was saved successfully.
            if !requireSave { draft = next }
            storageUnavailable = true
            return false
        }
    }

    func clear() {
        do {
            guard let disk else { throw CocoaError(.fileWriteUnknown) }
            try disk.clear()
            draft = LAMReportDraft()
            didLoad = true
            storageUnavailable = false
        } catch {
            storageUnavailable = true
        }
    }
}

// MARK: - Foreground-only Core Motion listener

final class LAMFeedbackWindow: UIWindow {
    private let motion = CMMotionManager()
    private var poll: Timer?
    private var shake = LAMSingleShake()
    private var armedNotice: UIView?

    override func becomeKey() {
        super.becomeKey()
        startReportMotion()
    }

    override func resignKey() {
        stopReportMotion()
        super.resignKey()
    }

    func startReportMotion() {
        guard isKeyWindow, windowScene?.activationState == .foregroundActive else { return }
        syncArmedNotice()
        guard poll == nil, motion.isDeviceMotionAvailable else { return }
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
        shake.reset()
    }

    @objc private func sampleReportMotion(_ timer: Timer) {
        guard timer === poll else { return }
        guard isKeyWindow, windowScene?.activationState == .foregroundActive else {
            stopReportMotion()
            return
        }
        guard let sample = motion.deviceMotion else { return }
        let acceleration = sample.userAcceleration // Gravity is excluded; nothing is stored.
        if shake.observe(x: acceleration.x, y: acceleration.y, z: acceleration.z, at: sample.timestamp) {
            LAMBugReporter.present(in: self, triggeredByShake: true)
        }
    }

    func syncArmedNotice() {
        let store = LAMReportDraftStore.shared
        guard store.loadIfNeeded(), store.draft.isArmed else {
            armedNotice?.removeFromSuperview()
            armedNotice = nil
            return
        }
        guard armedNotice == nil else { return }
        let title = UILabel()
        title.text = "Secoue pour prendre la capture"
        title.textColor = .white
        title.numberOfLines = 0
        title.font = .preferredFont(forTextStyle: .footnote)
        title.adjustsFontForContentSizeCategory = true

        let cancel = UIButton(type: .system)
        cancel.setTitle("Annuler", for: .normal)
        cancel.tintColor = UIColor(red: 223.0 / 255, green: 188.0 / 255, blue: 1, alpha: 1)
        cancel.accessibilityIdentifier = "lam.report.cancelArmedCapture"
        cancel.addTarget(self, action: #selector(cancelArmedCapture), for: .touchUpInside)
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        cancel.setContentHuggingPriority(.required, for: .horizontal)

        let notice = UIStackView(arrangedSubviews: [title, cancel])
        notice.axis = .horizontal
        notice.alignment = .center
        notice.spacing = 12
        notice.backgroundColor = UIColor(red: 39.0 / 255, green: 34.0 / 255, blue: 51.0 / 255, alpha: 1)
        notice.layer.cornerRadius = 14
        notice.isLayoutMarginsRelativeArrangement = true
        notice.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 12)
        notice.translatesAutoresizingMaskIntoConstraints = false
        addSubview(notice)
        let guide = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            notice.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            notice.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -12),
            notice.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 12),
            notice.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -12)
        ])
        armedNotice = notice
    }

    func withoutReportNotice<T>(_ action: () -> T) -> T {
        let notice = armedNotice
        notice?.isHidden = true
        defer { notice?.isHidden = false }
        return action()
    }

    @objc private func cancelArmedCapture() {
        _ = LAMReportDraftStore.shared.change { $0.isArmed = false }
        syncArmedNotice()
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

    static func present(in window: LAMFeedbackWindow, triggeredByShake: Bool = false) {
        guard window.isKeyWindow, window.windowScene?.activationState == .foregroundActive,
              !window.isHidden, let root = window.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController { presenter = next }
        guard !(presenter is LAMBugReportHost),
              !(presenter is UIAlertController),
              !presenter.isBeingPresented, !presenter.isBeingDismissed,
              presenter.viewIfLoaded?.window === window else { return }

        let store = LAMReportDraftStore.shared
        var captureUnavailable = false
        if store.loadIfNeeded(),
           (triggeredByShake ? store.draft.shouldCaptureOnShake : store.draft.isEmpty) {
            // Screenshot of this app window only, without the armed notice or secure input.
            let screenshot = containsSecureEntry(window) ? nil : window.withoutReportNotice { snapshot(window) }
            let data = screenshot.flatMap(encodeCapture)
            captureUnavailable = data == nil
            _ = store.change { _ = $0.capture(data, triggeredByShake: triggeredByShake) }
        }
        window.syncArmedNotice()
        let sheet = LAMBugReportHost(rootView: LAMBugReportView(
            store: store, captureUnavailable: captureUnavailable,
            onDraftChange: { [weak window] in window?.syncArmedNotice() }
        ))
        // The feedback always belongs to this presenter; repeat shakes must not stack sheets.
        sheet.modalPresentationStyle = .pageSheet
        presenter.present(sheet, animated: true)
    }

    private static func encodeCapture(_ image: UIImage) -> Data? {
        let qualities: [CGFloat] = [0.76, 0.58, 0.40, 0.25]
        for quality in qualities {
            if let data = image.jpegData(compressionQuality: quality), data.count <= LAMReportDraft.maxCaptureBytes {
                return data
            }
        }
        return nil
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
    @ObservedObject var store: LAMReportDraftStore
    let captureUnavailable: Bool
    let onDraftChange: () -> Void
    @State private var showLocalOnlyNotice = false
    @State private var showClearConfirm = false

    private let sheetColor = Color(red: 39.0 / 255, green: 34.0 / 255, blue: 51.0 / 255)
    private let fieldColor = Color(red: 22.0 / 255, green: 19.0 / 255, blue: 29.0 / 255)
    private let accentColor = Color(red: 223.0 / 255, green: 188.0 / 255, blue: 1)
    private var hasMessage: Bool { !store.draft.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var name: Binding<String> {
        Binding(get: { store.draft.name }, set: { value in
            _ = store.change { $0.name = LAMReportDraft.bounded(value, characters: 80, bytes: 512) }
        })
    }

    private var message: Binding<String> {
        Binding(get: { store.draft.message }, set: { value in
            _ = store.change { $0.message = LAMReportDraft.bounded(value, characters: 5000, bytes: 20_000) }
        })
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if store.storageUnavailable {
                        Label("Sauvegarde locale indisponible sur cet appareil pour le moment.", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundColor(accentColor)
                    }
                    if store.didLoad {
                        captureSection
                        fields
                        sendSection
                    }
                    if !store.draft.isEmpty || !store.didLoad {
                        Button(role: .destructive) { showClearConfirm = true } label: {
                            Label("Effacer le brouillon", systemImage: "trash")
                        }
                        .font(.footnote)
                        .accessibilityIdentifier("lam.report.clearDraft")
                    }
                }
                .padding(18)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(sheetColor.ignoresSafeArea())
            .navigationTitle("Signaler un problème")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        .tint(accentColor)
        .alert("Rapport non envoyé", isPresented: $showLocalOnlyNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Aucun destinataire n’est connecté. Ton brouillon reste sur cet iPhone.")
        }
        .confirmationDialog("Effacer le brouillon ?", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Effacer le brouillon", role: .destructive) {
                store.clear()
                onDraftChange()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le texte et les captures seront supprimés de cet iPhone.")
        }
    }

    private var captureSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Captures facultatives (\(store.draft.captures.count)/2)")
                .font(.subheadline.weight(.semibold))
            if store.draft.captures.isEmpty {
                Text("Aucune capture jointe").font(.footnote).foregroundColor(.secondary)
            }
            ForEach(store.draft.captures.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 5) {
                    if let image = UIImage(data: store.draft.captures[index]) {
                        Image(uiImage: image)
                            .resizable().scaledToFit().frame(maxHeight: 180)
                            .frame(maxWidth: .infinity).clipped()
                            .accessibilityLabel("Aperçu de la capture \(index + 1)")
                    }
                    Button(role: .destructive) {
                        _ = store.change {
                            if $0.captures.indices.contains(index) { $0.captures.remove(at: index) }
                        }
                    } label: {
                        Label("Retirer la capture \(index + 1)", systemImage: "xmark.circle")
                            .font(.footnote)
                    }
                    .accessibilityIdentifier("lam.report.removeCapture.\(index + 1)")
                }
                .padding(8)
                .background(fieldColor, in: RoundedRectangle(cornerRadius: 10))
            }
            if captureUnavailable {
                Text("Capture indisponible ou écran protégé. Tu peux conserver le texte seul.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            if store.draft.isArmed {
                Text("Prêt pour la prochaine capture. Reviens à l’écran voulu, puis secoue l’iPhone.")
                    .font(.footnote).foregroundColor(accentColor)
                Button("Annuler la capture") {
                    _ = store.change { $0.isArmed = false }
                    onDraftChange()
                }
                .accessibilityIdentifier("lam.report.cancelCapture")
            } else if store.draft.captures.count < 2 {
                Button {
                    if store.change(requireSave: true, { _ = $0.armCapture() }) {
                        onDraftChange()
                        dismiss()
                    }
                } label: {
                    Label(store.draft.captures.isEmpty ? "Ajouter une capture" : "Ajouter une 2ᵉ capture",
                          systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityIdentifier("lam.report.armCapture")
            }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Comment tu t’appelles ?")
                .font(.caption).foregroundColor(accentColor)
            TextField("Ton nom (facultatif)", text: name)
                .textFieldStyle(.plain)
                .padding(10)
                .background(fieldColor, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("Comment tu t’appelles ?")
                .accessibilityHint("Facultatif")
                .accessibilityIdentifier("lam.report.name")
            Text("C’est quoi le problème ?")
                .font(.caption).foregroundColor(accentColor)
            editor
                .frame(height: 62)
                .padding(6)
                .background(fieldColor, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("C’est quoi le problème ?")
                .accessibilityIdentifier("lam.report.description")
        }
    }

    @ViewBuilder private var editor: some View {
        if #available(iOS 16.0, *) {
            TextEditor(text: message).scrollContentBackground(.hidden)
        } else {
            TextEditor(text: message)
        }
    }

    private var sendSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button { showLocalOnlyNotice = true } label: {
                Text("Envoyer").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(fieldColor)
                    .background(accentColor.opacity(hasMessage ? 1 : 0.55), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(!hasMessage)
            .accessibilityIdentifier("lam.report.send")
            Text("Brouillon local. Aucun destinataire n’est connecté.")
                .font(.footnote).foregroundColor(.secondary)
        }
    }
}
