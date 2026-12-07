import UIKit
import CoreImage
import CoreMedia

// The iPhone SDK first exposes ScreenCaptureKit in iOS 27. Older SDKs build
// without linking it; an older runtime or simulator has no screen-share UI.
#if compiler(>=6.4) && os(iOS) && canImport(ScreenCaptureKit) && !targetEnvironment(simulator)
import ScreenCaptureKit
import Vision

@available(iOS 27.0, *)
@MainActor
final class LAMScreenCapture: NSObject, SCStreamDelegate, SCStreamOutput {
    static let shared = LAMScreenCapture()

    enum State: Equatable {
        case choosing, sharing, ended, failed
    }

    private let picker = SCContentSharingPicker.shared
    private let renderer = CIContext()
    private var owner: UUID?
    private var pickerAttempt: LAMScreenPickerAttempt?
    private var stream: SCStream?
    private var captureReady = false
    private var startTask: Task<Void, Never>?
    private var frame: (image: UIImage, uptime: TimeInterval)?
    private var frameEpoch = UUID()
    private var lastRenderUptime: TimeInterval?
    private var onState: ((State) -> Void)?

    private override init() {}

    func requestFullDisplay(for session: UUID, onState: @escaping (State) -> Void) {
        guard owner == nil else { return }
        guard UIApplication.shared.applicationState == .active else { onState(.failed); return }
        let attempt = LAMScreenPickerAttempt(capture: self)
        owner = session
        pickerAttempt = attempt
        self.onState = onState
        onState(.choosing)
        var configuration = SCContentSharingPickerConfiguration()
        configuration.showsMicrophoneControl = false
        picker.defaultConfiguration = configuration
        picker.add(attempt)
        picker.isActive = true
        // This system sheet is the only path to a capture filter. No in-app
        // imitation, saved authorization, recording, or network transport.
        picker.present()
    }

    func isSharing(for session: UUID) -> Bool {
        owner == session && captureReady
    }

    func latestFrame(for session: UUID) -> (image: UIImage, epoch: UUID)? {
        guard isSharing(for: session), let frame,
              ProcessInfo.processInfo.systemUptime - frame.uptime <= 5 else { return nil }
        return (frame.image, frameEpoch)
    }

    func isCurrentFrameEpoch(_ epoch: UUID, for session: UUID) -> Bool {
        isSharing(for: session) && frame != nil && frameEpoch == epoch
    }

    private func clearFrame() {
        frame = nil
        lastRenderUptime = nil
        frameEpoch = UUID()
    }

    func stop(for session: UUID) {
        guard owner == session else { return }
        finish(.ended)
    }

    private func finish(_ state: State, stopStream: Bool = true) {
        guard owner != nil else { return }
        owner = nil
        clearFrame()
        captureReady = false
        let previousAttempt = pickerAttempt
        pickerAttempt = nil
        if let previousAttempt { picker.remove(previousAttempt) }
        picker.isActive = false
        let previous = stream
        stream = nil
        startTask?.cancel()
        startTask = nil
        let callback = onState
        onState = nil
        if let previous, stopStream { Task { try? await previous.stopCapture() } }
        callback?(state)
    }

    fileprivate func accept(_ filter: SCContentFilter, for existing: SCStream?, attempt: UUID) {
        guard pickerAttempt?.token == attempt, let session = owner else { return }
        if let existing {
            // Do not keep a frame from the source that the system replaced.
            guard existing === stream else { return }
            finish(.ended)
            return
        }
        guard stream == nil else { return }

        let streaming = SCStreamConfiguration()
        let rect = filter.contentRect
        let scale = 1_600.0 / max(1, max(rect.width, rect.height))
        streaming.width = max(2, Int(rect.width * scale) / 2 * 2)
        streaming.height = max(2, Int(rect.height * scale) / 2 * 2)
        streaming.capturesAudio = false
        let next = SCStream(filter: filter, configuration: streaming, delegate: self)
        do {
            try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        } catch {
            finish(.failed)
            return
        }
        stream = next
        startTask = Task { [weak self] in
            do {
                try await next.startCapture()
                guard let self, self.owner == session, self.stream === next, !Task.isCancelled else {
                    try? await next.stopCapture()
                    return
                }
                self.captureReady = true
                self.onState?(.sharing)
            } catch {
                guard let self, self.owner == session, self.stream === next else { return }
                self.finish(.failed)
            }
        }
    }

