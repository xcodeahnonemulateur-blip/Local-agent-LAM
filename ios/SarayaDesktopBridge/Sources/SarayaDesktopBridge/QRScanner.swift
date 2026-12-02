import SwiftUI
import AVFoundation
import CoreVideo
import UIKit
import Vision
import ImageIO
import CoreImage

enum SarayaScanResult: Sendable {
    case apple(Data)
    case orbital(OrbitCodePayload)
    case legacyQR(String)
}

/// Decode actual QR pixels independently of AVCapture's metadata detector.
/// Both readers accept only an unexpired, structurally valid Saraya invitation.
enum SarayaQRPixelDecoder {
    private static func valid(_ texts: [String], now: Date) -> String? {
        validInvitation(in: texts, now: now)
    }
    static func decode(_ handler: VNImageRequestHandler, now: Date = Date()) -> String? {
        return autoreleasepool { () -> String? in
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            // Keep the same CPU path on iOS 16.2 devices and VM-based simulators.
            // The camera throttles this fallback to two requests per second.
            request.usesCPUOnly = true
            do { try handler.perform([request]) } catch { return nil }
            return valid(request.results?.compactMap(\.payloadStringValue) ?? [], now: now)
        }
    }

    static func decode(_ image: CGImage, now: Date = Date()) -> String? {
        let ciImage = CIImage(cgImage: image)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let texts = detector?.features(in: ciImage).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
        return valid(texts, now: now)
    }

    static func decode(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, now: Date = Date()) -> String? {
        let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let texts = detector?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
        return valid(texts, now: now)
    }

    static func validInvitation(in texts: [String], now: Date = Date()) -> String? {
        texts.first { text in
            text.utf8.count <= 8192 && (try? PairingInvitation.parse(text, now: now)) != nil
        }
    }
}

/// The custom orbital pattern is decoded from real camera pixels. Standard QR
/// metadata remains a secondary reader for the explicitly selected desktop fallback.
struct QRScanner: UIViewControllerRepresentable {
    let completion: (Result<SarayaScanResult, Error>) -> Void
    func makeUIViewController(context: Context) -> ScannerController { ScannerController(completion: completion) }
    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}
}

private final class QRCaptureEngine: NSObject, AVCaptureMetadataOutputObjectsDelegate,
                                     AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fr.saraya.optical.session", qos: .userInitiated)
    private let decodeQueue = DispatchQueue(label: "fr.saraya.optical.decode", qos: .userInitiated)
    private let completion: @Sendable (Result<SarayaScanResult, Error>) -> Void
    private let stateLock = NSLock()
    private var stopRequested = false
    private var stopped: Bool { stateLock.lock(); defer { stateLock.unlock() }; return stopRequested }
    private var scanned = false // Accessed only by decodeQueue.
    private var lastDecode: Double = -.infinity
    private var lastQRDecode: Double = -.infinity

    init(completion: @escaping @Sendable (Result<SarayaScanResult, Error>) -> Void) {
        self.completion = completion; super.init()
    }
    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] authorized in
            guard let self else { return }
            guard authorized else {
                self.completion(.failure(SarayaBridgeError.server("Autorisez la caméra dans Réglages iOS pour scanner le code Saraya."))); return
            }
            self.queue.async { [weak self] in self?.configure() }
        }
    }
    func stop() {
        stateLock.lock(); stopRequested = true; stateLock.unlock()
        queue.async { [weak self] in self?.session.stopRunning() }
    }

    private func configure() {
        guard !stopped else { return }
        do {
            guard let device = AVCaptureDevice.default(for: .video) else {
                throw SarayaBridgeError.server("Aucune caméra disponible. Scannez avec un iPhone physique ou collez l’invitation de secours.")
            }
            let input = try AVCaptureDeviceInput(device: device)
            let video = AVCaptureVideoDataOutput()
            video.alwaysDiscardsLateVideoFrames = true
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            video.setSampleBufferDelegate(self, queue: decodeQueue)
            let metadata = AVCaptureMetadataOutput()
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            else if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            guard session.canAddInput(input), session.canAddOutput(video), session.canAddOutput(metadata) else {
                session.commitConfiguration(); throw SarayaBridgeError.server("Le scanner ne peut pas démarrer sur cet appareil.")
            }
            session.addInput(input); session.addOutput(video); session.addOutput(metadata)
            if let connection = video.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }
            metadata.setMetadataObjectsDelegate(self, queue: decodeQueue)
            if metadata.availableMetadataObjectTypes.contains(.qr) { metadata.metadataObjectTypes = [.qr] }
            session.commitConfiguration()
            if (try? device.lockForConfiguration()) != nil {
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                device.unlockForConfiguration()
            }
            if !stopped { session.startRunning() }
        } catch { completion(.failure(error)) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard !stopped, !scanned else { return }
        let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard time.isFinite, time - lastDecode >= 0.18,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              CVPixelBufferGetPlaneCount(pixelBuffer) > 0 else { return }
        lastDecode = time
        // Vision sees the untouched full-resolution frame, independently of the
        // bounded orbital copy. Run at most twice per second on this serial queue.
        if time - lastQRDecode >= 0.5 {
            lastQRDecode = time
            let physicallyPortrait = connection.isVideoOrientationSupported && connection.videoOrientation == .portrait &&
                CVPixelBufferGetHeight(pixelBuffer) >= CVPixelBufferGetWidth(pixelBuffer)
            let orientation: CGImagePropertyOrientation = physicallyPortrait ? .up : .right
            if let text = SarayaQRPixelDecoder.decode(pixelBuffer, orientation: orientation) { finish(.legacyQR(text)); return }
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
            if let text = SarayaQRPixelDecoder.decode(handler) { finish(.legacyQR(text)); return }
        }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard width > 0, height > 0 else { return }
        // Decode the whole camera frame shown by the aspect-fit preview. Cropping
        // a central square could discard a locator that is still visible onscreen.
        // Preserve every pixel of the 720 x 1280 portrait fallback. Larger 1080p
        // frames stay bounded here; Vision above retains their native resolution.
        let scale = min(1.0, 1280.0 / Double(max(width, height)))
        let decodedWidth = max(1, Int(Double(width) * scale))
        let decodedHeight = max(1, Int(Double(height) * scale))
        let columns = (0..<decodedWidth).map { min(width - 1, Int((Double($0) + 0.5) * Double(width) / Double(decodedWidth))) }
        let source = address.assumingMemoryBound(to: UInt8.self)
        var luma = [UInt8](repeating: 0, count: decodedWidth * decodedHeight)
        for y in 0..<decodedHeight {
            let sourceY = min(height - 1, Int((Double(y) + 0.5) * Double(height) / Double(decodedHeight)))
            let row = sourceY * rowBytes
            for x in 0..<decodedWidth { luma[y * decodedWidth + x] = source[row + columns[x]] }
        }
        if let seed = AppleRingReader.decode(luma: luma, width: decodedWidth, height: decodedHeight) { finish(.apple(seed)); return }
        guard let payload = OrbitCodeCodec.decodeImage(luma: luma, width: decodedWidth, height: decodedHeight) else { return }
        finish(.orbital(payload))
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !stopped, !scanned else { return }
        let texts = metadataObjects.compactMap { object -> String? in
            guard let code = object as? AVMetadataMachineReadableCodeObject, code.type == .qr else { return nil }
            return code.stringValue
        }
        // Do not close the scanner for an unrelated QR elsewhere in the room.
        guard let text = SarayaQRPixelDecoder.validInvitation(in: texts) else { return }
        finish(.legacyQR(text))
    }
    private func finish(_ result: SarayaScanResult) {
        guard !stopped, !scanned else { return }
        scanned = true; stop(); completion(.success(result))
    }
}

