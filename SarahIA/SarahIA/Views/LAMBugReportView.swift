import CoreMotion
import UIKit
import SwiftUI
#if DEBUG && LAM_BUG_RELAY_PILOT
import CryptoKit
import Darwin
import Security
#endif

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
struct LAMReportTextDelivery: Codable, Equatable {
    var id: String
    var deviceID: String
    var body: Data
    var confirmed = false

    static func canonical(timestamp: String, device: String, id: String, digest: String) -> Data {
        Data(["LAM-REPORT/1", "POST", "/v1/reports", timestamp, device, id, digest]
            .joined(separator: "\n").utf8)
    }

    var isValid: Bool {
        id.range(of: #"\A[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}\z"#,
                 options: .regularExpression) != nil
            && deviceID.range(of: #"\A[a-f0-9]{32}\z"#, options: .regularExpression) != nil
            && !body.isEmpty && body.count <= 12_000
    }
}

enum LAMReportRelayVerdict: Equatable {
    case confirmed, unconfirmed, quota, refused

    static func classify(httpStatus: Int, status: String?) -> Self {
        if httpStatus == 200 && status == "sent" { return .confirmed }
        if httpStatus == 429 { return .quota }
        if (400...499).contains(httpStatus) { return .refused }
        // Every other response, including 202/503 or malformed 200, is unconfirmed.
        return .unconfirmed
    }
}

struct LAMReportDraft: Codable, Equatable {
    static let maxCaptureBytes = 450_000
    static let maxFileBytes = 950_000
    var version = 1
    var name = ""
    var message = ""
    var captures: [Data] = []
    var isArmed = false
    var delivery: LAMReportTextDelivery?

    var isEmpty: Bool { name.isEmpty && message.isEmpty && captures.isEmpty && !isArmed && delivery == nil }
    var isValid: Bool {
        version == 1 && name.utf8.count <= 512 && message.utf8.count <= 20_000
            && captures.count <= 2 && captures.allSatisfy { !$0.isEmpty && $0.count <= Self.maxCaptureBytes }
            && (!isArmed || captures.count < 2)
            && (delivery?.isValid ?? true)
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

#if DEBUG && LAM_BUG_RELAY_PILOT
// Local developer builds opt in explicitly via this compiler flag. No project/CI setting enables it.
private enum LAMRelayPilotError: Error {
    case invalidInvite, invalidReport, invalidResponse, enrollmentRequired, wrongDevice, localStorage
}

private final class LAMRelayNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum LAMRelayPilot {
    private static let host = "https://lam-bug-relay.yoelcohen069.workers.dev"
    private enum Endpoint: String { case enroll = "/v1/enroll", reports = "/v1/reports" }
    private static let service = "com.localagentllm.lam-report-pilot"
    private static let account = "installation-signing-v1"

    struct Credential: Codable {
        let deviceID: String
        let expiresAt: Int
        let isEnclave: Bool
        let privateKeyRepresentation: Data

        var valid: Bool {
            deviceID.range(of: #"\A[a-f0-9]{32}\z"#, options: .regularExpression) != nil
                && expiresAt > LAMRelayPilot.now
        }

        fileprivate func signature(for payload: Data) throws -> Data {
            if isEnclave {
                let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: privateKeyRepresentation)
                return try key.signature(for: payload).rawRepresentation
            }
            let key = try P256.Signing.PrivateKey(rawRepresentation: privateKeyRepresentation)
            return try key.signature(for: payload).rawRepresentation
        }
    }

    private struct Enrollment: Encodable { let key: String }
    private struct RelayResponse: Decodable {
        let status: String
        let device_id: String?
        let expires_at: Int?
    }
    private struct ReportBody: Encodable {
        let description: String
        let reporter_name: String?
        let build: String
        let model: String
        let sent_by_user = true
    }

    private static var now: Int { Int(Date().timeIntervalSince1970) }

    private static func identityQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }

    static func credential() throws -> Credential? {
        var query = identityQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let bytes = item as? Data,
              let credential = try? PropertyListDecoder().decode(Credential.self, from: bytes)
        else { throw LAMRelayPilotError.localStorage }
        return credential.valid ? credential : nil
    }

    private static func save(_ credential: Credential) throws {
        let value = try PropertyListEncoder().encode(credential)
        let query = identityQuery()
        let attributes: [String: Any] = [kSecValueData as String: value,
                                        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound,
              SecItemAdd(query.merging(attributes) { _, rhs in rhs } as CFDictionary, nil) == errSecSuccess
        else { throw LAMRelayPilotError.localStorage }
    }

    static func validInvite(_ candidate: String) -> Bool {
        candidate.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil
    }

    static func enroll(_ invite: String) async throws -> Credential {
        guard validInvite(invite) else { throw LAMRelayPilotError.invalidInvite }
        let publicKey: Data
        let privateKey: Data
        let isEnclave = SecureEnclave.isAvailable
        if isEnclave {
            let key = try SecureEnclave.P256.Signing.PrivateKey()
            publicKey = key.publicKey.x963Representation
            privateKey = key.dataRepresentation
        } else {
            let key = P256.Signing.PrivateKey()
            publicKey = key.publicKey.x963Representation
            privateKey = key.rawRepresentation
        }
        guard publicKey.count == 65, publicKey.first == 0x04 else { throw LAMRelayPilotError.invalidResponse }
        let body = try JSONEncoder().encode(Enrollment(key: publicKey.base64EncodedString()))
        let (http, response) = try await request(.enroll, body: body,
                                                headers: ["Authorization": "LAM-Invite " + invite])
        guard http == 201, response?.status == "enrolled", let id = response?.device_id,
              let expires = response?.expires_at, expires <= now + 7 * 86400 + 120
        else { throw LAMRelayPilotError.enrollmentRequired }
        let entry = Credential(deviceID: id, expiresAt: expires, isEnclave: isEnclave,
                               privateKeyRepresentation: privateKey)
        guard entry.valid else { throw LAMRelayPilotError.invalidResponse }
        try save(entry)
        return entry
    }

    private static func checkedText(_ input: String, limit: Int, required: Bool) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = trimmed.unicodeScalars.contains {
            (0x00...0x08).contains($0.value) || $0.value == 0x0B || $0.value == 0x0C
                || (0x0E...0x1F).contains($0.value) || $0.value == 0x7F
                || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)
        }
        guard (!required || !trimmed.isEmpty), trimmed.utf16.count <= limit, !forbidden
        else { throw LAMRelayPilotError.invalidReport }
        return trimmed
    }

