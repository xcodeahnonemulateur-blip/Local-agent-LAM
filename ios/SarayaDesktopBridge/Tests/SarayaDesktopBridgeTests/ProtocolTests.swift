import XCTest
@testable import SarayaDesktopBridge

final class ProtocolTests: XCTestCase {
    private let origin = "11111111-1111-4111-8111-111111111111"
    private let conversationID = "22222222-2222-4222-8222-222222222222"
    private func conversation(title: String = "Conversation", version: Int = 1) -> SyncRecord {
        SyncRecord(id: conversationID, kind: .conversation, version: version,
            updatedAt: "2026-11-07T12:00:00.000Z", origin: origin,
            data: ["title": .string(title), "agentId": .string("sarah"), "projectId": .null,
                   "createdAt": .string("2026-11-07T12:00:00.000Z")])
    }
    func testSixRingIdentityRequiresTheFullChallengedFingerprintAndDesktopID() throws {
        let pin = String(repeating: "a", count: 64)
        let invitation = PairingInvitation(protocol: "saraya-pair", version: 1, desktopId: conversationID,
            name: "PC Saraya", endpoints: ["https://192.168.1.10:50000"], certificateSha256: pin,
            secret: String(repeating: "b", count: 22), expiresAt: "2026-11-07T12:02:00Z")
        XCTAssertNoThrow(try PinnedHTTPClient.validateSixRingIdentity(invitation, desktopID: conversationID, fingerprint: pin))
        XCTAssertThrowsError(try PinnedHTTPClient.validateSixRingIdentity(invitation, desktopID: origin, fingerprint: pin))
        let samePrefix = String(pin.prefix(32)) + String(repeating: "b", count: 32)
        XCTAssertThrowsError(try PinnedHTTPClient.validateSixRingIdentity(invitation, desktopID: conversationID,
            fingerprint: samePrefix))
    }

    func testInvitationExpirationAndLANRestriction() throws {
        let now = try XCTUnwrap(SarayaProtocol.date("2026-11-07T12:00:00.000Z"))
        let valid: [String: Any] = ["protocol": "saraya-pair", "version": 1, "desktopId": conversationID,
            "name": "PC Saraya", "endpoints": ["https://192.168.1.10:50000"],
            "certificateSha256": String(repeating: "a", count: 64), "secret": String(repeating: "b", count: 43),
            "expiresAt": "2026-11-07T12:02:00.000Z"]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: valid), as: UTF8.self)
        XCTAssertNoThrow(try PairingInvitation.parse(text, now: now))
        XCTAssertThrowsError(try PairingInvitation.parse(text, now: now.addingTimeInterval(121)))
        XCTAssertThrowsError(try SarayaProtocol.endpoint("https://8.8.8.8:443"))
        XCTAssertThrowsError(try SarayaProtocol.endpoint("http://192.168.1.10:443"))
        XCTAssertThrowsError(try SarayaProtocol.endpoint("https://user:password@192.168.1.10:443"))
        XCTAssertThrowsError(try SarayaProtocol.endpoint("https://192.168.1.10:443/elsewhere"))
        XCTAssertThrowsError(try PairingInvitation.parse("{}", now: now))
    }
    func testCrossLanguageComparisonFixtures() throws {
        struct Fixture: Decodable { let name: String; let a: SyncRecord; let b: SyncRecord; let expected: Int }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sync-comparison", withExtension: "json"))
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        XCTAssertGreaterThanOrEqual(fixtures.count, 7)
        for fixture in fixtures {
            XCTAssertEqual(SarayaFileSyncStore.compare(fixture.a, fixture.b), fixture.expected, fixture.name)
            XCTAssertEqual(SarayaFileSyncStore.compare(fixture.b, fixture.a), -fixture.expected, fixture.name)
        }
    }
    func testPersistentMergeIsIdempotentAndKeepsBothConflictingRevisions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SarayaFileSyncStore(directory: directory)
        let first = try await store.mergePayload(SyncPayload(records: [conversation()]))
        XCTAssertEqual(first.added, 1)
        let replay = try await store.mergePayload(SyncPayload(records: [conversation()]))
        XCTAssertEqual(replay.ignored, 1); XCTAssertEqual(replay.conflicts, 0)
        let changed = try await store.mergePayload(SyncPayload(records: [conversation(title: "Depuis le PC", version: 2)]))
        XCTAssertEqual(changed.updated, 1); XCTAssertEqual(changed.conflicts, 1)
        let reopened = try SarayaFileSyncStore(directory: directory)
        let payload = try await reopened.exportPayload()
        XCTAssertEqual(payload.records.first?.data["title"], .string("Depuis le PC"))
        let conflicts = await reopened.conflictCount()
        XCTAssertEqual(conflicts, 1)
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("backups").path)
        XCTAssertFalse(backups.isEmpty)
    }
    func testTombstonesDuplicatesAndInvalidReferences() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SarayaFileSyncStore(directory: directory)
        let record = conversation()
        XCTAssertThrowsError(try SarayaFileSyncStore.validate(SyncPayload(records: [record, record])))
        _ = try await store.mergePayload(SyncPayload(records: [record]))
        var tombstone = record; tombstone.deleted = true; tombstone.version = 2
        _ = try await store.mergePayload(SyncPayload(records: [tombstone]))
        let visible = await store.records(); XCTAssertTrue(visible.isEmpty)
        _ = try await store.mergePayload(SyncPayload(records: [record]))
        let replayed = await store.records(); XCTAssertTrue(replayed.isEmpty)
        let message = SyncRecord(id: UUID().uuidString.lowercased(), kind: .message, version: 1,
            updatedAt: record.updatedAt, origin: origin,
            data: ["conversationId": .string(UUID().uuidString.lowercased()), "role": .string("user"),
                   "content": .string("Bonjour"), "createdAt": .string(record.updatedAt), "attachments": .array([])])
        do { _ = try await store.mergePayload(SyncPayload(records: [message])); XCTFail("Un message orphelin doit être rejeté") }
        catch { /* expected; database remains unchanged */ }
        let after = try await store.exportPayload(); XCTAssertEqual(after.records.count, 1)
    }
    func testAttachmentIntegrityAndReservedPreferenceID() {
        var record = conversation(); record.id = "00000000-0000-4000-8000-000000000001"
        XCTAssertThrowsError(try SarayaFileSyncStore.validate(SyncPayload(records: [record])))
        let attachment = SyncRecord(id: conversationID, kind: .attachment, version: 1,
            updatedAt: "2026-11-07T12:00:00Z", origin: origin,
            data: ["id": .string(conversationID), "name": .string("test.txt"), "mime": .string("text/plain"),
                   "size": .number(1), "sha256": .string(String(repeating: "0", count: 64)), "contentBase64": .string("YQ==")])
        XCTAssertThrowsError(try SarayaFileSyncStore.validate(SyncPayload(records: [attachment])))
    }
}
