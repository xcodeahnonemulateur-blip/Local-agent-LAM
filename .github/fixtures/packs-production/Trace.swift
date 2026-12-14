
enum LAMPackQATrace {
    private static let lock = NSLock()
    static func event(_ phase: String, _ error: Error?, _ extra: [String: Any] = [:]) {
        guard ProcessInfo.processInfo.environment["LAM_PACK_QA"] == "1" else { return }
        lock.lock()
        defer { lock.unlock() }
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

extension SarahEnginePackInstaller {
    static func qaCompareForegroundRanges() async {
        let asset = recommended[0]
        let sources: [(String, URL?)] = [("primary", downloadURL(for: asset)), ("mirror", backupURL(for: asset))]
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        let control = URLSession(configuration: config)
        defer { control.invalidateAndCancel() }
        for (name, url) in sources {
            guard let url else { continue }
            do {
                var request = URLRequest(url: url)
                request.setValue("bytes=0-15", forHTTPHeaderField: "Range")
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                let (stream, reply) = try await control.bytes(for: request)
                let http = reply as? HTTPURLResponse
                var prefix = Data()
                if http?.statusCode == 206 {
                    for try await byte in stream {
                        prefix.append(byte)
                        if prefix.count == 4 { break }
                    }
                }
                LAMPackQATrace.event("foreground_range", nil, ["source": name, "http": http?.statusCode ?? 0,
                    "rangeValid": http?.value(forHTTPHeaderField: "Content-Range") == "bytes 0-15/\(asset.size)",
                    "gguf": prefix == Data([0x47, 0x47, 0x55, 0x46])])
            } catch {
                LAMPackQATrace.event("foreground_range", error, ["source": name])
            }
        }
    }
}