final class ScannerController: UIViewController {
    private var capture: QRCaptureEngine?
    private var preview: AVCaptureVideoPreviewLayer?
    private let ring = CAShapeLayer()
    private let cameraMask = CAShapeLayer()
    private let sweep = CAShapeLayer()
    private let completion: (Result<SarayaScanResult, Error>) -> Void
    init(completion: @escaping (Result<SarayaScanResult, Error>) -> Void) {
        self.completion = completion; super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Utilisez init(completion:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = UIColor(red: 0.027, green: 0.075, blue: 0.15, alpha: 1)
        let capture = QRCaptureEngine { [weak self] result in
            Task { @MainActor in self?.completion(result) }
        }
        self.capture = capture
        let preview = AVCaptureVideoPreviewLayer(session: capture.session)
        preview.videoGravity = .resizeAspect; view.layer.addSublayer(preview); self.preview = preview
        preview.mask = cameraMask
        sweep.strokeColor = UIColor(red: 0.35, green: 0.78, blue: 1, alpha: 0.9).cgColor
        sweep.lineWidth = 2
        preview.addSublayer(sweep)
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = UIColor(red: 0.20, green: 0.55, blue: 1.0, alpha: 1).cgColor
        ring.lineWidth = 3
        ring.lineDashPattern = nil
        view.layer.addSublayer(ring)
        if !UIAccessibility.isReduceMotionEnabled {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.45
            pulse.toValue = 1.0
            pulse.duration = 1.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ring.add(pulse, forKey: "orbit.scan.pulse")
            let scan = CABasicAnimation(keyPath: "position.y")
            scan.fromValue = -100
            scan.toValue = 100
            scan.duration = 2.4
            scan.autoreverses = true
            scan.repeatCount = .infinity
            scan.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            sweep.add(scan, forKey: "orbit.sweep")
        }
        capture.start()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); preview?.frame = view.bounds
        ring.frame = view.bounds
        let diameter = min(view.bounds.width, view.bounds.height) * 0.78
        let aperture = CGRect(x: (view.bounds.width - diameter) / 2, y: (view.bounds.height - diameter) / 2, width: diameter, height: diameter)
        let circle = UIBezierPath(ovalIn: aperture).cgPath
        ring.path = circle
        cameraMask.frame = view.bounds
        cameraMask.path = circle
        cameraMask.fillColor = UIColor.white.cgColor
        let line = UIBezierPath()
        line.move(to: CGPoint(x: aperture.minX, y: aperture.midY))
        line.addLine(to: CGPoint(x: aperture.maxX, y: aperture.midY))
        sweep.path = line.cgPath
        if let connection = preview?.connection, connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        ring.removeAllAnimations()
        sweep.removeAllAnimations()
        capture?.stop()
    }
}
