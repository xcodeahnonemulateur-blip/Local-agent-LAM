import XCTest
@testable import SarahIA

final class VideoLinkPolicyTests: XCTestCase {
    func testDirectPublicVideoUsesOriginalHost() throws {
        let route = try VideoLinkPolicy.classify("https://media.example.com/demo.MP4#offset")
        guard case let .direct(url, host) = route else { return XCTFail("Expected direct route") }
        XCTAssertEqual(host, "media.example.com")
        XCTAssertNil(url.fragment)
    }

    func testOfficialPostLinksAreNeverMediaRequests() throws {
        let rawLinks = [
            ("https://www.youtube.com/watch?v=abc-123&feature=share", "YouTube"),
            ("https://www.instagram.com/reel/abcd_123/?igsh=tracking", "Instagram"),
            ("https://www.facebook.com/user/videos/1234", "Facebook")
        ]
        for (inbound, expected) in rawLinks {
            let route = try VideoLinkPolicy.classify(inbound)
            guard case let .platform(name, url) = route else { return XCTFail("Expected official route") }
            XCTAssertEqual(name, expected)
            XCTAssertFalse(url.absoluteString.contains("tracking"))
            XCTAssertFalse(url.absoluteString.contains("feature"))
        }
        XCTAssertThrowsError(try VideoLinkPolicy.classify("https://www.youtube.com/redirect?q=https://other.example.com"))
    }

    func testUnknownDomainsCannotMasqueradeAsPlatformAndProtectedSourcesRefused() {
        for raw in [
            "https://youtube.com.media.example.com/watch?v=id",
            "https://media.example.com/master.m3u8",
            "https://storage.example.com/private.mp4?token=redacted",
            "https://stream.googlevideo.com/video.mp4",
            "https://video.cdninstagram.com/movie.mp4"
        ] { XCTAssertThrowsError(try VideoLinkPolicy.classify(raw), raw) }
    }

    func testNetworkInputRejectsUnsafeAuthority() {
        for raw in [
            "http://media.example.com/movie.mp4", "https://user:pass@media.example.com/movie.mp4",
            "https://media.example.com:443/movie.mp4", "https://127.0.0.1/movie.mp4",
            "https://[::1]/movie.mp4", "https://storage.home/movie.mp4",
            "https://picture.local/movie.mp4", "https://media.example.com./movie.mp4",
            "file:///private/movie.mp4", "https://localhost/movie.mp4", "https://0x7f000001/movie.mp4"
        ] { XCTAssertThrowsError(try VideoLinkPolicy.classify(raw), raw) }
    }

    func testRedirectsRemainOnConfirmedHostAndLimit() {
        let within = URL(string: "https://media.example.com/next.mov")!
        XCTAssertNotNil(VideoLinkPolicy.permitsRedirect(within, from: "media.example.com", hops: 2))
        XCTAssertNil(VideoLinkPolicy.permitsRedirect(within, from: "media.example.com", hops: 3))
        XCTAssertNil(VideoLinkPolicy.permitsRedirect(within, from: "other.example.com", hops: 0))
        XCTAssertNil(VideoLinkPolicy.permitsRedirect(URL(string: "http://media.example.com/x.mp4"), from: "media.example.com", hops: 0))
    }

    func testAddressAndContentGates() {
        XCTAssertTrue(VideoLinkPolicy.isPublicIPv4([8, 8, 8, 8]))
        for octets: [UInt8] in [[0, 0, 0, 0], [10, 0, 0, 1], [100, 64, 0, 1], [127, 0, 0, 1],
                                 [169, 254, 1, 5], [172, 20, 0, 1], [192, 168, 0, 1], [224, 0, 0, 1]] {
            XCTAssertFalse(VideoLinkPolicy.isPublicIPv4(octets))
        }
        XCTAssertFalse(VideoLinkPolicy.isPublicIPv6(Array(repeating: 0, count: 15) + [1]))
        XCTAssertFalse(VideoLinkPolicy.isPublicIPv6([0xfc] + Array(repeating: 0, count: 15)))
        XCTAssertTrue(VideoLinkPolicy.isPublicIPv6([0x26, 0x07, 0xf8, 0xb0] + Array(repeating: 0, count: 12)))
        XCTAssertEqual(VideoLinkPolicy.subtype("VIDEO/MP4"), "mp4")
        XCTAssertNil(VideoLinkPolicy.subtype("text/html"))
        XCTAssertNil(VideoLinkPolicy.subtype("application/vnd.apple.mpegurl"))
    }
}
