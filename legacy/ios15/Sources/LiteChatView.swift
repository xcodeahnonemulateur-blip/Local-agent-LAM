import SwiftUI
import CryptoKit
import Foundation

private enum LitePack {
    static let source = URL(string: "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q2_k.gguf")!
    static let digest = "9ee36184e616dfc76df4f5dd66f908dbde6979524ae36e6cefb67f532f798cb8"

    enum Fault: Error {
        case noDirectory, noSpace, download, checksum, generation
    }

    static func localFile() throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw Fault.noDirectory
        }
        var folder = appSupport.appendingPathComponent("LAMLiteModels", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder.appendingPathComponent("qwen2.5-0.5b-instruct-q2_k.gguf")
    }

    static func install() async throws {
        let target = try localFile()
        let folder = target.deletingLastPathComponent()
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free < 650_000_000 { throw Fault.noSpace }
        let (temporary, response) = try await URLSession.shared.download(from: source)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw Fault.download }
        let handle = try FileHandle(forReadingFrom: temporary)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1_048_576), !block.isEmpty { hash.update(data: block) }
        let checksum = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard checksum == digest else { throw Fault.checksum }
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    static func answer(_ input: String, model: URL) throws -> String {
        let safe = input.replacingOccurrences(of: "<|", with: "")
            .replacingOccurrences(of: "|>", with: "")
        var bytes = [CChar](repeating: 0, count: 2048)
        let count = model.path.withCString { path in
            safe.withCString { question in
                bytes.withUnsafeMutableBufferPointer {
                    lam_lite_reply(path, question, $0.baseAddress, Int32($0.count))
                }
            }
        }
        guard count > 0 else { throw Fault.generation }
        let answer = String(decoding: bytes.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw Fault.generation }
        return answer
    }
}

struct LiteChatView: View {
    private struct Turn: Identifiable {
        let id = UUID()
        let question: String
        let answer: String
    }

    @State private var turns: [Turn] = []
    @State private var input = ""
    @State private var installed = false
    @State private var busy = false
    @State private var status = ""
    @FocusState private var composing: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Chat local").font(.headline)
                Spacer()
                Text(installed ? "Modèle prêt" : "Sans modèle").font(.caption)
            }
            if !installed {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Le studio fonctionne sans téléchargement.")
                    Button("Installer le modèle local · 415 Mo", action: install)
                        .buttonStyle(.borderedProminent).disabled(busy)
                    Text("Internet est nécessaire uniquement pour télécharger le modèle. Les messages ne quittent pas l’iPhone.")
                        .font(.caption).foregroundColor(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !status.isEmpty {
                HStack {
                    if busy { ProgressView() }
                    Text(status).font(.footnote)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(turns) { turn in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(turn.question).font(.subheadline.bold())
                            Text(turn.answer).font(.body).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HStack {
                TextField("Ta question…", text: $input)
                    .focused($composing).textFieldStyle(.roundedBorder)
                    .submitLabel(.send).onSubmit(ask)
                    .disabled(!installed || busy)
                Button("Envoyer", action: ask)
                    .disabled(!installed || busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding().onAppear {
            installed = (try? LitePack.localFile()).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    private func install() {
        guard !busy, !installed else { return }
        busy = true
        status = "Téléchargement et vérification du modèle…"
        Task { @MainActor in
            defer { busy = false }
            do {
                try await Task.detached(priority: .utility) { try await LitePack.install() }.value
                installed = true
                status = ""
            } catch LitePack.Fault.noSpace {
                status = "Libère 650 Mo avant le téléchargement."
            } catch {
                status = "Installation interrompue. Vérifie ta connexion et réessaie."
            }
        }
    }

    private func ask() {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard installed, !busy, !clean.isEmpty else { return }
        guard clean.utf8.count <= 320 else { status = "Écris une question plus courte."; return }
        guard let model = try? LitePack.localFile() else { return }
        busy = true
        status = "Sarah prépare une réponse courte…"
        input = ""
        composing = false
        Task { @MainActor in
            defer { busy = false }
            do {
                let response = try await Task.detached(priority: .userInitiated) {
                    try LitePack.answer(clean, model: model)
                }.value
                if turns.count >= 12 { turns.removeFirst() }
                turns.append(Turn(question: clean, answer: response))
                status = ""
            } catch {
                input = clean
                status = "Le modèle n’a pas pu répondre. Essaie une question plus simple."
            }
        }
    }
}
