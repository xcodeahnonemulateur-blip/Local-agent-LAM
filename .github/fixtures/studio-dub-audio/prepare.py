"""Generate deterministic synthetic cues; use an actual installed OS voice, never a remote API."""
from pathlib import Path
import subprocess
import sys
import tempfile


def swift(root, output):
    studio = (root / "Views/MotionDesignStudioView.swift").read_text()
    pipeline = (root / "Services/LiveSpeechTranslationPipeline.swift").read_text()
    whisper = (root / "Services/WhisperService.swift").read_text()
    assert pipeline.count("final class LiveWhisperTranscriber {") == 1
    assert whisper.count("func whisperIsNonSpeechAnnotation(") == 1
    headers = """import Foundation
import Darwin
import whisper
// The production downloader is not available in the test. The actual engine discovers
// the verified bundled weight the same way it does when launching an offline session.
enum SarahEnginePackInstaller { static let speechURL: URL? = nil }
"""
    output.write_text(headers + "\n" + studio + "\n" +
                      pipeline[pipeline.index("final class LiveWhisperTranscriber {"):] +
                      "\n" + whisper[whisper.index("func whisperIsNonSpeechAnnotation("):] + "\n" +
                      Path(__file__).with_name("SimulatorProbe.swift").read_text())


def audio(output):
    listing = subprocess.check_output(["say", "-v", "?"], text=True)
    voices = {}
    for locale in ("fr_FR", "he_IL"):
        voices[locale] = next((line.split(" " + locale, 1)[0].strip()
                              for line in listing.splitlines() if (" " + locale + " ") in line), "")
    assert all(voices.values()), f"Missing installed fixture voice: {voices}"
    cues = [(3, "fr_FR", "Bonjour à toutes et à tous. Voici notre reportage."),
            (26, "he_IL", "אני הולכת ברגל"),
            (46, "he_IL", "תודה רבה"),
            (66, "he_IL", "לילה טוב")]
    with tempfile.TemporaryDirectory() as tmp:
        args = ["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=gray:s=480x270:r=12"]
        for i, (_, locale, sentence) in enumerate(cues):
            path = str(Path(tmp) / f"voice-{i}.aiff")
            subprocess.run(["say", "-v", voices[locale], "-r", "140", "-o", path, sentence], check=True)
            args += ["-i", path]
        filters = [f"[{i+1}:a]aformat=channel_layouts=mono,adelay={at*1000}:all=1[a{i}]"
                   for i, (at, _, _) in enumerate(cues)]
        filters += ["".join(f"[a{i}]" for i in range(len(cues))) +
                    f"amix=inputs={len(cues)}:duration=longest:normalize=0,apad[out]"]
        args += ["-filter_complex", ";".join(filters), "-map", "0:v", "-map", "[out]",
                 "-t", "74", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
                 "-ac", "1", "-ar", "48000", "-movflags", "+faststart", str(output)]
        subprocess.run(args, check=True)


if sys.argv[1] == "swift":
    swift(Path(sys.argv[2]), Path(sys.argv[3]))
elif sys.argv[1] == "audio":
    audio(Path(sys.argv[2]))
else:
    raise SystemExit("unknown mode")
