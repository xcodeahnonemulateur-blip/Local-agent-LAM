import XCTest
@testable import SarayaDesktopBridge

final class OrbitScanTests: XCTestCase {
    private struct OpticalFixture: Decodable {
        let payload: OrbitCodePayload
        let frame: [UInt8]
        let images: [OpticalImage]
    }
    private struct OpticalImage: Decodable {
        let name: String
        let width: Int
        let height: Int
        let lumaBase64: String
    }
    private let fullPin = String(repeating: "a", count: 32) + String(repeating: "b", count: 32)
    private let prefix = String(repeating: "a", count: 32)
    private let secret = "ABEiM0RVZneImaq7zN3u_w"
    private let now = SarayaProtocol.date("2026-11-07T12:00:00Z")!

    private func fixture() throws -> OpticalFixture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "orbit-code", withExtension: "json"))
        return try JSONDecoder().decode(OpticalFixture.self, from: Data(contentsOf: url))
    }

    func testTheSwiftReaderDecodesTheFrozenTypeScriptFrameAndRepairsFourBytes() throws {
        let fixture = try fixture()
        XCTAssertEqual(fixture.frame.count, 53)
        XCTAssertEqual(OrbitCodeCodec.decodeFrame(fixture.frame), fixture.payload)
        var damaged = fixture.frame
        for index in [3, 10, 30, 52] { damaged[index] ^= 0x5a }
        XCTAssertEqual(OrbitCodeCodec.decodeFrame(damaged), fixture.payload)
        var unrecoverable = fixture.frame
        for index in [0, 5, 17, 32, 51] { unrecoverable[index] ^= 0xa7 }
        XCTAssertNil(OrbitCodeCodec.decodeFrame(unrecoverable))
    }

    func testTheSwiftCameraReaderDecodesCanonicalAndPerspectivePixelFixtures() throws {
        let fixture = try fixture()
        XCTAssertGreaterThanOrEqual(fixture.images.count, 2)
        for image in fixture.images {
            let bytes = try XCTUnwrap(Data(base64Encoded: image.lumaBase64), image.name)
            XCTAssertEqual(bytes.count, image.width * image.height, image.name)
            XCTAssertEqual(OrbitCodeCodec.decodeImage(luma: Array(bytes), width: image.width, height: image.height),
                           fixture.payload, image.name)
        }
    }

    func testFullCameraFramesKeepOffCenterLocatorsThatASquareCropWouldDiscard() throws {
        let fixture = try fixture()
        let image = try XCTUnwrap(fixture.images.first(where: { $0.name == "canonical-384" }))
        let source = Array(try XCTUnwrap(Data(base64Encoded: image.lumaBase64)))
        let placements = [(width: 640, height: 960, x: 24, y: 30),
                          (width: 960, height: 640, x: 30, y: 24)]
        for placement in placements {
            var fullFrame = [UInt8](repeating: 10, count: placement.width * placement.height)
            for y in 0..<image.height {
                let destination = (placement.y + y) * placement.width + placement.x
                fullFrame.replaceSubrange(destination..<(destination + image.width),
                                          with: source[(y * image.width)..<((y + 1) * image.width)])
            }
            XCTAssertEqual(OrbitCodeCodec.decodeImage(luma: fullFrame, width: placement.width,
                                                      height: placement.height), fixture.payload)

            let side = min(placement.width, placement.height)
            let offsetX = (placement.width - side) / 2, offsetY = (placement.height - side) / 2
            var cropped = [UInt8](repeating: 0, count: side * side)
            for y in 0..<side {
                let start = (offsetY + y) * placement.width + offsetX
                cropped.replaceSubrange((y * side)..<((y + 1) * side),
                                        with: fullFrame[start..<(start + side)])
            }
            XCTAssertNil(OrbitCodeCodec.decodeImage(luma: cropped, width: side, height: side),
                         "The former central crop loses a required locator in this camera frame")
        }
    }

    // Same deterministic transformation as orbit-code.test.ts. Pixel-center
    // disks wash out the old bullseyes without changing any encoded data cell.
    private func washedLocators(_ source: [UInt8], width: Int, height: Int, blackFloor: UInt8) -> [UInt8] {
        var pixels = source.map { max(blackFloor, $0) }
        for (cx, cy) in [(192, 21), (363, 192), (192, 363), (21, 192)] {
            for y in max(0, cy - 8)...min(height - 1, cy + 8) {
                for x in max(0, cx - 8)...min(width - 1, cx + 8) {
                    let dx = Double(x) + 0.5 - Double(cx), dy = Double(y) + 0.5 - Double(cy)
                    if dx * dx + dy * dy <= 64 { pixels[y * width + x] = 240 }
                }
            }
        }
        return pixels
    }

    func testWashedOutLocatorsAndHighBlackLevelsPreserveTheSharedOpticalPayload() throws {
        let fixture = try fixture()
        let image = try XCTUnwrap(fixture.images.first(where: { $0.name == "canonical-384" }))
        let original = Array(try XCTUnwrap(Data(base64Encoded: image.lumaBase64)))
        for floor in [UInt8(0), UInt8(180)] {
            let pixels = washedLocators(original, width: image.width, height: image.height, blackFloor: floor)
            XCTAssertEqual(OrbitCodeCodec.decodeImage(luma: pixels, width: image.width, height: image.height),
                           fixture.payload)
        }
        let empty = washedLocators([UInt8](repeating: 0, count: 384 * 384), width: 384, height: 384, blackFloor: 180)
        XCTAssertNil(OrbitCodeCodec.decodeImage(luma: empty, width: 384, height: 384))
    }

    func testTheFallbackLocatorSearchRejectsDeterministicNoise() {
        var state: UInt32 = 12345
        for size in [384, 600] {
            var pixels = [UInt8](repeating: 0, count: size * size)
            for index in pixels.indices {
                state = (state &* 1664525) &+ 1013904223
                pixels[index] = UInt8(state >> 24)
            }
            XCTAssertNil(OrbitCodeCodec.decodeImage(luma: pixels, width: size, height: size))
        }
    }

    private func invitation(pin: String? = nil, secret: String? = nil,
                            expiresAt: String = "2026-11-07T12:02:00Z",
                            endpoint: String = "https://192.168.1.10:50000") -> PairingInvitation {
        PairingInvitation(protocol: "saraya-pair", version: 1,
            desktopId: "22222222-2222-4222-8222-222222222222", name: "PC Saraya",
            endpoints: [endpoint], certificateSha256: pin ?? fullPin,
            secret: secret ?? self.secret, expiresAt: expiresAt)
    }

    func testBootstrapBindsTheInvitationToTheWholeObservedCertificate() throws {
        let accepted = try PinnedHTTPClient.validateOrbitalInvitation(invitation(), expectedPrefix: prefix,
            observedFingerprint: fullPin, secret: secret, now: now)
        XCTAssertEqual(accepted.certificateSha256, fullPin)
        XCTAssertEqual(accepted.secret, secret)
        // Same 128-bit prefix is insufficient for the server's returned full pin.
        let substitutedPin = prefix + String(repeating: "c", count: 32)
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(pin: substitutedPin),
            expectedPrefix: prefix, observedFingerprint: fullPin, secret: secret, now: now))
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(),
            expectedPrefix: String(repeating: "0", count: 32), observedFingerprint: fullPin, secret: secret, now: now))
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(),
            expectedPrefix: "", observedFingerprint: fullPin, secret: secret, now: now))
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(),
            expectedPrefix: prefix, observedFingerprint: prefix, secret: secret, now: now))
    }

    func testBootstrapRejectsSubstitutedSecretExpiredInvitationAndPublicEndpoint() {
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(secret: "ABEiM0RVZneImaq7zN3u_A"),
            expectedPrefix: prefix, observedFingerprint: fullPin, secret: secret, now: now))
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(expiresAt: "2026-11-07T11:59:59Z"),
            expectedPrefix: prefix, observedFingerprint: fullPin, secret: secret, now: now))
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(endpoint: "https://8.8.8.8:443"),
            expectedPrefix: prefix, observedFingerprint: fullPin, secret: secret, now: now))
        XCTAssertThrowsError(try PinnedHTTPClient.validateOrbitalInvitation(invitation(),
            expectedPrefix: prefix, observedFingerprint: fullPin, secret: "changed", now: now))
    }

    func testTheReaderDoesNotAcceptBlankCameraFrames() {
        XCTAssertNil(OrbitCodeCodec.decodeImage(luma: [], width: 0, height: 0))
        for value in [UInt8(0), UInt8(80), UInt8(255)] {
            XCTAssertNil(OrbitCodeCodec.decodeImage(luma: [UInt8](repeating: value, count: 384 * 384), width: 384, height: 384))
        }
        XCTAssertNil(OrbitCodeCodec.decodeFrame([UInt8](repeating: 0, count: 53)))
    }
}
