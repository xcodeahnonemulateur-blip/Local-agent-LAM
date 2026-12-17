#!/usr/bin/env python3
"""Check integration without resetting navigation or changing speech languages."""
from pathlib import Path
from unittest import TestCase, main

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"

class AppLanguage(TestCase):
    def test_both_runtimes_share_locale_and_layout_ownership(self):
        src = (APP / "SarahIAApp.swift").read_text()
        for root in ("ContentView", "LAMLegacyHomeView"):
            self.assertIn(f"let home = {root}(showsAppearanceOnLaunch: isNormalLaunch, existingInstallation: existingInstallation)", src)
        self.assertEqual(src.count("LAMAppearanceRoot(content: LAMAppLanguageRoot(LAMStudioIncomingHost(content: home)))"), 2)
        self.assertIn('static let storageKey = "lam.ui.language"', src)
        self.assertIn(r'.environment(\.locale, language.localization.map', src)
        self.assertIn(r'.environment(\.layoutDirection, language == .system ? systemDirection : language.direction)', src)
        self.assertIn('self == .he || self == .ur ? .rightToLeft : .leftToRight', src)
        wrapper = src.split("struct LAMAppLanguageRoot<", 1)[1]
        self.assertNotIn(".id(", wrapper, "Changing app language must not reset the view tree.")

    def test_language_row_and_uikit_composer(self):
        settings = (APP / "Views/SettingsView.swift").read_text()
        legacy = (APP / "Views/LAMLegacyHomeView.swift").read_text()
        self.assertIn('icon: "globe"', settings)
        self.assertIn('LAMSettingsRow(title: "Langue", icon: "globe"', legacy)
        for src in (settings, legacy):
            self.assertIn('lam.settings.language', src)
        composer = (APP / "Views/MessageBar.swift").read_text()
        self.assertIn('LAMAppLanguage.text("Demander à %@...", locale: appLocale)', composer)
        self.assertIn('left: isRTL ? 54 : 15', composer)

if __name__ == "__main__":
    main()
