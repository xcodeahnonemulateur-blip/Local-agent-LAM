
private enum LAMPackQATrace {
    static func event(_ phase: String, _ error: Error?, _ extra: [String: Any] = [:]) {
        guard ProcessInfo.processInfo.environment["LAM_PACK_QA"] == "1" else { return }
        var record = extra
        record["phase"] = phase
        if let n = error as NSError? {
            record["domain"] = n.domain
            record["code"] = n.code
            if let cause = n.userInfo[NSUnderlyingErrorKey] as? NSError {
                record["underlyingDomain"] = cause.domain
                record["underlyingCode"] = cause.code
            }
        }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lam-pack-trace.jsonl")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            data.append(10)
            if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: data)
        } catch { NSLog("LAM pack QA could not record safe diagnostic") }
    }
}
