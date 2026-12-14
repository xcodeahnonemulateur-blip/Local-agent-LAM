
#if targetEnvironment(simulator) && DEBUG
@MainActor
private enum LAMPackQA {
    private static var started = false
    private static let proof = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("lam-pack-qa.json")

    private static func write(_ stage: String, _ details: [String: Any] = [:]) {
        var record = details
        record["stage"] = stage
        record["identifier"] = SarahEnginePackInstaller.deviceIdentifier
        record["tier"] = SarahEnginePackInstaller.tier
        record["memory"] = SarahEnginePackInstaller.memory
        do {
            try FileManager.default.createDirectory(at: proof.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]).write(to: proof, options: .atomic)
        } catch { NSLog("LAM pack QA diagnostics failed: %@", error.localizedDescription) }
    }

    static func startIfRequested() {
        guard ProcessInfo.processInfo.environment["LAM_PACK_QA"] == "1", !started else { return }
        started = true
        let simulatedProfiles: [(String, UInt64, String)] = [
            ("iPhone9,1", 2_000_000_000, "Legacy"),
            ("iPhone11,8", 3_000_000_000, "Lite"),
            ("iPhone14,7", 6_000_000_000, "Compact"),
            ("iPhone17,1", 8_000_000_000, "Performance"),
            ("iPhone99,1", 8_000_000_000, "Lite")
        ]
        let profilesPass = simulatedProfiles.allSatisfy {
            SarahEnginePackInstaller.packTier(identifier: $0.0, memory: $0.1) == $0.2
        }
        let engine = SarahEnginePackInstaller.shared
        guard profilesPass, !SarahEnginePackInstaller.ready, SarahEnginePackInstaller.downloadBytes > 0 else {
            write("invalid_start", ["profilesPass": profilesPass, "alreadyReady": SarahEnginePackInstaller.ready])
            return
        }
        let selection = SarahEnginePackInstaller.recommended[0]
        engine.install()
        Task { @MainActor in
            var maxBytes: Int64 = 0
            let deadline = Date().addingTimeInterval(660)
            let earliestTerminal = Date().addingTimeInterval(60)
            while !engine.isInstalled && Date() < deadline {
                maxBytes = max(maxBytes, engine.transferredBytes)
                write("transferring", ["model": selection.name, "expectedBytes": selection.size,
                      "bytes": maxBytes, "percent": engine.presentationPercent,
                      "detail": engine.error ?? engine.status])
                if Date() > earliestTerminal, !engine.isInstalling, engine.error != nil { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard engine.isInstalled, engine.presentationPercent == 100,
                  let verified = SarahEnginePackInstaller.chatURL,
                  verified.lastPathComponent == selection.name,
                  let chosen = BackgroundModelDownloader.readyConversationModelURL,
                  chosen.standardizedFileURL == verified.standardizedFileURL,
                  QwenLocalCodeRuntime.shared.isRuntimeLinked else {
                if !engine.isInstalled && maxBytes == 0 {
                    await SarahEnginePackInstaller.qaCompareForegroundRanges()
                }
                write("install_or_route_failed", ["model": selection.name, "bytes": maxBytes,
                      "percent": engine.presentationPercent, "detail": engine.error ?? engine.status,
                      "selected": BackgroundModelDownloader.readyConversationModelURL?.lastPathComponent ?? "",
                      "ready": engine.isInstalled, "runtime": QwenLocalCodeRuntime.shared.isRuntimeLinked])
                return
            }
            write("installed", ["model": selection.name, "bytes": maxBytes,
                  "expectedBytes": selection.size, "sha256": selection.sha, "percent": engine.presentationPercent])
            LAMPackQATrace.event("chat_requested", nil)
            AIService.shared.generateLocalAssistantResponse(
                prompt: "Quelle est la capitale de la France ? Réponds uniquement avec son nom."
            ) { outcome in
                DispatchQueue.main.async {
                    switch outcome {
                    case .success(let answer):
                        let correct = answer.range(of: #"\bParis\b"#, options: [.regularExpression, .caseInsensitive]) != nil
                        write(correct ? "passed" : "incorrect_answer",
                              ["model": selection.name, "bytes": maxBytes, "answer": answer,
                               "expectedBytes": selection.size, "sha256": selection.sha])
                    case .failure(let error):
                        write("inference_failed", ["model": selection.name, "detail": error.localizedDescription])
                    }
                }
            }
        }
    }
}
#endif
