"""Run the actual Swift planning and verified-file lookup code, without UIKit or network."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

app = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
src = (app / "ContentView.swift").read_text().split("final class SarahEnginePackInstaller:", 1)[1]
live = (app / "Services/LiveSpeechTranslationPipeline.swift").read_text().split("final class LiveWhisperTranscriber", 1)[1]


def part(text, start, end):
    return text[text.index(start):text.index(end, text.index(start))]


def fixture():
    return ("""import Foundation
enum LiveWhisperTranscriber {
""" + part(live, "private enum WeightTier", "private static let hardwareModel")
            + part(live, "private static func deviceTier", "private static var eligibleEnhancedTiers")
            + """}
enum SarahEnginePackInstaller {
""" + part(src, "struct Asset {", "static var memory:")
            + part(src, "private static let deviceNames:", "private static let catalog:")
            + part(src, "static func packTier", "static var tier:")
            + part(src, "static func plan(", "static let recommended:")
            + """
    static let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let recommended = [Asset(name:"chat.gguf", size:4, sha:"A"),
                              Asset(name:"speech.bin", size:3, sha:"B")]
""" + part(src, "private static func installed(", "@Published private(set) var isInstalled")
            + """
}
typealias Pack = SarahEnginePackInstaller
func check(_ id:String, _ gb:UInt64, _ enhanced:Bool, _ names:[Pack.Asset], _ size:Int64) {
    let files = Pack.plan(identifier:id, memory:gb * 1_073_741_824, enhanced:enhanced)
    precondition(files.map { $0.name } == names.map { $0.name }, id)
    precondition(files.reduce(Int64(0)) { $0 + $1.size } == size, id)
}
check("iPhone9,1",2,false,[Pack.legacyChat,Pack.liteSpeech],474890313)
check("iPhone12,1",4,true,[Pack.liteChat,Pack.liteSpeech,Pack.standardSpeech],741193144)
check("iPhone14,7",6,true,[Pack.standardChat,Pack.liteSpeech,Pack.standardSpeech],1367113848)
check("iPhone14,7",6,false,[Pack.standardChat,Pack.liteSpeech],1177028361)
check("iPhone16,1",8,true,[Pack.standardChat,Pack.liteSpeech,Pack.turboSpeech],1751069556)
check("iPhone99,1",8,true,[Pack.liteChat,Pack.liteSpeech],551107657)
func write(_ file:String,_ value:String) throws {
    try Data(value.utf8).write(to: Pack.directory.appendingPathComponent(file))
}
precondition(!Pack.ready && Pack.downloadBytes == 7)
try write("chat.gguf","GGUF")
try write("chat.gguf.verified","A")
precondition(Pack.chatURL != nil && !Pack.ready && Pack.downloadBytes == 3)
try write("speech.bin","123")
try write("speech.bin.verified","wrong")
precondition(!Pack.ready && Pack.downloadBytes == 3)
try write("speech.bin.verified","B")
precondition(Pack.ready && Pack.downloadBytes == 0)
try write("chat.gguf","oops")
precondition(!Pack.ready && Pack.downloadBytes == 4)
""")


class PackPlan(unittest.TestCase):
    def test_asset_metadata_and_migration(self):
        assets = re.findall(r'Asset\(name: "([^"]+)", size: (\d+), sha: "([a-f0-9]{64})"\)', src)
        self.assertEqual(len(set(a[0] for a in assets)), 6)
        self.assertEqual(len(set(a[2] for a in assets)), 6)
        self.assertIn("SarahEngine/ios-v0.1.1", src)
        self.assertIn("bytes == asset.size, digest == asset.sha", src)
        self.assertIn("return recommended.first", src)
        self.assertIn("UserDefaults.standard.bool(forKey: intentKey)", src)
        self.assertIn("static func plan(", fixture())

    @unittest.skipUnless(shutil.which("swift"), "Swift toolchain unavailable")
    def test_plans_and_partial_update(self):
        with tempfile.TemporaryDirectory() as work:
            program = Path(work) / "main.swift"
            program.write_text(fixture())
            subprocess.run(["swift", str(program), work], timeout=100, check=True)


if __name__ == "__main__":
    unittest.main()
