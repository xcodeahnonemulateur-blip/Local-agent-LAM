"""Source-level regression checks for the Translate Live presentation handoff."""
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"


def source(path):
    return (APP / path).read_text(encoding="utf-8")


class TranslateLiveOpenTests(unittest.TestCase):
    def test_settings_skill_waits_for_the_whole_cover(self):
        settings = source("Views/SettingsView.swift")
        action = settings.split("private func openTranslateLive()", 1)[1].split(
            "private func openWebsiteStudio()", 1
        )[0]
        self.assertIn("onOpenTranslateLive()", action)
        self.assertNotIn(".post(", action)
        self.assertNotIn(".dismiss()", action)
        root = source("ContentView.swift")
        cover = root.split(".fullScreenCover(isPresented: $isShowingSettings, onDismiss:", 1)[1].split(
            ".fullScreenCover(isPresented: $showEngineInstaller)", 1
        )[0]
        completion, request = cover.split("onOpenTranslateLive:", 1)
        self.assertIn("if didRequestTranslationFromSettings", completion)
        self.assertIn(".post(name: .sarahPresentLiveTranslation", completion)
        self.assertIn("didRequestTranslationFromSettings = true", request)
        self.assertIn("isShowingSettings = false", request)
        self.assertNotIn(".post(", request)

    def test_idle_navigation_does_not_wait_or_open_microphone(self):
        chat = source("Views/ChatScreenView.swift")
        action = chat.split("private func presentContinuousTranslation(", 1)[1].split(
            "private func refreshAirPodsTranslationOffer", 1
        )[0]
        immediate, delayed = action.split("DispatchQueue.main.asyncAfter", 1)
        self.assertIn("guard !isShowingLiveTranslation", immediate)
        self.assertIn("guard needsDismissal else {\n            isShowingLiveTranslation = true", immediate)
        self.assertIn("startedOnWatch && (!session.isActive", delayed)
        for start in ("session.start(", "startPhone(", "startFromWatch("):
            self.assertNotIn(start, action)

    def test_other_launch_paths_keep_their_existing_guards(self):
        sidebar = source("Views/SidebarView.swift")
        self.assertIn(".fullScreenCover(item: $catalog, onDismiss: openPendingSkill)", sidebar)
        chat = source("Views/ChatScreenView.swift")
        self.assertIn('notice.userInfo?["watchNotificationTap"] as? Bool == true', chat)
        legacy = source("Views/LAMLegacyHomeView.swift")
        self.assertIn('accessibilityIdentifier("legacy.skills.translate")', legacy)
        live = source("Views/LiveTranslationView.swift")
        self.assertIn('else { session.startPhone(voiceEnabled: pair.isVoiceEnabled) }', live)


if __name__ == "__main__":
    unittest.main()
