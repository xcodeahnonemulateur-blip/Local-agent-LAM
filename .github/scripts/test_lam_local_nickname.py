#!/usr/bin/env python3
"""Source contracts plus Swift sanitizer fixture when swiftc is available."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
MESSAGE = (APP / "Views/MessageList.swift").read_text()


class NicknameTests(unittest.TestCase):
    def test_onboarding_is_once_and_independent_from_guide(self):
        welcome = MESSAGE.split("struct LAMChatWelcomeView:", 1)[1].split("enum LAMLocalNickname", 1)[0]
        self.assertIn("if nickname.shouldAsk", welcome)
        self.assertIn('Text("Comment je t’appelle ?")', welcome)
        self.assertIn("LAMNicknameEditor(onSave:", welcome)
        self.assertIn("onCancel: { nickname.skip() }", welcome)
        self.assertIn('"lam.nickname.skip"', welcome)
        self.assertIn("Text(verbatim:", welcome)
        self.assertIn("onAskAboutAgents()", welcome)
        self.assertIn("guideResolved = true", welcome)
        self.assertNotIn(".onAppear", welcome.split("private var nicknameCard", 1)[0])
        session = MESSAGE.split("private final class LAMLocalNicknameStore:", 1)[1]
        self.assertIn("value == nil && !resolved", session)
        self.assertIn("lam.nickname.resolved.v2", session)
        update = session.split("func update(_ value:", 1)[1].split("struct LAMNicknameEditor", 1)[0]
        self.assertLess(update.index("LAMLocalNickname.store(value)"), update.index("skip()"))

    def test_local_store_and_both_settings_routes(self):
        self.assertIn("kSecAttrAccessibleWhenUnlockedThisDeviceOnly", MESSAGE)
        self.assertIn("kSecAttrSynchronizable as String: false", MESSAGE)
        self.assertIn("SecItemDelete", MESSAGE)
        self.assertIn("nickname.update(nil)", MESSAGE)
        self.assertNotRegex(MESSAGE, r"URLSession|SpeechManager\.shared\.speak.*nickname")
        for path in ("SettingsView.swift", "LAMLegacyHomeView.swift"):
            settings = (APP / "Views" / path).read_text()
            self.assertIn("LAMNicknameSettingsView()", settings, path)
            self.assertIn('"lam.settings.nickname"', settings, path)

    def test_translations_have_matching_keys_and_one_interpolation(self):
        for locale in ("en", "es", "fr", "he", "ur"):
            text = (APP / (locale + ".lproj") / "Localizable.strings").read_text()
            self.assertEqual(len(re.findall(r'^"Prénom ou pseudo" = "', text, re.M)), 1, locale)
            self.assertIn('"Comment je t’appelle ?" = "', text, locale)
            greeting = re.search(r'^"Bonjour, %@ !" = "([^"]+)"', text, re.M)
            self.assertIsNotNone(greeting, locale)
            self.assertEqual(greeting[1].count("%@"), 1, locale)

    @unittest.skipUnless(shutil.which("swiftc"), "swiftc non disponible")
    def test_swift_sanitizer(self):
        model = MESSAGE.split("enum LAMLocalNickname {", 1)[1].split("private static var query:", 1)[0]
        runtime = 'import Foundation\n' + 'enum LAMLocalNickname {' + model + '}\n'
        fixture = r'''
precondition(LAMLocalNickname.sanitize("   Yoel \n Cohen   ") == "Yoel Cohen")
precondition(LAMLocalNickname.sanitize("Éloïse d’Ami") == "Éloïse d’Ami")
precondition(LAMLocalNickname.sanitize("יואל") == "יואל")
precondition(LAMLocalNickname.sanitize("\u{202E}%%[Yoel]\u{0000}") == "Yoel")
precondition(LAMLocalNickname.sanitize(" %%% ") == nil)
precondition(LAMLocalNickname.sanitize(String(repeating: "abc", count: 100))?.count == 32)
'''
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            main = folder / "main.swift"
            exe = folder / "nickname-fixture"
            main.write_text(runtime + fixture)
            subprocess.run(["swiftc", str(main), "-o", str(exe)], check=True)
            subprocess.run([str(exe)], check=True)


if __name__ == "__main__":
    unittest.main()
