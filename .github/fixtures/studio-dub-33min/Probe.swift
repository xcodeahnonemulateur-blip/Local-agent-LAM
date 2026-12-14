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
            let translation = LAMLongDubGoogleQA.self
            translation.prepare()
            var packReady = false
            for _ in 0..<90 {
                if translation.ready() { packReady = true; break }
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            guard packReady else {
                stats["error"] = "Google Hebrew–French packs did not become ready in 180 seconds."
                report()
                return
            }
            stats["stage"] = "google_witness"
            report()
            let witness = "הספר החדש מונח ליד החלון ונקרא בכל יום אחרי ארוחת הצהריים."
            guard let result = await translation.translate(witness), !MotionDubAnalysis.hasHebrew(result) else {
                stats["error"] = "The installed Google model did not translate a fresh Hebrew sentence."
                report()
                return
            }
            stats["engine"] = "Google (hors ligne)"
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
                if let result = await translation.translate(cues[index].hebrew),
                   !MotionDubAnalysis.hasHebrew(result), result != cues[index].hebrew {
                    cues[index].french = result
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
