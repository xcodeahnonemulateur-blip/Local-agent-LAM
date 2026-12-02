import XCTest
import CoreImage
import CoreGraphics
import Vision
@testable import SarayaDesktopBridge

final class QRPixelScanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func invitation(expiresAt: Date? = nil) throws -> String {
        let fields: [String: Any] = [
            "protocol": "saraya-pair", "version": 1,
            "desktopId": "22222222-2222-4222-8222-222222222222", "name": "PC Saraya",
            "endpoints": ["https://192.168.1.10:50000"],
            "certificateSha256": String(repeating: "a", count: 64),
            "secret": "ABEiM0RVZneImaq7zN3u_w",
            "expiresAt": ISO8601DateFormatter().string(from: expiresAt ?? now.addingTimeInterval(120)),
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]), as: UTF8.self)
    }

    /// Generate a standards-based QR raster with integer modules and a white quiet zone.
    /// These pixels pass through the same Vision request and invitation validation as the camera.
    private func qrImage(_ text: String) throws -> CGImage {
        let generator = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        generator.setValue(Data(text.utf8), forKey: "inputMessage")
        generator.setValue("H", forKey: "inputCorrectionLevel")
        let modules = try XCTUnwrap(generator.outputImage)
        let qr = modules.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let bounds = qr.extent.insetBy(dx: -24, dy: -24)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: bounds)
        let pixels = qr.composited(over: white)
        return try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(pixels, from: bounds))
    }

    private func read(_ image: CGImage) -> String? {
        SarayaQRPixelDecoder.decode(image, now: now)
    }

    func testVisionReadsARealSarayaInvitationFromGeneratedQRCodePixels() throws {
        let text = try invitation()
        XCTAssertNoThrow(try PairingInvitation.parse(text, now: now))
        XCTAssertEqual(read(try qrImage(text)), text)
    }

    func testVisionRejectsUnrelatedQRCodePixels() throws {
        XCTAssertNil(read(try qrImage("https://example.org/unrelated")))
    }

    func testVisionRejectsExpiredSarayaQRCodePixels() throws {
        let expired = try invitation(expiresAt: now.addingTimeInterval(-1))
        XCTAssertThrowsError(try PairingInvitation.parse(expired, now: now))
        XCTAssertNil(read(try qrImage(expired)))
    }

    func testVisionFindsSarayaEvenBesideAnUnrelatedQRCode() throws {
        let text = try invitation()
        let unrelated = try qrImage("https://example.org/unrelated")
        let valid = try qrImage(text)
        let offset = CGFloat(unrelated.width + 48)
        let bounds = CGRect(x: 0, y: 0, width: offset + CGFloat(valid.width),
                            height: CGFloat(max(unrelated.height, valid.height)))
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: bounds)
        let combined = CIImage(cgImage: valid).transformed(by: CGAffineTransform(translationX: offset, y: 0))
            .composited(over: CIImage(cgImage: unrelated)).composited(over: white)
        let image = try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(combined, from: bounds))
        XCTAssertEqual(read(image), text)
    }
}