    private static func hardwareModel() -> String {
        #if targetEnvironment(simulator)
        let identifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        #else
        var hardware = utsname()
        guard uname(&hardware) == 0 else { return "Unknown" }
        let identifier = withUnsafeBytes(of: hardware.machine) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        #endif
        if identifier.range(of: #"\A(?:iPhone|iPad|iPod)[0-9]+,[0-9]+\z"#, options: .regularExpression) != nil {
            return identifier
        }
        return "Unknown"
    }

    static func validateAndEncode(_ draft: LAMReportDraft) throws -> Data {
        let text = try checkedText(draft.message, limit: 1500, required: true)
        let name = try checkedText(draft.name, limit: 80, required: false)
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let build = "\(short) (\(number))"
        guard !short.isEmpty, !number.isEmpty, build.utf16.count <= 40,
              build.range(of: #"\A[A-Za-z0-9(). _-]+\z"#, options: .regularExpression) != nil
        else { throw LAMRelayPilotError.invalidReport }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // This payload contains no capture keys, image bytes, declared origin, or installer identifier.
        return try encoder.encode(ReportBody(description: text, reporter_name: name.isEmpty ? nil : name,
                                             build: build, model: hardwareModel()))
    }

    static func send(_ delivery: LAMReportTextDelivery, with credential: Credential) async throws -> LAMReportRelayVerdict {
        guard delivery.isValid, !delivery.confirmed, credential.valid, delivery.deviceID == credential.deviceID
        else { throw LAMRelayPilotError.wrongDevice }
        let timestamp = String(now)
        guard timestamp.utf8.count == 10 else { throw LAMRelayPilotError.invalidReport }
        let digest = SHA256.hash(data: delivery.body).map { String(format: "%02x", $0) }.joined()
        let canonical = LAMReportTextDelivery.canonical(timestamp: timestamp, device: credential.deviceID,
                                                        id: delivery.id, digest: digest)
        let signature = try credential.signature(for: canonical)
        guard signature.count == 64 else { throw LAMRelayPilotError.invalidReport }
        let (code, response) = try await request(.reports, body: delivery.body, headers: [
            "X-LAM-Device": credential.deviceID,
            "X-LAM-Time": timestamp,
            "Idempotency-Key": delivery.id,
            "X-LAM-SHA256": digest,
            "X-LAM-Signature": signature.base64EncodedString()
        ])
        return LAMReportRelayVerdict.classify(httpStatus: code, status: response?.status)
    }

    private static func request(_ endpoint: Endpoint, body: Data,
                                headers: [String: String]) async throws -> (Int, RelayResponse?) {
        guard let url = URL(string: host + endpoint.rawValue) else { throw LAMRelayPilotError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: LAMRelayNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw LAMRelayPilotError.invalidResponse }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < 4096 else { throw LAMRelayPilotError.invalidResponse }
            bytes.append(byte)
        }
        return (http.statusCode, try? JSONDecoder().decode(RelayResponse.self, from: bytes))
    }
}
#endif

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
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var store: LAMReportDraftStore
    let captureUnavailable: Bool
    let onDraftChange: () -> Void
    @State private var showLocalOnlyNotice = false
    @State private var showClearConfirm = false
    #if DEBUG && LAM_BUG_RELAY_PILOT
    @State private var showPilotConsent = false
    @State private var pilotNeedsInvite = false
    @State private var pilotInvite = ""
    @State private var pilotStatus: String?
    @State private var pilotTask: Task<Void, Never>?
    private var pilotBusy: Bool { pilotTask != nil }
    #else
    private var pilotBusy: Bool { false }
    #endif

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
                        captureSection.disabled(pilotBusy)
                        fields.disabled(pilotBusy || store.draft.delivery != nil)
                        sendSection
                    }
                    if !store.draft.isEmpty || !store.didLoad {
                        Button(role: .destructive) { showClearConfirm = true } label: {
                            Label("Effacer le brouillon", systemImage: "trash")
                        }
                        .font(.footnote)
                        .disabled(pilotBusy)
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
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Fermer") { dismiss() }.disabled(pilotBusy)
            } }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(pilotBusy)
        .preferredColorScheme(.dark)
        #if DEBUG && LAM_BUG_RELAY_PILOT
        .onAppear { pilotNeedsInvite = (try? LAMRelayPilot.credential()) == nil }
        .onChange(of: scenePhase) { phase in
            if phase == .background { pilotInvite = ""; pilotTask?.cancel() }
        }
        .confirmationDialog("Envoyer le texte seul dans #bugs-lam ?", isPresented: $showPilotConsent,
                            titleVisibility: .visible) {
            Button("Confirmer l’envoi du texte seul") { beginPilotSend() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le canal privé recevra la description, le nom si tu l’as saisi, la version de l’app et le modèle d’appareil. Aucune capture ne quitte cet iPhone.")
        }
        #endif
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
            if let delivery = store.draft.delivery, delivery.confirmed {
                Text("Texte envoyé dans #bugs-lam. Tes captures restent sur cet iPhone.")
                    .font(.subheadline.weight(.semibold))
            } else {
                #if DEBUG && LAM_BUG_RELAY_PILOT
                pilotSendControls
                #else
                Button { showLocalOnlyNotice = true } label: { sendLabel("Envoyer") }
                    .buttonStyle(.plain)
                    .disabled(!hasMessage || store.draft.delivery != nil)
                    .accessibilityIdentifier("lam.report.send")
                Text("Brouillon local. Aucun destinataire n’est connecté.")
                    .font(.footnote).foregroundColor(.secondary)
                #endif
            }
        }
    }

    private func sendLabel(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundColor(fieldColor)
            .background(accentColor.opacity(hasMessage ? 1 : 0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    #if DEBUG && LAM_BUG_RELAY_PILOT
    private var pilotSendControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            if pilotNeedsInvite && store.draft.delivery == nil {
                SecureField("Code d’invitation (premier envoi)", text: $pilotInvite)
                    .textContentType(.oneTimeCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(10)
                    .background(fieldColor, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("lam.report.pilot.invite")
                    .disabled(pilotBusy)
            }
            if store.draft.delivery != nil {
                Text("Envoi non confirmé. Tu peux re-tenter exactement le même rapport, sans le modifier.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Button { showPilotConsent = true } label: { sendLabel("Envoyer le texte seul") }
                .buttonStyle(.plain)
                .disabled(pilotBusy || !hasMessage || store.storageUnavailable ||
                          (pilotNeedsInvite && (store.draft.delivery != nil ||
                                                !LAMRelayPilot.validInvite(pilotInvite.trimmingCharacters(in: .whitespacesAndNewlines)))))
                .accessibilityIdentifier("lam.report.pilot.sendTextOnly")
            Text("Pilote privé. Aucune capture n’est envoyée.")
                .font(.footnote).foregroundColor(.secondary)
            if let pilotStatus { Text(pilotStatus).font(.footnote).foregroundColor(accentColor) }
        }
    }

    @MainActor
    private func beginPilotSend() {
        guard pilotTask == nil, !store.storageUnavailable, store.didLoad, hasMessage,
              UIApplication.shared.applicationState == .active else { return }
        let draft = store.draft
        guard draft.delivery?.confirmed != true else { return }
        let enteredInvite = pilotInvite.trimmingCharacters(in: .whitespacesAndNewlines)
        pilotInvite = ""
        pilotStatus = "Vérification du pilote…"
        pilotTask = Task { @MainActor in
            defer { pilotTask = nil }
            var attemptedReport = false
            do {
                // Validate new text before an invitation is consumed. For retries, do not re-encode.
                let newBody: Data?
                if draft.delivery == nil {
                    newBody = try LAMRelayPilot.validateAndEncode(draft)
                } else {
                    newBody = nil
                }
                let credential: LAMRelayPilot.Credential
                if let existing = try LAMRelayPilot.credential() {
                    credential = existing
                } else {
                    guard draft.delivery == nil else { throw LAMRelayPilotError.wrongDevice }
                    do {
                        credential = try await LAMRelayPilot.enroll(enteredInvite)
                    } catch {
                        // A lost response may have consumed the one-time invitation.
                        throw LAMRelayPilotError.enrollmentRequired
                    }
                    pilotNeedsInvite = false
                }
                try Task.checkCancellation()
                guard UIApplication.shared.applicationState == .active else { throw CancellationError() }

                let delivery: LAMReportTextDelivery
                if let saved = draft.delivery {
                    guard saved.deviceID == credential.deviceID else { throw LAMRelayPilotError.wrongDevice }
                    delivery = saved
                } else {
                    guard let newBody, store.draft == draft else { throw LAMRelayPilotError.localStorage }
                    delivery = LAMReportTextDelivery(id: UUID().uuidString.lowercased(),
                                                     deviceID: credential.deviceID, body: newBody)
                    // The ID, exact body and enrollment are persisted before the report can leave the phone.
                    guard store.change(requireSave: true, { $0.delivery = delivery })
                    else { throw LAMRelayPilotError.localStorage }
                }

                attemptedReport = true
                pilotStatus = "Envoi du texte seul…"
                switch try await LAMRelayPilot.send(delivery, with: credential) {
                case .confirmed:
                    guard store.draft.delivery?.id == delivery.id else { return }
                    // Keep the text and all local captures. Only an explicit Clear removes them.
                    _ = store.change { $0.delivery?.confirmed = true }
                    pilotStatus = nil
                case .unconfirmed:
                    pilotStatus = "Envoi non confirmé. Le rapport est conservé sur cet iPhone."
                case .quota:
                    pilotStatus = "Limite du pilote atteinte. Le rapport reste sur cet iPhone."
                case .refused:
                    pilotStatus = "Le relais a refusé le rapport. Rien n’est marqué comme envoyé."
                }
            } catch LAMRelayPilotError.invalidReport {
                pilotStatus = "Vérifie le nom et le message : 80 caractères UTF‑16 pour le nom, 1 500 pour le message."
            } catch LAMRelayPilotError.wrongDevice {
                pilotStatus = "Impossible de reprendre cet envoi avec une autre installation. Vérifie son état avec le responsable du pilote."
            } catch LAMRelayPilotError.enrollmentRequired {
                pilotStatus = "Inscription non confirmée. Pour ce pilote, demande une nouvelle invitation privée."
                pilotNeedsInvite = true
            } catch {
                pilotStatus = attemptedReport ? "Envoi non confirmé. Le rapport reste sur cet iPhone."
                                              : "L’envoi n’a pas démarré. Le brouillon reste sur cet iPhone."
            }
        }
    }
    #endif
}
