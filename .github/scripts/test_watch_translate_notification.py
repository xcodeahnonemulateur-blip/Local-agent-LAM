#!/usr/bin/env python3
"""Source contract only: no iOS notification or Watch transport is simulated."""
import json
import struct
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
BRIDGE = (ROOT / "Services/SarahWatchBridge.swift").read_text()
MODERN = (ROOT / "ContentView.swift").read_text()
LEGACY = (ROOT / "Views/LAMLegacyHomeView.swift").read_text()
ASSET = ROOT / "Assets.xcassets/WatchTranslateNotice.imageset"


class WatchNotificationContract(unittest.TestCase):
    def test_artwork_is_a_small_ios_asset(self):
        image = json.loads((ASSET / "Contents.json").read_text())["images"][0]
        png = (ASSET / image["filename"]).read_bytes()
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">II", png[16:24]), (256, 256))
        self.assertLess(len(png), 100_000)

    def test_notification_renders_with_plain_text_fallback(self):
        start = BRIDGE.index("private func watchNoticeImage")
        end = BRIDGE.index("private func readinessReply")
        notice = BRIDGE[start:end]
        for marker in ('UIImage(named: "WatchTranslateNotice")', "UUID().uuidString",
                       "return nil // A text-only notification", "content.attachments = [watchImage]",
                       'content.title = "Translate Live"', "Ta montre est prête.",
                       '"sessionStartedAt": sessionAt', "settings.lockScreenSetting == .enabled",
                       "UIApplication.shared.applicationState != .active"):
            self.assertIn(marker, notice)
        self.assertNotIn(".critical", notice)

    def test_tap_navigates_without_starting_phone_audio(self):
        tap = BRIDGE[BRIDGE.index("func resumeTranslationFromNotification"):
                     BRIDGE.index("func resumePendingNotification")]
        for marker in ("sessionAt > suppressedLaunchAt", "sent > lastNotificationTapAt",
                       "pendingNotification = info", "removeLaunchNotice()",
                       '"watchNotificationTap": true'):
            self.assertIn(marker, tap)
        for marker in (".startFromWatch(", ".startFromPhone(", ".sendMessage(", ".setActive("):
            self.assertNotIn(marker, tap)
        self.assertIn('notice.userInfo?["watchNotificationTap"]', MODERN)
        # A Watch notification takes precedence over startup installer/appearance UI.
        handler = MODERN.split("publisher(for: .sarahPresentLiveTranslation)", 1)[1].split(".onReceive(", 1)[0]
        self.assertIn("openedWatchNotification = true", handler)
        for dismiss in ("showAppearancePrompt = false", "showEngineInstaller = false"):
            self.assertIn(dismiss, handler)
        startup = MODERN.split("DispatchQueue.main.asyncAfter(deadline: .now() + 1.35)", 1)[1].split(
            "startupEngineDecisionResolved = true", 1
        )[0]
        self.assertIn("!openedWatchNotification", startup)
        self.assertIn("!LiveTranslationSession.shared.isActive", startup)
        self.assertLess(startup.index("!openedWatchNotification"), startup.index("showEngineInstaller = true"))
        self.assertIn("guard fromWatchNotice ||", LEGACY)


if __name__ == "__main__":
    unittest.main()
