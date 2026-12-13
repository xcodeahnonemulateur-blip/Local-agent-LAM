
// Concatenated after the unmodified production Studio source, for access to private types.
// This temporary app has no microphone permission and contains no model downloader or network client.
// This integration probe uses burned-in Hebrew captions and the production exact dictionary; no Whisper claim.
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
            guard let fixture = Bundle.main.url(forResource: "original", withExtension: "mp4")
            else { throw Failure(detail: "Fixture missing") }
            let local = try MotionLocalFiles.copyMovie(fixture)
            stage = "burned_in_ocr"
            var cues = try await MotionDubAnalysis.read(local, mode: .visual, subtitles: nil, start: 5)
            let expected = [6.0, 110.0, 212.0]
            guard cues.count == 3, zip(cues.map(\.start), expected).allSatisfy({ abs($0.0 - $0.1) <= 1 }),
                  cues.map(\.hebrew) == ["תודה רבה", "לילה טוב", "אני מגיע"]
            else { throw Failure(detail: "Unexpected OCR: " + cues.map { "\($0.start) \($0.hebrew)" }.joined(separator: " / ")) }
            stage = "offline_translation"
            for index in cues.indices {
                guard let result = await TranslationEngine.shared.translateDetailed(
                    text: cues[index].hebrew, sourceLang: "he", targetLang: .french,
                    quality: .best, allowModelDownload: false
                ), result.engine != .none else { throw Failure(detail: "No offline translation") }
                cues[index].french = result.text
            }
            guard cues.map({ $0.french.lowercased().replacingOccurrences(of: "'", with: "’") }) == ["merci beaucoup", "bonne nuit", "j’arrive"]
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
            guard abs(duration - 220) < 0.15, video.count == 1, audio.count == 1
            else { throw Failure(detail: "Unexpected length or missing output track") }
            let target = folder.appendingPathComponent("verified-dub.mp4")
            try FileManager.default.copyItem(at: output, to: target)
            outcome = Result(passed: true, stage: stage, detail: "3:40 MP4; three OCR captions at 0:06, 1:50 and 3:32; French voice " + voice.name)
        } catch {
            outcome = Result(passed: false, stage: stage, detail: error.localizedDescription)
        }
        if let json = try? JSONEncoder().encode(outcome) { try? json.write(to: resultURL, options: .atomic) }
    }
}