    fileprivate func pickerCancelled(for stream: SCStream?, attempt: UUID) {
        guard pickerAttempt?.token == attempt, stream == nil, self.stream == nil else { return }
        finish(.ended)
    }

    fileprivate func pickerFailed(attempt: UUID) {
        guard pickerAttempt?.token == attempt, stream == nil else { return }
        finish(.failed)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.stream === stream else { return }
            self.finish(.ended, stopStream: false)
        }
    }

    nonisolated func streamDidBecomeInactive(_ stream: SCStream) {
        Task { @MainActor [weak self] in
            guard let self, self.stream === stream else { return }
            self.finish(.ended)
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer,
                            of type: SCStreamOutputType) {
        // This output is registered on DispatchQueue.main; never move framework
        // owned CMSampleBuffer instances across actors or retain a frame queue.
        guard type == .screen else { return }
        MainActor.assumeIsolated { receive(sample, from: stream) }
    }

    private func receive(_ sample: CMSampleBuffer, from stream: SCStream) {
        guard self.stream === stream else { return }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                     as? [[SCStreamFrameInfo: Any]])?.first
        let status = (info?[.status] as? Int).flatMap { SCFrameStatus(rawValue: $0) }
        let now = ProcessInfo.processInfo.systemUptime
        if status == .idle {
            // A documented idle frame confirms that the display did not change.
            if let frame { self.frame = (frame.image, now) }
            return
        }
        guard status == .complete || status == .started else {
            if frame != nil { clearFrame() }
            return
        }
        guard let buffer = sample.imageBuffer else { clearFrame(); return }
        // iOS does not expose a stream frame-rate limit. Throttle conversion,
        // after checking status so hidden or replaced content still clears immediately.
        if let lastRenderUptime, now - lastRenderUptime < 0.5 { return }
        lastRenderUptime = now
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let image = renderer.createCGImage(ci, from: ci.extent) else { clearFrame(); return }
        frame = (UIImage(cgImage: image), now)
    }
}

// A fresh observer carries the identity of this specific system picker attempt.
// Queued callbacks from a stopped attempt may arrive after a new one begins.
@available(iOS 27.0, *)
private final class LAMScreenPickerAttempt: NSObject, SCContentSharingPickerObserver {
    let token = UUID()
    private weak var capture: LAMScreenCapture?

    init(capture: LAMScreenCapture) {
        self.capture = capture
        super.init()
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker,
                              didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak capture, token] in capture?.accept(filter, for: stream, attempt: token) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak capture, token] in capture?.pickerCancelled(for: stream, attempt: token) }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak capture, token] in capture?.pickerFailed(attempt: token) }
    }
}

/// Local, conservative image-only fallback for explicit screen questions.
/// Never recognizes identities, barcodes, or metadata; never exposes raw labels.
@available(iOS 27.0, *)
enum LAMScreenImageSummary {
    private static let queue = DispatchQueue(label: "lam.screen.local-classification", qos: .userInitiated)
    private static let frenchLabels: [String: String] = [
        "cat": "un chat", "dog": "un chien", "bird": "un oiseau",
        "horse": "un cheval", "bicycle": "un vélo", "car": "une voiture",
        "bus": "un bus", "train": "un train", "airplane": "un avion",
        "mountain": "une montagne", "beach": "une plage", "forest": "une forêt",
        "waterfall": "une cascade", "flower": "une fleur", "building": "un bâtiment",
        "guitar": "une guitare", "piano": "un piano", "pizza": "une pizza"
    ]

    static func likelyVisibleObject(in image: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                let request = VNClassifyImageRequest()
                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    let top = request.results?.max { $0.confidence < $1.confidence }
                    guard let top, top.confidence >= 0.85 else {
                        continuation.resume(returning: nil)
                        return
                    }
                    // If the strongest class is unknown, do not substitute a
                    // weaker convenient label or read English identifiers aloud.
                    continuation.resume(returning: frenchLabels[top.identifier])
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
#endif
