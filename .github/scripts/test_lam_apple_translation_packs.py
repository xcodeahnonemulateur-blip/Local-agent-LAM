"""Static checks for Apple-first offline translation and fallback."""
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
ENGINE = (APP / "Services/TranslationEngine.swift").read_text()
VIEW = (APP / "Views/LiveTranslationView.swift").read_text()
ROOT = (APP / "ContentView.swift").read_text()


class ApplePackTests(unittest.TestCase):
    def test_installed_apple_pack_takes_priority_over_google_and_its_cache(self):
        actual = ENGINE.split("public func translateDetailed(", 1)[1].split("// MARK: - Packs hors ligne", 1)[0]
        self.assertIn("cached.engine == .onDevice", actual)
        apple = actual.index("await translateOnDevice")
        self.assertLess(apple, actual.index("if let cached {"))
        self.assertLess(apple, actual.index("GoogleOfflineTranslator.shared.translate"))
        apple_engine = ENGINE.split("private actor OnDeviceTranslator", 1)[1]
        self.assertIn("guard status == .installed else { return nil }", apple_engine)
        self.assertIn("TranslationSession(installedSource: sourceLanguage, target: targetLanguage)", apple_engine)

    def test_apple_download_is_an_explicit_system_task_for_the_selected_pair(self):
        self.assertIn("AppleOfflineTranslationPackRow(source: pair.sourceLanguage, target: pair.targetLanguage)", VIEW)
        row = VIEW.split("private struct AppleOfflineTranslationPackRow", 1)[1]
        self.assertIn("case .downloadable:", row)
        self.assertIn("configuration = TranslationSession.Configuration(", row)
        self.assertIn(".translationTask(configuration)", row)
        self.assertIn("try await translator.prepareTranslation()", row)
        self.assertIn("Packs Apple indisponibles pour cette paire", row)

    def test_initial_preparation_covers_three_languages_without_removing_fallback(self):
        self.assertIn('prepareOfflinePacks(for: ["he", "fr", "en"])', ROOT)
        prepare = ENGINE.split("public func prepareOfflinePacks(", 1)[1].split("public var isGoogleOfflineAvailable", 1)[0]
        self.assertLess(prepare.index("case .installed"), prepare.index("GoogleOfflineTranslator.shared.prepare"))
        self.assertNotIn("delete", prepare)
        self.assertIn("OfflineTranslationAssetLoader.shared.translateOffline", ENGINE)


if __name__ == "__main__":
    unittest.main()
