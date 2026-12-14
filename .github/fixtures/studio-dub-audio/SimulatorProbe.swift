private enum AudioProbeTrace {
    private static let lock = NSLock()
    static func record(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("audio-stages.txt")
        let data = Data((message + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}

@main
struct StudioDubProbe: App {
    var body: some Scene {
        WindowGroup {
            Text("Studio vidéo – vérification").task { await Probe.run() }
        }
    }
}

@MainActor
private enum Probe {
    struct Result: Codable {
        var passed: Bool
        var stage: String
        var detail: String
    }
    struct Failure: LocalizedError {
        let detail: String
        var errorDescription: String? { detail }
    }

    static func run() async {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let resultURL = folder.appendingPathComponent("result.json")
        guard !FileManager.default.fileExists(atPath: resultURL.path) else { return }
        var stage = "import"
        let outcome: Result
        do {
            guard let fixture = Bundle.main.url(forResource: "original", withExtension: "mp4")
            else { throw Failure(detail: "Fixture missing") }
            let local = try MotionLocalFiles.copyMovie(fixture)
            stage = "offline_whisper_audio"
            guard LiveWhisperTranscriber.isAvailable else { throw Failure(detail: "Bundled Whisper model not detected") }
            var cues = try await MotionDubAnalysis.read(local, mode: .audio, subtitles: nil)
            let expected = [26.0, 46.0, 66.0]
            guard cues.count == 3, zip(cues.map(\.start), expected).allSatisfy({ abs($0.0 - $0.1) <= 1 }),
                  cues.allSatisfy({ $0.source == "Whisper local" })
            else { throw Failure(detail: "Unexpected audio cues: " + cues.map { "\($0.start) \($0.hebrew)" }.joined(separator: " / ")) }
            let recognition = cues.map { "\($0.start) \($0.hebrew)" }.joined(separator: " / ")
            try Data(recognition.utf8).write(to: folder.appendingPathComponent("recognition.txt"), options: .atomic)
            stage = "offline_translation"
            for index in cues.indices {
                guard let result = await TranslationEngine.shared.translateDetailed(
                    text: cues[index].hebrew, sourceLang: "he", targetLang: .french,
                    quality: .best, allowModelDownload: false
                ), result.engine != .none else { throw Failure(detail: "No offline translation for \(cues[index].hebrew)") }
                cues[index].french = result.text
            }
            guard cues.map({ $0.french.lowercased().replacingOccurrences(of: "'", with: "’") }) == ["je vais à pied", "merci beaucoup", "bonne nuit"]
            else { throw Failure(detail: "Wrong French: " + cues.map(\.french).joined(separator: " / ")) }
            stage = "installed_voice"
            guard let voice = MotionDesignExporter.frenchVoice(voiceID: "") else {
                throw Failure(detail: "No installed French iOS voice in this simulator")
            }
            stage = "mp4_export"
            let output = try await MotionDesignExporter.renderDub(input: local, cues: cues, volume: 0.19,
                                                                  voiceID: voice.identifier)
            stage = "decoded_mp4"
            let exported = AVURLAsset(url: output)
            let duration = try await exported.load(.duration).seconds
            let video = try await exported.loadTracks(withMediaType: .video)
            let audio = try await exported.loadTracks(withMediaType: .audio)
            guard abs(duration - 74) < 0.15, video.count == 1, audio.count == 1
            else { throw Failure(detail: "Unexpected length or missing output track") }
            let target = folder.appendingPathComponent("verified-dub.mp4")
            try FileManager.default.copyItem(at: output, to: target)
            outcome = Result(passed: true, stage: stage, detail: "74s MP4; three Whisper cues, no dubbing of French or Arabic controls; " + recognition + "; French voice " + voice.name)
        } catch {
            outcome = Result(passed: false, stage: stage, detail: error.localizedDescription)
        }
        if let json = try? JSONEncoder().encode(outcome) { try? json.write(to: resultURL, options: .atomic) }
    }
}
