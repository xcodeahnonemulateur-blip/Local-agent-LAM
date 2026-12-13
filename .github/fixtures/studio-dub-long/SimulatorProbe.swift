
// Concatenated after the unmodified production Studio source, for access to private types.
// This temporary app has no microphone permission and contains no model downloader or network client.
// The integration probe uses SRT + the production exact dictionary; no Whisper or OCR claim.
final class LiveWhisperTranscriber {
    static let isAvailable = false
    static let shared = LiveWhisperTranscriber()
    func transcribe(_ samples: [Float], language: String?) async -> String? { nil }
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
            guard let fixture = Bundle.main.url(forResource: "original", withExtension: "mp4"),
                  let subtitles = Bundle.main.url(forResource: "phrases", withExtension: "srt")
            else { throw Failure(detail: "Fixtures missing") }
            let local = try MotionLocalFiles.copyMovie(fixture)
            stage = "srt"
            var cues = try await MotionDubAnalysis.read(local, mode: .automatic, subtitles: subtitles, start: 5)
            guard cues.count == 3, cues.map(\.start) == [6.0, 970.0, 1935.0],
                  cues.map(\.hebrew) == ["תודה", "כן", "תודה"] else { throw Failure(detail: "Wrong timed Hebrew lines") }
            stage = "offline_translation"
            for index in cues.indices {
                guard let result = await TranslationEngine.shared.translateDetailed(
                    text: cues[index].hebrew, sourceLang: "he", targetLang: .french,
                    quality: .best, allowModelDownload: false
                ), result.engine != .none else { throw Failure(detail: "No offline translation") }
                cues[index].french = result.text
            }
            guard cues.map({ $0.french.lowercased() }) == ["merci", "oui", "merci"]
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
            guard abs(duration - 1939) < 0.15, video.count == 1, audio.count == 1
            else { throw Failure(detail: "Unexpected length or missing output track") }
            let target = folder.appendingPathComponent("verified-dub.mp4")
            try FileManager.default.copyItem(at: output, to: target)
            outcome = Result(passed: true, stage: stage, detail: "32:19 MP4; three timed lines at 0:06, 16:10 and 32:15; French voice " + voice.name)
        } catch {
            outcome = Result(passed: false, stage: stage, detail: error.localizedDescription)
        }
        if let json = try? JSONEncoder().encode(outcome) { try? json.write(to: resultURL, options: .atomic) }
    }
}
