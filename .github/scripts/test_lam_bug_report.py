from pathlib import Path
import unittest
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"
REPORT = (APP / "Views/LAMBugReportView.swift").read_text()


def without_pilot_flags(source):
    """Keep declarations active if LAM_BUG_RELAY_PILOT is absent."""
    guards = []
    remaining = []
    for line in source.splitlines():
        stripped = line.strip()
        if stripped.startswith("#if "):
            guards.append(stripped == "#if LAM_BUG_RELAY_PILOT")
        elif stripped == "#else" and guards:
            # Only pilot gates can be hiding lines in this source; leave availability tests alone.
            if guards[-1]:
                guards[-1] = False
        elif stripped == "#endif" and guards:
            guards.pop()
        elif not any(guards):
            remaining.append(line)
    return "\n".join(remaining)



class BugReportContracts(unittest.TestCase):
    def test_only_the_deliberate_foreground_shake_opens_report(self):
        app = (APP / "SarahIAApp.swift").read_text()
        self.assertIn("LAMFeedbackWindow(windowScene: windowScene)", app)
        self.assertIn("sceneDidBecomeActive", app)
        self.assertIn("?.startReportMotion()", app)
        for lifecycle in ("sceneWillResignActive", "sceneDidDisconnect", "sceneDidEnterBackground"):
            block = app.split("func " + lifecycle, 1)[1].split("}", 1)[0]
            self.assertIn("?.stopReportMotion()", block)
        self.assertIn("LAMBugReportView.swift in Sources */", (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text())
        self.assertIn("NSMotionUsageDescription", (APP / "Info.plist").read_text())
        for file in ("SidebarView.swift", "SettingsView.swift", "LAMLegacyHomeView.swift"):
            menu = (APP / "Views" / file).read_text()
            self.assertNotIn("LAMBugReporter", menu)
            self.assertNotIn("Signaler un problème", menu)
            self.assertNotIn("bugReport", menu)
        self.assertIn("private enum LAMBugReporter", REPORT)
        self.assertEqual(REPORT.count("LAMBugReporter.presentFromShake(in: self)"), 1)
        self.assertRegex(REPORT, r"if shake\.observe\([^\n]*\) \{\n\s*LAMBugReporter\.presentFromShake\(in: self\)")
        self.assertNotIn("static func present()", REPORT)
        for removed in ("motionEnded", "applicationSupportsShakeToEdit"):
            self.assertNotIn(removed, REPORT)

    def test_single_detector_with_local_optional_snapshot(self):
        for required in ("CMMotionManager()", "motion.isDeviceMotionAvailable",
                         "startDeviceMotionUpdates()", "stopDeviceMotionUpdates()",
                         "poll?.invalidate()", "shake.reset()", "sample.userAcceleration",
                         "activationState == .foregroundActive"):
            self.assertIn(required, REPORT)
        self.assertEqual(REPORT.count("startDeviceMotionUpdates()"), 1)
        self.assertIn("containsSecureEntry(window) ? nil : window.withoutReportNotice { snapshot(window) }", REPORT)
        self.assertIn("window.drawHierarchy", REPORT)
        self.assertLess(REPORT.index("snapshot(window)"), REPORT.index("presenter.present(sheet"))
        self.assertIn("store.loadIfNeeded(), store.draft.shouldCaptureOnShake", REPORT)
        self.assertIn("window.syncArmedNotice()", REPORT)
        for disallowed in ("ReplayKit", "PHPhotoLibrary"):
            self.assertNotIn(disallowed, REPORT)
        self.assertNotIn("URLSession", without_pilot_flags(REPORT))

    def test_capture_is_optional_and_send_never_leaves_the_form(self):
        self.assertIn("captures.remove(at: index)", REPORT)
        self.assertIn('Button { showLocalOnlyNotice = true }', REPORT)
        self.assertIn('.disabled(!hasSendableContent || store.draft.delivery != nil)', REPORT)
        self.assertIn('.alert("Rapport non envoyé", isPresented: $showLocalOnlyNotice)', REPORT)
        self.assertIn('TextField("Ton nom (facultatif)"', REPORT)
        self.assertIn('localNickname: LAMLocalNickname.current', REPORT)
        self.assertIn('if localNickname != nil || store.draft.delivery != nil', REPORT)
        self.assertIn('if store.draft.delivery != nil { return store.draft.name }', REPORT)
        self.assertIn('if draft.delivery == nil { draft.name = reportName }', REPORT)
        self.assertIn('Text("C’est quoi le problème ?")', REPORT)
        self.assertIn('.frame(height: max(44, reportEditorHeight))', REPORT)
        for channel in ("LAMBugReportShare", "UIActivityViewController", "ShareLink", "setToRecipients",
                        "openURL", "UIPasteboard", "identifierForVendor", "PHPhotoLibrary"):
            self.assertNotIn(channel, REPORT)
        self.assertNotIn("URLSession", without_pilot_flags(REPORT))

    def test_draft_is_local_protected_and_capture_is_armed_by_explicit_button(self):
        self.assertIn('for: .applicationSupportDirectory', REPORT)
        self.assertIn('attributes.isExcludedFromBackup = true', REPORT)
        self.assertIn('options: [.atomic, .completeFileProtection]', REPORT)
        self.assertIn('var isArmed = false', REPORT)
        self.assertIn('captures.count <= 2', REPORT)
        self.assertIn('Button(role: .destructive) { showClearConfirm = true }', REPORT)
        self.assertIn('store.change(requireSave: true, { _ = $0.armCapture() })', REPORT)
        self.assertIn('store.loadIfNeeded()', REPORT)
        self.assertIn('return action()', REPORT)
        self.assertIn('notice?.isHidden = true', REPORT)

    def test_pilot_sends_only_previewed_images_after_consent(self):
        for marker in ('Button { beginPilotSend() } label: { sendLabel("Envoyer") }',
                       'for (index, capture) in draft.captures.enumerated()',
                       'screenshots: images.isEmpty ? nil : images',
                       'screenshots_approved: images.isEmpty ? nil : true',
                       'LAMReportPNG.criticalChunks(rendered)',
                       'fields.disabled(pilotBusy || store.draft.delivery != nil)',
                       'static let maxImageBytes = 192 * 1024',
                       'static let maxBodyBytes = 540 * 1024'):
            self.assertIn(marker, REPORT)
        conv = REPORT.index('guard let png = pngForUpload(capture)')
        self.assertLess(conv, REPORT.index('images.append(png.base64EncodedString())'))
        self.assertIn('throw LAMRelayPilotError.invalidCapture(index + 1)', REPORT)
        self.assertIn('guard payload.count <= LAMReportTextDelivery.maxBodyBytes', REPORT)

    def test_pilot_fails_closed_and_keeps_stable_bytes_until_receipt(self):
        disabled = without_pilot_flags(REPORT)
        for marker in ("https://lam-bug-relay.yoelcohen069.workers.dev", "LAMRelayPilot.enroll",
                       "LAMRelayPilot.send", "DCAppAttestService", "X-LAM-Device"):
            self.assertNotIn(marker, disabled)
            self.assertIn(marker, REPORT)
        for marker in ("completionHandler(nil)", "URLSessionConfiguration.ephemeral",
                       "kSecAttrAccessibleWhenUnlockedThisDeviceOnly", "SecureEnclave.isAvailable",
                       'case challenge = "/v1/attest/challenge", enroll = "/v1/attest/enroll", reports = "/v1/reports"',
                       "uuidString.lowercased()", "$0.delivery = delivery",
                       "delivery.deviceID == credential.deviceID", "body: delivery.body",
                       'sendLabel("Envoyer")', 'host + endpoint.rawValue'):
            self.assertIn(marker, REPORT)
        self.assertLess(REPORT.index("$0.delivery = delivery"), REPORT.index("switch try await LAMRelayPilot.send"))
        self.assertLess(REPORT.index("case .confirmed:", REPORT.index("switch try await LAMRelayPilot.send")), REPORT.index("$0.confirmDelivery()"))
        body = REPORT.split("private struct ReportBody: Encodable")[1].split("private static var now")[0]
        self.assertNotIn("captures", body)
        self.assertIn("let screenshots: [String]?", body)
        self.assertIn("let screenshots_approved: Bool?", body)
        self.assertIn("sent_by_user = true", body)
        self.assertNotIn("SLACK_BOT_TOKEN", REPORT)

    def test_report_opens_as_a_compact_expandable_bottom_sheet(self):
        presentation = REPORT.split("let sheet = LAMBugReportHost(", 1)[1]
        presentation = presentation.split("presenter.present(sheet", 1)[0]
        self.assertIn("sheet.modalPresentationStyle = .pageSheet", presentation)
        self.assertIn("presentation.detents = [.medium(), .large()]", presentation)
        self.assertIn("presentation.selectedDetentIdentifier = startsLarge ? .large : .medium", presentation)
        self.assertIn("presentation.prefersGrabberVisible = true", presentation)
        self.assertIn("presentation.prefersScrollingExpandsWhenScrolledToEdge = false", presentation)
        self.assertIn("if #available(iOS 16.0, *), !startsLarge", presentation)
        self.assertIn(".custom(identifier: compact)", presentation)
        self.assertIn("context.maximumDetentValue * 0.27", presentation)
        self.assertIn("presentation.selectedDetentIdentifier = compact", presentation)
        self.assertIn("presentation.animateChanges { presentation.selectedDetentIdentifier = .large }", REPORT)
        self.assertIn(".safeAreaInset(edge: .bottom, spacing: 0)", REPORT)
        self.assertIn("ScrollView {", REPORT.split("var body: some View", 1)[1])

    def test_sheet_closes_only_after_the_matching_report_is_confirmed(self):
        send = REPORT.split("private func beginPilotSend()", 1)[1]
        self.assertEqual(send.count("dismiss()"), 1)
        confirmed = send.split("case .confirmed:", 1)[1].split("case .unconfirmed:", 1)[0]
        self.assertIn("guard store.draft.delivery?.id == delivery.id else { return }", confirmed)
        self.assertLess(confirmed.index("$0.confirmDelivery()"), confirmed.index("dismiss()"))
        self.assertNotIn("store.clear()", confirmed)
        self.assertNotIn("dismiss()", send.split("case .unconfirmed:", 1)[1])

    def test_shake_toggle_blocks_capture_and_can_be_reenabled_in_both_settings(self):
        prefs = REPORT.split("// MARK: - Report gesture preference", 1)[1]
        self.assertIn('defaults.object(forKey: key) as? Bool ?? true', prefs)
        self.assertIn('@AppStorage(LAMShakeReportPreference.key) private var enabled = true', prefs)
        self.assertIn('NotificationCenter.default.post(name: LAMShakeReportPreference.didChange', prefs)
        start = REPORT.split("func startReportMotion()", 1)[1].split("func stopReportMotion()", 1)[0]
        self.assertLess(start.index("LAMShakeReportPreference.enabled()"), start.index("motion.startDeviceMotionUpdates()"))
        change = REPORT.split("private func reportShakePreferenceDidChange", 1)[1].split("func syncArmedNotice", 1)[0]
        for marker in ("startReportMotion()", "stopReportMotion()", "$0.isArmed = false"):
            self.assertIn(marker, change)
        present = REPORT.split("static func presentFromShake", 1)[1].split("private static func encodeCapture", 1)[0]
        self.assertLess(present.index("LAMShakeReportPreference.enabled()"), present.index("snapshot(window)"))
        self.assertIn("Menu {\n                    LAMShakeReportToggle()", REPORT)
        self.assertIn("if shakeEnabled, store.draft.canArmCapture", REPORT)
        for file in ("SettingsView.swift", "LAMLegacyHomeView.swift"):
            self.assertIn("LAMShakeReportToggle()", (APP / "Views" / file).read_text())

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_shake_preference_defaults_on_and_persists_off_until_reenabled(self):
        source = REPORT.split("// MARK: - Report gesture preference (Foundation-only fixture)")[1]
        source = source.split("// MARK: - Report gesture control")[0]
        fixture = r"""
let suite = "lam.report.test." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
precondition(LAMShakeReportPreference.enabled(in: defaults))
defaults.set(false, forKey: LAMShakeReportPreference.key)
precondition(!LAMShakeReportPreference.enabled(in: UserDefaults(suiteName: suite)!))
defaults.set(true, forKey: LAMShakeReportPreference.key)
precondition(LAMShakeReportPreference.enabled(in: UserDefaults(suiteName: suite)!))
defaults.removePersistentDomain(forName: suite)
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text("import Foundation\n" + source + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)

    def test_a_fresh_report_requires_another_shake_after_confirmed_delivery(self):
        presenter = REPORT.split("static func presentFromShake", 1)[1]
        presenter = presenter.split("private static func encodeCapture", 1)[0]
        self.assertIn("store.draft.shouldCaptureOnShake || store.draft.canStartAnotherReport", presenter)
        self.assertIn("store.change(requireSave: replacingSentReport)", presenter)
        self.assertLess(presenter.index("$0.beginNewReportAfterConfirmation()"), presenter.index("$0.capture(data"))
        self.assertEqual(REPORT.count("$0.beginNewReportAfterConfirmation()"), 1)
        self.assertIn("var canStartAnotherReport: Bool { delivery?.confirmed == true }", REPORT)

    def test_send_feedback_is_inline_and_success_feedback_is_confirmed_only(self):
        label = REPORT.split("private func sendLabel", 1)[1].split("#if LAM_BUG_RELAY_PILOT", 1)[0]
        self.assertIn("if pilotBusy", label)
        self.assertIn("ProgressView()", label)
        self.assertIn('pilotBusy ? "Envoi en cours…" : title', label)
        send = REPORT.split("private func beginPilotSend()", 1)[1]
        success = send.split("case .confirmed:", 1)[1].split("case .unconfirmed:", 1)[0]
        self.assertEqual(send.count("notificationOccurred(.success)"), 1)
        self.assertLess(success.index("$0.confirmDelivery()"), success.index("notificationOccurred(.success)"))

    def test_device_attestation_is_silent_and_starts_only_after_send(self):
        for removed in ("Code d’invitation", "LAM-Invite", "showPilotConsent", "SecureField"):
            self.assertNotIn(removed, REPORT)
        self.assertIn("guard service.isSupported", REPORT)
        self.assertIn('Data(["LAM-ATTEST/1", challenge, key].joined(separator:', REPORT)
        self.assertIn("service.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: clientData)))", REPORT)
        self.assertEqual(REPORT.count("try await LAMRelayPilot.enroll()"), 1)
        self.assertIn("En appuyant sur Envoyer", REPORT)

    def test_compact_capture_previews_do_not_rescale_attachment(self):
        part = REPORT.split("private var captureSection: some View")[1].split("private var fields: some View")[0]
        self.assertIn("HStack(alignment: .top", part)
        self.assertEqual(part.count(".frame(width: captureTileSide, height: captureTileSide)"), 3)
        self.assertIn('Image(systemName: "plus")', part)
        self.assertIn('accessibilityLabel(store.draft.captures.isEmpty', part)
        self.assertIn('private let captureTileSide: CGFloat = 46', REPORT)
        self.assertIn('preferredContentSizeCategory.isAccessibilityCategory', REPORT)
        self.assertIn("showCapturePreview = true", part)
        self.assertIn("ZStack(alignment: .topTrailing)", part)
        self.assertIn('Image(systemName: "xmark")', part)
        fields = REPORT.split("private var fields: some View")[1].split("private var editor: some View")[0]
        self.assertLess(fields.index("captureSection"), fields.index("editor"))
        self.assertNotIn("pngForUpload", part)
        self.assertIn("for (index, capture) in draft.captures.enumerated()", REPORT)
        self.assertIn("guard let png = pngForUpload(capture)", REPORT)

    def test_quota_disables_send_without_discarding_the_draft(self):
        relay = REPORT.split("enum LAMReportRelayVerdict: Equatable")[1].split("struct LAMReportDraft")[0]
        self.assertIn('status == "report_limit"', relay)
        self.assertIn('(1...86_400).contains(delay)', relay)
        self.assertIn('status == "reporting_blocked"', relay)
        ui = REPORT.split("private var pilotSendControls: some View")[1]
        self.assertIn('.disabled(pilotSendDisabled)', ui)
        self.assertIn('guard !pilotSendDisabled', ui)
        scope = ui.split('case .cooldown(let seconds):')[1].split('case .refused:')[0]
        self.assertIn('pilotRetryUntil = Date().timeIntervalSince1970 + Double(seconds)', scope)
        self.assertIn('pilotServerBlocked = true', scope)
        self.assertNotIn('store.change', scope)
        capture = REPORT.split('static func presentFromShake(in window: LAMFeedbackWindow)')[1]
        self.assertLess(capture.index('guard !LAMStaffPilot.captureBlocked'), capture.index('snapshot(window)'))

    def test_refused_send_keeps_an_editable_draft(self):
        ui = REPORT.split("private var pilotSendControls: some View")[1]
        refused = ui.split('case .refused:')[1].split('} catch')[0]
        self.assertIn('store.draft.delivery?.id == delivery.id', refused)
        self.assertIn('store.change(requireSave: true) { $0.delivery = nil }', refused)
        self.assertNotIn('store.clear', refused)
        self.assertNotIn('$0.message', refused)
        self.assertNotIn('$0.captures', refused)
        draft = REPORT.split("struct LAMReportDraft: Codable, Equatable")[1].split("static func bounded")[0]
        self.assertIn("var canArmCapture: Bool { delivery == nil && captures.count < 2 && !isArmed }", draft)
        self.assertIn("(isEmpty || (triggeredByShake && isArmed))", draft)
        self.assertIn('return captures.isEmpty ? nil : "Capture jointe, sans description."', draft)

    def test_description_editor_is_prominent_and_placeholder_does_not_intercept_input(self):
        fields = REPORT.split("private var fields: some View")[1].split("private var editor: some View")[0]
        self.assertLess(fields.index("lam.report.name"), fields.index("captureSection"))
        self.assertLess(fields.index("captureSection"), fields.index('Text("C’est quoi le problème ?")'))
        self.assertLess(fields.index('Text("C’est quoi le problème ?")'), fields.index("editor"))
        self.assertIn(".strokeBorder(accentColor.opacity(0.35)", fields)
        editor = REPORT.split("private var editor: some View")[1].split("private var sendSection: some View")[0]
        for marker in ('if store.draft.message.isEmpty', 'Text("Ex. : l’application ne marche pas.")',
                       '.allowsHitTesting(false)', '.accessibilityHidden(true)', 'TextEditor(text: message)'):
            self.assertIn(marker, editor)
        self.assertIn("if #available(iOS 16.0, *)", editor)
        self.assertIn('accessibilityIdentifier("lam.report.description")', editor)
        self.assertIn(".focused($focusedField, equals: .description)", editor)
        self.assertIn(".onSubmit { focusedField = .description }", fields)

    def test_description_or_capture_not_name_unlocks_send(self):
        message_check = REPORT.split("private var hasSendableContent:", 1)[1].splitlines()[0]
        self.assertIn("store.draft.relayDescription != nil", message_check)
        payload = REPORT.split("var relayDescription: String?", 1)[1].split("var shouldCaptureOnShake", 1)[0]
        self.assertIn("message.trimmingCharacters", payload)
        self.assertIn('captures.isEmpty ? nil : "Capture jointe, sans description."', payload)
        self.assertNotIn("name", payload)
        self.assertIn("guard let description = draft.relayDescription", REPORT)
        self.assertIn("checkedText(description, limit: 1500, required: true)", REPORT)
        self.assertIn("pilotBusy || !hasSendableContent", REPORT)
        self.assertIn("TextEditor(text: message)", REPORT)
        self.assertIn("$0.message = LAMReportDraft.bounded", REPORT)

    def test_capture_removal_and_failed_retake_keep_the_draft_editable(self):
        self.assertIn("store.change(requireSave: true, { $0.removeCapture(at: index) })", REPORT)
        self.assertIn("if shakeEnabled, store.draft.canArmCapture", REPORT)
        self.assertIn("Appuie sur + pour réessayer", REPORT)
        failed = REPORT.split("if !$0.capture(data, triggeredByShake: true) {", 1)[1].split("}", 1)[0]
        self.assertIn("$0.isArmed = false", failed)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_outgoing_png_removes_metadata_and_refuses_unsafe_layout(self):
        helper = REPORT.split("// MARK: - Outgoing PNG (Foundation-only fixture)")[1]
        helper = helper.split("// MARK: - Bounded local report draft (Foundation-only fixture)")[0]
        fixture = r"""
func chunk(_ type: String, _ bytes: [UInt8]) -> [UInt8] {
    [0, 0, 0, UInt8(bytes.count)] + Array(type.utf8) + bytes + [0, 0, 0, 0]
}
let sig: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
let ihdr = chunk("IHDR", [0,0,0,1, 0,0,0,1, 8,2,0,0,0])
let idat = chunk("IDAT", [120,156,1,2])
let iend = chunk("IEND", [])
let out = Data(sig + ihdr + idat + iend)
let tagged = Data(sig + ihdr + chunk("iCCP", Array("metadata".utf8)) + idat + iend)
precondition(LAMReportPNG.criticalChunks(tagged) == out)
precondition(LAMReportPNG.criticalChunks(Data(sig + ihdr + chunk("ABCD", []) + idat + iend)) == nil)
precondition(LAMReportPNG.criticalChunks(out.dropLast()) == nil)
precondition(LAMReportPNG.criticalChunks(out + Data([0])) == nil)
let gray = chunk("IHDR", [0,0,0,1, 0,0,0,1, 8,0,0,0,0])
precondition(LAMReportPNG.criticalChunks(Data(sig + gray + idat + iend)) == nil)
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text("import Foundation\n" + helper + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_mock_relay_response_and_exact_proof_envelope(self):
        model = REPORT.split("// MARK: - Bounded local report draft (Foundation-only fixture)")[1]
        model = model.split("#if LAM_BUG_RELAY_PILOT")[0]
        fixture = r"""
let device = "0123456789abcdef0123456789abcdef"
let reportID = "7e0f7506-dbed-4800-9e6f-f419e339fd7a"
let digest = String(repeating: "a", count: 64)
let stamp = "1790000000"
let bytes = LAMReportTextDelivery.canonical(timestamp: stamp, device: device, id: reportID, digest: digest)
let lines = String(decoding: bytes, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
precondition(lines.map(String.init) == ["LAM-REPORT/1", "POST", "/v1/reports", stamp, device, reportID, digest])
precondition(LAMReportRelayVerdict.classify(httpStatus: 200, status: "sent") == .confirmed)
precondition(LAMReportRelayVerdict.classify(httpStatus: 200, status: nil) == .unconfirmed)
precondition(LAMReportRelayVerdict.classify(httpStatus: 202, status: "sent") == .unconfirmed)
precondition(LAMReportRelayVerdict.classify(httpStatus: 503, status: "unconfirmed") == .unconfirmed)
precondition(LAMReportRelayVerdict.classify(httpStatus: 302, status: "sent") == .unconfirmed)
precondition(LAMReportRelayVerdict.classify(httpStatus: 429, status: "report_limit") == .quota)
precondition(LAMReportRelayVerdict.classify(httpStatus: 429, status: "report_limit", retryAfter: "86400") == .cooldown(seconds: 86400))
precondition(LAMReportRelayVerdict.classify(httpStatus: 429, status: "rate_limited", retryAfter: "86400") == .quota)
precondition(LAMReportRelayVerdict.classify(httpStatus: 429, status: "report_limit", retryAfter: "86401") == .quota)
precondition(LAMReportRelayVerdict.classify(httpStatus: 403, status: "reporting_blocked") == .blocked)
precondition(LAMReportRelayVerdict.classify(httpStatus: 401, status: "reporting_blocked") == .refused)
precondition(LAMReportRelayVerdict.classify(httpStatus: 401, status: "invalid_proof") == .refused)
let payload = Data(#"{"screenshots":["mock"],"description":"Brouillon"}"#.utf8)
let original = LAMReportTextDelivery(id: reportID, deviceID: device, body: payload)
var kept = LAMReportDraft()
kept.name = "Prénom"
kept.message = "Brouillon"
kept.captures = [Data([4, 5, 6])]
kept.delivery = original
let diskBytes = try PropertyListEncoder().encode(kept)
let retry = try PropertyListDecoder().decode(LAMReportDraft.self, from: diskBytes)
precondition(retry.delivery == original && retry.captures == kept.captures)
var unsent = kept
unsent.delivery = nil
unsent.beginNewReportAfterConfirmation()
precondition(unsent.message == kept.message && unsent.captures == kept.captures)
var unconfirmed = retry
unconfirmed.beginNewReportAfterConfirmation()
precondition(unconfirmed == retry && !unconfirmed.canStartAnotherReport)
var sent = retry
sent.confirmDelivery()
precondition(sent.canStartAnotherReport && sent.isValid)
precondition(sent.name.isEmpty && sent.message.isEmpty && sent.captures.isEmpty && !sent.isArmed)
precondition(sent.delivery?.id == reportID && sent.delivery?.attachmentCount == 1)
precondition(sent.delivery?.body.isEmpty == true && sent.delivery?.deviceID.isEmpty == true)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let disk = LAMReportDraftDisk(directory: directory)
defer { try? FileManager.default.removeItem(at: directory) }
var oldSent = retry
oldSent.delivery?.confirmed = true
try disk.write(oldSent)
let migrated = try disk.read()
precondition(migrated == sent)
let onDisk = try PropertyListDecoder().decode(LAMReportDraft.self, from: Data(contentsOf: disk.file))
precondition(onDisk == migrated)
try disk.write(retry)
let restored = try disk.read()
precondition(restored == retry)
sent.beginNewReportAfterConfirmation()
precondition(sent.isEmpty && sent.shouldCaptureOnShake)
precondition(sent.capture(Data([7, 8, 9]), triggeredByShake: true))
precondition(sent.captures == [Data([7, 8, 9])])
"""

        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text("import Foundation\n" + model + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_local_draft_does_not_replace_first_capture_and_round_trips(self):
        parts = REPORT.split("// MARK: - Bounded local report draft (Foundation-only fixture)")[1]
        model = parts.split("#if LAM_BUG_RELAY_PILOT")[0]
        fixture = r"""
var value = LAMReportDraft()
precondition(value.relayDescription == nil)
var reportContent = LAMReportDraft()
reportContent.name = "Nom seulement"
reportContent.message = " \n  "
precondition(reportContent.relayDescription == nil)
reportContent.captures = [Data([1])]
precondition(reportContent.relayDescription == "Capture jointe, sans description.")
reportContent.message = "Le bouton ne marche pas"
precondition(reportContent.relayDescription == reportContent.message)
reportContent.removeCapture(at: 0)
precondition(reportContent.captures.isEmpty && reportContent.message == "Le bouton ne marche pas")
precondition(reportContent.armCapture())
let replacement = Data([9, 8, 7])
precondition(reportContent.capture(replacement, triggeredByShake: true))
precondition(reportContent.captures == [replacement] && !reportContent.isArmed)
let first = Data([1, 2, 3])
let second = Data([4, 5, 6])
precondition(value.shouldCaptureOnShake)
precondition(!value.capture(nil, triggeredByShake: true))
precondition(value.capture(first, triggeredByShake: true))
value.name = "Prénom"
value.message = "Brouillon"
precondition(!value.shouldCaptureOnShake)
precondition(!value.capture(second, triggeredByShake: true))
precondition(value.armCapture())
precondition(!value.capture(second, triggeredByShake: false))
precondition(!value.capture(Data(repeating: 65, count: LAMReportDraft.maxCaptureBytes + 1), triggeredByShake: true))
precondition(value.isArmed)
precondition(value.capture(second, triggeredByShake: true))
precondition(value.captures == [first, second])
precondition(!value.isArmed && !value.armCapture() && value.isValid)
precondition(LAMReportDraft.bounded("éé", characters: 2, bytes: 3) == "é")
let encoded = try PropertyListEncoder().encode(value)
let roundTrip = try PropertyListDecoder().decode(LAMReportDraft.self, from: encoded)
precondition(roundTrip == value)
#if canImport(Darwin)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let disk = LAMReportDraftDisk(directory: directory)
func draftStage<T>(_ label: String, _ operation: () throws -> T) -> T {
    do { return try operation() }
    catch {
        let failure = error as NSError
        fatalError("report draft stage: \(label), Foundation code: \(failure.code)")
    }
}
let notYetWritten = draftStage("read-missing", disk.read)
precondition(notYetWritten.isEmpty)
draftStage("write", { try disk.write(value) })
let restored = draftStage("read-saved", disk.read)
precondition(restored == value)
let excluded = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
precondition(excluded == true)
draftStage("clear-saved", disk.clear)
draftStage("clear-missing", disk.clear)
let erased = draftStage("read-cleared", disk.read)
precondition(erased.isEmpty)
try FileManager.default.removeItem(at: directory)
#endif
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text("import Foundation\n" + model + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_one_deliberate_shake_rejects_small_motion_and_repeats(self):
        timing = REPORT.split("// MARK: - Deliberate shake fixture (Swift without UIKit)")[1].split("// MARK: - Outgoing PNG (Foundation-only fixture)")[0]
        fixture = r"""
func verify(_ name: String, _ points: [(Double, Double, Double, Double)], _ expected: [Double]) {
    var detector = LAMSingleShake()
    let found = points.compactMap { sample -> Double? in
        let (t, x, y, z) = sample
        return detector.observe(x: x, y: y, z: z, at: t) ? t : nil
    }
    precondition(found == expected, name)
}
verify("one deliberate shake opens once", [(0, 0.1, 0, 0), (0.04, 1.35, 0, 0), (0.17, -1.16, 0, 0), (0.29, 1.43, 0, 0), (0.4, -1.4, 0, 0)], [0.17])
verify("walking is ignored", [(0, 0.75, 0, 0), (0.1, -0.86, 0, 0), (0.22, 0.96, 0, 0), (0.34, -0.99, 0, 0), (0.47, 0.72, 0, 0)], [])
verify("solitary bump ignored", [(0, 1.4, 0, 0), (0.1, 0.15, 0, 0), (0.22, 0, 0, 0), (0.38, 0.22, 0, 0), (0.52, 0.1, 0, 0)], [])
verify("no opposite impulse on original axis", [(0, 1.35, 0, 0), (0.12, 0, -1.41, 0), (0.22, 0, 1.45, 0), (0.34, 0, 0, 1.7)], [])
verify("stale and out-of-order samples cannot trigger", [(0, 0, 0, 1.35), (0, 0, 0, -1.28), (-0.1, 0, 0, -1.3), (0.34, 0, 0, -1.42), (0.48, 0, 0, 0)], [])
verify("reopening waits until cooldown and real quiet", [(0, 1.29, 0, 0), (0.12, -1.21, 0, 0), (0.24, 1.3, 0, 0), (0.39, -1.3, 0, 0), (0.54, 1.3, 0, 0), (0.69, -1.3, 0, 0), (0.84, 1.3, 0, 0), (0.99, -1.3, 0, 0), (1.14, 1.3, 0, 0), (1.29, -1.3, 0, 0), (1.44, 1.3, 0, 0), (1.59, -1.3, 0, 0), (1.74, 1.3, 0, 0), (1.88, -1.3, 0, 0), (2.07, 0, 0, 0), (2.14, 0, 0, 0), (2.24, 0, 1.26, 0), (2.36, 0, -1.2, 0)], [0.12, 2.36])
var resetOnInactive = LAMSingleShake()
precondition(!resetOnInactive.observe(x: 1.4, y: 0, z: 0, at: 0))
resetOnInactive.reset()
precondition(!resetOnInactive.observe(x: -1.4, y: 0, z: 0, at: 0.14))
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text(timing + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)


if __name__ == "__main__":
    unittest.main()
