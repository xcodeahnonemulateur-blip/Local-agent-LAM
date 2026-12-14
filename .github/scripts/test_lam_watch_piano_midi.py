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

    def test_musicxml_requires_preview_and_does_not_resolve_external_entities(self):
        for phrase in ("parser.shouldResolveExternalEntities = false",
                       "parser.externalEntityResolvingPolicy = .never", "<!ENTITY",
                       'pianoConfiguration', '"targets": score?.pitches'):
            self.assertIn(phrase, BRIDGE)
        self.assertIn('LAMPianoScore.parse(Data(contentsOf: url', PICKER)
        self.assertIn('Button("Utiliser sur la montre")', PICKER)
        self.assertIn('scoreTitle', WATCH)

    def test_production_note_parser_and_lesson(self):
        swift = shutil.which("swift")
        if not swift:
            self.skipTest("Apple or portable Swift is needed to execute production logic")
        note = re.search(r"private func pianoNoteOn.*?\n}", BRIDGE, re.S).group(0)
        lesson = re.search(r"private struct WatchPianoLesson.*?\n}", WATCH, re.S).group(0)
        parser = BRIDGE.split("enum LAMPianoScore {", 1)[1]
        parser = "enum LAMPianoScore {" + parser
        test = r'''
precondition(pianoNoteOn(0x20903c64) == 60)
precondition(pianoNoteOn(0x23913e40) == 62) // group 3, MIDI channel 2
precondition(pianoNoteOn(0x20803c64) == nil) // explicit note-off
precondition(pianoNoteOn(0x20903c00) == nil) // zero-velocity note-off
precondition(pianoNoteOn(0x2090bc64) == nil) // malformed pitch
precondition(pianoNoteOn(0x20903c80) == nil) // malformed velocity
precondition(pianoNoteOn(0x30903c64) == nil) // not a MIDI 1 channel-voice message
precondition(pianoNoteOn(0x20B03c64) == nil) // control change
private var lesson = WatchPianoLesson()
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
func verifyXML() throws {
    let source = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
    <score-partwise version="4.0"><part id="P1"><measure number="1">
    <attributes><staves>1</staves></attributes>
    <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice></note>
    <note><rest/><duration>1</duration><voice>1</voice></note>
    <note><pitch><step>D</step><alter>-1</alter><octave>4</octave></pitch><duration>1</duration><voice>1</voice></note>
    <note><pitch><step>G</step><alter>1.0</alter><octave>3</octave></pitch><duration>1</duration><voice>1</voice></note>
    </measure></part></score-partwise>
    """
    let parsed = try LAMPianoScore.parse(Data(source.utf8), title: "Test")
    precondition(parsed.title == "Test" && parsed.pitches == [60, 61, 56])
    var imported = WatchPianoLesson(pitches: parsed.pitches, isSample: false)
    imported.play(72)
    precondition(!imported.correct && imported.target == 60)
    imported.play(60)
    imported.play(61)
    imported.play(56)
    precondition(imported.finished && imported.index == 2)
    imported.play(60)
    precondition(imported.finished && imported.index == 2)
    for invalid in [source.replacingOccurrences(of: "<note><pitch>", with: "<note><chord/><pitch>"),
                    source.replacingOccurrences(of: "<staves>1", with: "<staves>2"),
                    source.replacingOccurrences(of: "<!DOCTYPE", with: "<!ENTITY"),
                    source.replacingOccurrences(of: "<alter>-1", with: "<alter>0.5"),
                    source.replacingOccurrences(of: "</measure>", with: "<barline><repeat direction='backward'/></barline></measure>")] {
        precondition((try? LAMPianoScore.parse(Data(invalid.utf8), title: "Invalide")) == nil)
    }
}
try verifyXML()
'''
        subprocess.run([swift, "-"], input="import Foundation\n#if canImport(FoundationXML)\nimport FoundationXML\n#endif\n"+note+"\n"+lesson+"\n"+parser+"\n"+test, text=True, check=True)


if __name__ == "__main__":
    unittest.main()
