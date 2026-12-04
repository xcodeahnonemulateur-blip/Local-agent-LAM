import XCTest
import UIKit
@testable import SarayaDesktopBridge

final class AppleRingTests: XCTestCase {
    func testBrightCircleTooCloseToEdgeIsNotAValidCode() {
        let size = 96
        var pixels = [UInt8](repeating: 14, count: size * size)
        for y in 68..<80 {
            for x in 68..<80 {
                let dx = Double(x) - 73.5, dy = Double(y) - 73.5
                if dx * dx + dy * dy <= 36 { pixels[y * size + x] = 245 }
            }
        }
        XCTAssertNil(AppleRingReader.decode(luma: pixels, width: size, height: size))
    }

    func testWindowsScreenshotAndDamagedFrames() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "apple-six-rings", withExtension: "png"))
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        let size = 400
        for angle in [0.0, 0.43, 2.7] {
            var pixels = [UInt8](repeating: 12, count: size * size)
            let seed = try pixels.withUnsafeMutableBytes { buffer -> Data? in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: size, height: size,
                    bitsPerComponent: 8, bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
                context.translateBy(x: 200, y: 200)
                context.rotate(by: CGFloat(angle))
                context.draw(image, in: CGRect(x: -140, y: -140, width: 280, height: 280))
                let frame = Array(buffer.bindMemory(to: UInt8.self))
                return AppleRingReader.decode(luma: frame, width: size, height: size)
            }
            XCTAssertEqual(seed?.map { String(format: "%02x", $0) }.joined(), "633e4a4d5855e14c0e6d2fa8")
            for y in 0..<size { for x in 0..<size/2 { pixels[y*size+x] = 12 } }
            XCTAssertNil(AppleRingReader.decode(luma: pixels, width: size, height: size))
        }
    }
}
