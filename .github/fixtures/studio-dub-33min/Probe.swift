#if targetEnvironment(simulator)
@MainActor
enum LAMLongDubQA {
    static func run() async {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let summary = documents.appendingPathComponent("qa-dub-summary.json")
        let fixture = documents.appendingPathComponent("qa-hebrew-33min.mp4")
        guard FileManager.default.fileExists(atPath: fixture.path) else { return }
        var stats: [String: Any] = ["passed": false, "stage": "preparing"]
        func report() {
            if let data = try? JSONSerialization.data(withJSONObject: stats, options: [.sortedKeys]) {
                try? data.write(to: summary, options: .atomic)
            }
        }
        report()
        do {
            let input = try MotionLocalFiles.copyMovie(fixture)
            guard LiveWhisperTranscriber.isAvailable else { throw MotionDubError.noAudio }
            guard let voice = MotionDesignExporter.frenchVoice(voiceID: "") else { throw MotionError.noVoice }
            stats["stage"] = "language_pack"
            report()
            let translation = TranslationEngine.shared
            translation.prepareOfflinePacks(for: ["he", "fr"])
            let witness = "הספר החדש מונח ליד החלון ונקרא בכל יום אחרי ארוחת הצהריים."
            var ready = false
            for _ in 0..<90 {
                if let result = await translation.translateDetailed(text: witness, sourceLang: "he",
                    targetLang: .french, quality: .best, allowModelDownload: false),
                   (result.engine == .googleOffline || result.engine == .onDevice),
                   !MotionDubAnalysis.hasHebrew(result.text) {
                    stats["engine"] = result.engine.rawValue
                    ready = true
                    break
                }
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            guard ready else {
                stats["error"] = "Full offline Hebrew–French model was not ready in this simulator."
                report()
                return
            }
            stats["stage"] = "recognition"
            report()
            var cues = try await MotionDubAnalysis.read(input, mode: .audio, subtitles: nil)
            stats["recognized"] = cues.count
            let checkpoints = [0...120, 890...1090, 1800...1980]
            stats["recognizedCheckpointCounts"] = checkpoints.map { gate in
                cues.filter { gate.contains(Int($0.start)) }.count
            }
            stats["lastCueSeconds"] = cues.last?.start ?? -1
            stats["stage"] = "translation"
            report()
            for index in cues.indices {
                if let result = await translation.translateDetailed(text: cues[index].hebrew, sourceLang: "he",
                    targetLang: .french, quality: .best, allowModelDownload: false),
                   result.engine != .none, !MotionDubAnalysis.hasHebrew(result.text),
                   result.text != cues[index].hebrew {
                    cues[index].french = result.text
                }
            }
            let missing = cues.filter { $0.french.isEmpty }.count
            let translated = checkpoints.map { gate in
                cues.filter { gate.contains(Int($0.start)) && !$0.french.isEmpty }.count
            }
            stats["missingFrench"] = missing
            stats["translatedCheckpointCounts"] = translated
            guard missing == 0, translated.allSatisfy({ $0 > 0 }) else {
                stats["error"] = "Missing translation or a missing timeline checkpoint."
                report()
                return
            }
            stats["stage"] = "export"
            report()
            let output = try await MotionDesignExporter.renderDub(input: input, cues: cues, volume: 0.19,
                                                                  voiceID: voice.identifier)
            let movie = AVURLAsset(url: output)
            let duration = try await movie.load(.duration).seconds
            let audioTracks = try await movie.loadTracks(withMediaType: .audio)
            let videoTracks = try await movie.loadTracks(withMediaType: .video)
            stats["durationSeconds"] = duration
            stats["passed"] = abs(duration - 1980.0) < 0.25 && !audioTracks.isEmpty && !videoTracks.isEmpty
            stats["stage"] = "export_checked"
            report()
        } catch {
            stats["error"] = error.localizedDescription
            report()
        }
    }
}
#endif
