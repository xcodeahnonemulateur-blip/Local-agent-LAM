from pathlib import Path
src = Path("SarahIA/SarahIA/SarahIAApp.swift")
body = src.read_text()
needle = "        SarahEnginePackInstaller.shared.resumeAfterForegrounding()\n"
assert body.count(needle) == 1, "Scene hook changed"
src.write_text(body.replace(needle, needle + """        #if targetEnvironment(simulator) && DEBUG
        LAMPackQA.startIfRequested()
        #endif
""", 1) + "\n" + Path(".github/fixtures/packs-production/Probe.swift").read_text())

installer = Path("SarahIA/SarahIA/ContentView.swift")
full = installer.read_text()
begin = full.index("final class SarahEnginePackInstaller:")
head, pack = full[:begin], full[begin:]
def once(old, new):
    global pack
    assert pack.count(old) == 1, old
    pack = pack.replace(old, new, 1)
once("    static var memory: UInt64 { ProcessInfo.processInfo.physicalMemory }",
     """    static var memory: UInt64 {
        #if targetEnvironment(simulator) && DEBUG
        if ProcessInfo.processInfo.environment["LAM_PACK_QA_LITE"] == "1" { return 3_000_000_000 }
        #endif
        return ProcessInfo.processInfo.physicalMemory
    }""")
once('        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {',
     """        #if DEBUG
        if ProcessInfo.processInfo.environment["LAM_PACK_QA_LITE"] == "1" { return "iPhone11,8" }
        #endif
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {""")
def instrument(old, phase):
    lines = old.splitlines()
    line = lines[-1]
    stripped = line.lstrip()
    pad = line[:len(line) - len(stripped)]
    assert stripped.startswith("try ")
    repl = "\n".join(lines[:-1] + [
        pad + "do { " + stripped + " } catch {",
        pad + '    LAMPackQATrace.event("' + phase + '", error)',
        pad + "    throw error",
        pad + "}"
    ])
    once(old, repl)
instrument("        var root = directory\n        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)", "create_directory")
instrument("        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: root.path)", "protect_directory")
once("            if !missing.isEmpty {\n                let free = try Self.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage",
     """            if !missing.isEmpty {
                let free: Int64?
                do {
                    free = try Self.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
                } catch {
                    LAMPackQATrace.event("free_capacity", error)
                    throw error
                }""")
once("                task.resume()\n                armFirstByteCheck(for: task)",
     """                LAMPackQATrace.event("resume", nil, ["task": task.taskIdentifier, "backup": backup])
                task.resume()
                armFirstByteCheck(for: task)""")
needle = "        } catch { self.error = error.localizedDescription }"
assert pack.count(needle) == 2
pack = pack.replace(needle, """        } catch {
            LAMPackQATrace.event("caught", error)
            self.error = error.localizedDescription
        }""")
once("        let statusCode = responseErrors.removeValue(forKey: id)",
     """        let statusCode = responseErrors.removeValue(forKey: id)
        LAMPackQATrace.event("complete", failure, ["task": id, "bytes": task.countOfBytesReceived,
            "http": (task.response as? HTTPURLResponse)?.statusCode ?? statusCode ?? 0])""")
once("        let config = URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)",
     """        // Simulator QA transport only; exercise the original delegate and verification pipeline.
        let foregroundQA = ProcessInfo.processInfo.environment["LAM_PACK_QA"] == "1"
        let config = foregroundQA ? URLSessionConfiguration.ephemeral :
            URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)
        LAMPackQATrace.event("transport", nil, ["foregroundQA": foregroundQA])""")
once("        config.sessionSendsLaunchEvents = true",
     "        if !foregroundQA { config.sessionSendsLaunchEvents = true }")
installer.write_text(head + pack + "\n" + Path(".github/fixtures/packs-production/Trace.swift").read_text())

ai = Path("SarahIA/SarahIA/Services/AIService.swift")
source = ai.read_text()
a_start = source.index("public final class QwenLocalCodeRuntime")
a_end = source.index("public final class AIService", a_start)
pack = source[a_start:a_end]
for old, phase in [
    ("        if !backendInitialized {", "llama_infer_enter"),
    ("        var modelParams = llama_model_default_params()", "llama_before_model_load"),
    ("        defer { llama_model_free(model) }", "llama_model_loaded"),
    ("        guard let context = llama_init_from_model(model, contextParams) else {", "llama_before_context"),
    ("        defer { llama_free(context) }", "llama_context_ready"),
    ("        var consumed = 0", "llama_before_prompt_decode"),
    ("        var result = Data()", "llama_before_generation"),
]:
    assert pack.count(old) == 1, phase
    pad = " " * (len(old) - len(old.lstrip()))
    pack = pack.replace(old, pad + 'LAMPackQATrace.event("' + phase + '", nil)\n' + old, 1)

old = "        if compact { modelParams.n_gpu_layers = 0 }"
assert pack.count(old) == 1
pack = pack.replace(old, """        let qaCPU = ProcessInfo.processInfo.environment["LAM_PACK_QA"] == "1"
        if compact || qaCPU { modelParams.n_gpu_layers = 0 }
        LAMPackQATrace.event("llama_backend_selection", nil, ["cpuQA": qaCPU])""", 1)
old = "        contextParams.n_ctx = UInt32(maxContext)"
assert pack.count(old) == 1
pack = pack.replace(old, """        if qaCPU {
            contextParams.offload_kqv = false
            contextParams.op_offload = false
        }
        contextParams.n_ctx = UInt32(maxContext)""", 1)
old = "        for _ in 0..<outputBudget {\n            let token = llama_sampler_sample(sampler, context, -1)"
assert pack.count(old) == 1
pack = pack.replace(old, """        for index in 0..<outputBudget {
            if index == 0 { LAMPackQATrace.event("llama_first_sample_enter", nil) }
            let token = llama_sampler_sample(sampler, context, -1)
            if index == 0 { LAMPackQATrace.event("llama_first_sample_return", nil) }""", 1)
ai.write_text(source[:a_start] + pack + source[a_end:])
