#!/usr/bin/env python3
"""Check the real Watch lesson and MIDI routing independently of Apple hardware."""
from pathlib import Path
import re
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
BRIDGE = (ROOT / "SarahIA/Services/SarahWatchBridge.swift").read_text()
WATCH = (ROOT / "SarahiaWatch/SarahiaWatchApp.swift").read_text()
PICKER = (ROOT / "SarahIA/Views/SettingsView.swift").read_text()
INFO = (ROOT / "SarahIA/Info.plist").read_text()


class PianoLiveTests(unittest.TestCase):
    def test_native_midi_starts_and_stops_in_isolation(self):
        for name in ("MIDIInputPortCreateWithProtocol", "MIDIPortConnectSource", "MIDIPortDispose",
                     "MIDIClientDispose", "MIDIEventPacketNext", "self.token == request"):
            self.assertIn(name, BRIDGE)
        self.assertIn('if type == "piano.start"', BRIDGE)
        self.assertIn("self.pianoInput.stop(token: token)", BRIDGE)
        self.assertIn("CABTMIDICentralViewController()", PICKER)
        self.assertIn("NSBluetoothAlwaysUsageDescription", INFO)
        self.assertIn('mode"] as? String == "translate"', BRIDGE)

    def test_watch_uses_real_notes_and_rejects_stale_frames(self):
        piano = WATCH.split("private struct WatchPianoView", 1)[1].split("private struct WatchAgentsView", 1)[0]
        self.assertNotIn("Aperçu : MIDI non connecté", piano)
        self.assertNotIn('Button("Note suivante")', piano)
        self.assertIn(".onReceive(link.pianoNotes)", piano)
        self.assertIn(".onDisappear { link.stopPiano() }", piano)
        self.assertIn('message["pianoID"] as? String == id.uuidString', WATCH)
        self.assertIn('packet > pianoPacket', WATCH)
        self.assertIn('pianoID = nil', WATCH)
        self.assertIn('type": "piano.stop"', WATCH)

    def test_production_note_parser_and_lesson(self):
        swift = shutil.which("swift")
        if not swift:
            self.skipTest("Apple or portable Swift is needed to execute production logic")
        note = re.search(r"private func pianoNoteOn.*?\n}", BRIDGE, re.S).group(0)
        lesson = re.search(r"private struct WatchPianoLesson.*?\n}", WATCH, re.S).group(0)
        test = r'''
precondition(pianoNoteOn(0x20903c64) == 60)
precondition(pianoNoteOn(0x23913e40) == 62) // group 3, MIDI channel 2
precondition(pianoNoteOn(0x20803c64) == nil) // explicit note-off
precondition(pianoNoteOn(0x20903c00) == nil) // zero-velocity note-off
precondition(pianoNoteOn(0x2090bc64) == nil) // malformed pitch
precondition(pianoNoteOn(0x20903c80) == nil) // malformed velocity
precondition(pianoNoteOn(0x30903c64) == nil) // not a MIDI 1 channel-voice message
precondition(pianoNoteOn(0x20B03c64) == nil) // control change
var lesson = WatchPianoLesson()
precondition(lesson.target == 60)
lesson.play(72) // right name, wrong octave
precondition(!lesson.correct && lesson.target == 60)
lesson.play(62)
precondition(!lesson.correct && lesson.target == 60)
lesson.play(60)
precondition(lesson.correct && lesson.target == 62)
lesson.play(62)
precondition(lesson.correct && lesson.target == 64)
lesson.play(64)
precondition(lesson.correct && lesson.target == 60)
lesson.play(-1)
precondition(lesson.played == 64 && lesson.target == 60)
precondition(WatchPianoLesson.name(60) == "Do (C) 4")
'''
        subprocess.run([swift, "-"], input=note+"\n"+lesson+"\n"+test, text=True, check=True)


if __name__ == "__main__":
    unittest.main()
