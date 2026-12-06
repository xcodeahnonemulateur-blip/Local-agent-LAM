import UIKit
import CoreImage
import CoreMedia

// The iPhone SDK first exposes ScreenCaptureKit in iOS 27. Older SDKs build
// without linking it; an older runtime or simulator has no screen-share UI.
#if compiler(>=6.4) && os(iOS) && canImport(ScreenCaptureKit) && !targetEnvironment(simulator)
import ScreenCaptureKit

@available(iOS 27.0, *)
@MainActor
final class LAMScreenCapture: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    static let shared = LAMScreenCapture()

    enum State: Equatable {
        case choosing, sharing, ended, failed
    }

    private let picker = SCContentSharingPicker.shared
    private let renderer = CIContext()
    private var owner: UUID?
    private var stream: SCStream?
    private var captureReady = false
    private var startTask: Task<Void, Never>?
    private var frame: (image: UIImage, uptime: TimeInterval)?
    private var onState: ((State) -> Void)?

    private override init() {}

    func requestFullDisplay(for session: UUID, onState: @escaping (State) -> Void) {
        guard owner == nil, UIApplication.shared.applicationState == .active else { return }
        owner = session
        self.onState = onState
        onState(.choosing)
        var configuration = SCContentSharingPickerConfiguration()
        configuration.showsMicrophoneControl = false
        configuration.allowsChangingSelectedContent = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        // This system sheet is the only path to a capture filter. No in-app
        // imitation, saved authorization, recording, or network transport.
        picker.present()
    }

    func isSharing(for session: UUID) -> Bool {
        owner == session && captureReady
    }

    func latestFrame(for session: UUID) -> UIImage? {
        guard isSharing(for: session), let frame,
              ProcessInfo.processInfo.systemUptime - frame.uptime <= 5 else { return nil }
        return frame.image
    }

    func stop(for session: UUID) {
        guard owner == session else { return }
        finish(.ended)
    }

    private func finish(_ state: State, stopStream: Bool = true) {
        guard owner != nil else { return }
        owner = nil
        frame = nil
        captureReady = false
        picker.remove(self)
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

    private func accept(_ filter: SCContentFilter, for existing: SCStream?) {
        guard let session = owner else { return }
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
        streaming.minimumFrameInterval = CMTime(value: 1, timescale: 2)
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

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak self] in self?.accept(filter, for: stream) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in
            guard let self, stream == nil, self.stream == nil else { return }
            self.finish(.ended)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in self?.finish(.failed) }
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
            frame = nil
            return
        }
        guard let buffer = sample.imageBuffer else { frame = nil; return }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let image = renderer.createCGImage(ci, from: ci.extent) else { frame = nil; return }
        frame = (UIImage(cgImage: image), now)
    }
}
#endif
