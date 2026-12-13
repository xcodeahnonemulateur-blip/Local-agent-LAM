#!/usr/bin/env python3
"""Unsigned audit: synthetic Hebrew PCM through real Live translation, not a Watch hardware test."""
import json
import os
from pathlib import Path
import subprocess as sp
import sys
import time
import unicodedata
import wave

ROOT = Path(__file__).resolve().parents[2]
REPORT = Path(os.environ.get("LAM_SIM_ARTIFACTS", "live-hebrew-fixture")).resolve()
PHRASES = [("אני הולכת ברגל", "à pied", "en voiture"),
           ("אני במכונית", "en voiture", "à pied")]

def cmd(*args, timeout=160, **kwargs):
    return sp.run([str(x) for x in args], check=True, timeout=timeout, text=True, **kwargs)

def sim(*args, **kwargs):
    return cmd("xcrun", "simctl", *args, **kwargs)

def patch():
    f = ROOT / "SarahIA/SarahIA/Services/LiveTranslationSession.swift"
    s = f.read_text()
    old = "        observeScreenAndAudioEvents()\n    }"
    assert s.count(old) == 1
    s = s.replace(old, r'''        observeScreenAndAudioEvents()
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "lamLivePCMFixture") {
            DispatchQueue.main.async { [weak self] in self?.installQAWatchPCMFixture() }
        }
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private func installQAWatchPCMFixture() {
        let docs = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let signal = docs.appendingPathComponent("qa-hebrew-input.pcm")
        _ = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self,
                  let bytes = try? Data(contentsOf: signal), !bytes.isEmpty else { return }
            try? FileManager.default.removeItem(at: signal)
            Task { @MainActor in
                self.stop(notifyWatch: false)
                self.setLanguages(.init(sourceLanguage: "he", targetLanguage: "fr", isVoiceEnabled: false))
                let startIndex = self.items.count
                self.startFromWatch()
                var attempts = 0
                while !self.pipeline.isRecognitionReady && attempts < 120 {
                    attempts += 1
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                let ready = self.pipeline.isRecognitionReady
                var consumed = 0
                if ready {
                    for start in stride(from: 0, to: bytes.count, by: 2_560) {
                        var packet = Data([0x53, 0x41, 0x52, 0x31])
                        packet.append(bytes.subdata(in: start..<min(start + 2_560, bytes.count)))
                        if self.ingestWatchPCM(packet) == .consumed { consumed += 1 }
                        try? await Task.sleep(nanoseconds: 45_000_000)
                    }
                }
                var rows: [[String: String]] = []
                for _ in 0..<90 {
                    rows = self.items.dropFirst(startIndex)
                        .filter { $0.isSpeech && $0.isFinal && $0.originalLanguage == "he" }
                        .map { ["recognized": $0.originalText, "translated": $0.translatedText] }
                    if rows.contains(where: {
                        let t = ($0["translated"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        return !t.isEmpty && t != "…" && !t.hasPrefix("Téléchargement")
                    }) { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                let result: [String: Any] = ["ready": ready, "consumed": consumed, "rows": rows,
                                            "source": self.microphoneSource.rawValue]
                if let json = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
                    try? json.write(to: docs.appendingPathComponent("qa-hebrew-result.json"), options: .atomic)
                }
                self.stop(notifyWatch: false)
            }
        }
    }
    #endif''')
    f.write_text(s)
    root = ROOT / "SarahIA/SarahIA/SarahIAApp.swift"
    rs = root.read_text()
    anchor = "        if #available(iOS 16.2, *) {\n            hostingController ="
    assert rs.count(anchor) == 1
    # Retain this session in DEBUG even if installer/View has not mounted yet.
    rs = rs.replace(anchor, '''        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "lamLivePCMFixture") { _ = LiveTranslationSession.shared }
        #endif
'''+anchor)
    root.write_text(rs)

def prepare():
    REPORT.mkdir(exist_ok=True, parents=True)
    listing = cmd("say", "-v", "?", capture_output=True).stdout
    voice = next((line.split(" he_IL", 1)[0].strip() for line in listing.splitlines() if " he_IL" in line), "")
    if not voice:
        raise RuntimeError("Runner macOS sans voix hébraïque locale ; aucun test audio effectué")
    for number, (phrase, _, _) in enumerate(PHRASES):
        wav = REPORT / f"fixture-{number}.wav"
        aiff = REPORT / f"fixture-{number}.aiff"
        cmd("say", "-v", voice, "-r", 140, "-o", aiff, phrase)
        cmd("afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff, wav)
        with wave.open(str(wav), "rb") as f:
            assert (f.getframerate(), f.getsampwidth(), f.getnchannels()) == (16000, 2, 1)
            assert f.getnframes() > 9000
            raw = f.readframes(f.getnframes())
            assert any(raw), "Silent fixture"
        (REPORT / f"phrase-{number}.pcm").write_bytes(raw + bytes(3 * 32000))
    print("Deux phrases hébraïques synthétiques ont été préparées localement.")

def norm(s):
    return unicodedata.normalize("NFC", s.lower()).replace("’", "'")

def test():
    inv = json.loads(sim("list", "devices", "available", "-j", capture_output=True).stdout)
    choices = [(runtime, d) for runtime, entries in inv["devices"].items() if ".iOS-" in runtime
               for d in entries if d.get("isAvailable") and d.get("name", "").startswith("iPhone")]
    if not choices: raise RuntimeError("Aucun simulateur iPhone disponible.")
    runtime, device = next((r, d) for r, d in choices if d.get("name") == "iPhone 14") if any(
        d.get("name") == "iPhone 14" for _, d in choices) else choices[0]
    udid = device["udid"]
    app = "com.localagentllm.apple"
    app_path = os.environ["APP_PATH"]
    passes = []
    try:
        if device["state"] != "Booted": sim("boot", udid)
        sim("bootstatus", udid, "-b", timeout=380)
        sim("install", udid, app_path)
        data = Path(sim("get_app_container", udid, app, "data", capture_output=True).stdout.strip()) / "Documents"
        data.mkdir(exist_ok=True)
        for i, (_, wanted, forbidden) in enumerate(PHRASES):
            out = data / "qa-hebrew-result.json"
            out.unlink(missing_ok=True)
            signal = data / "qa-hebrew-input.pending"
            signal.write_bytes((REPORT / f"phrase-{i}.pcm").read_bytes())
            signal.replace(data / "qa-hebrew-input.pcm")
            if i == 0: sim("launch", udid, app, "-lamLivePCMFixture", "YES")
            deadline = time.monotonic() + 120
            while not out.exists() and time.monotonic() < deadline: time.sleep(1)
            if not out.exists(): raise RuntimeError("Le pipeline natif n'a produit aucun résultat de diagnostic.")
            data_bytes = out.read_bytes()
            (REPORT / f"qa-hebrew-result-{i}.json").write_bytes(data_bytes)
            r = json.loads(data_bytes)
            translated = [norm(x["translated"]) for x in r["rows"]]
            passed = (r["ready"] and r["consumed"] > 0 and r["source"] == "Apple Watch"
                      and any(wanted in x for x in translated) and not any(forbidden in x for x in translated))
            print(f"{device['name']} {runtime}: fixture {i+1}, reçu={r['consumed']}, traduction attendue={passed}", flush=True)
            print(json.dumps(r, ensure_ascii=False))
            passes.append(passed)
    finally:
        try: sim("shutdown", udid)
        except (OSError, sp.SubprocessError): pass
    return 0 if all(passes) and len(passes) == 2 else 1

if __name__ == "__main__":
    action = sys.argv[1]
    result = {"patch": patch, "prepare": prepare, "test": test}[action]()
    raise SystemExit(result or 0)
