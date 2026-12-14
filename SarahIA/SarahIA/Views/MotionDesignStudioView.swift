import SwiftUI
import UniformTypeIdentifiers
@preconcurrency import AVFoundation
import CoreText
import QuartzCore
import Vision
import AVKit
import AudioToolbox
#if canImport(libtesseract)
import libtesseract
#endif

/// Raphaël's local motion-design pilot. Present as a sheet only after an explicit user tap.
@available(iOS 16.0, *)
@MainActor
struct MotionDesignStudioView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var importOpen = false
    @State private var importsSubtitles = false
    @State private var dub = true
    @State private var cues: [MotionDubCue] = []
    @State private var captionMode = MotionCaptionMode.automatic
    @State private var dubStartText = ""
    @State private var subtitlesAreFrench = false
    @State private var originalVolume = 0.19
    @State private var dubVoiceID = ""
    @State private var voicePreview = AVSpeechSynthesizer()
    @State private var analysisStage: String?
    @State private var dubTask: Task<Void, Never>?
    @State private var preview: AVPlayer?
    @State private var input: URL?
    @State private var output: URL?
    @State private var title = ""
    @State private var narration = ""
    @State private var voiceID = ""
    @State private var style = MotionTitleStyle.lift
    @State private var busy = false
    @State private var details: String?
    @State private var voices = AVSpeechSynthesisVoice.speechVoices().sorted {
        ($0.language, $0.name) < ($1.language, $1.name)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Vidéo locale") {
                    Button(input == nil ? "Importer une vidéo" : "Changer de vidéo") { importsSubtitles = false; importOpen = true }
                        .disabled(busy)
                    if let input { Label(input.lastPathComponent, systemImage: "film").lineLimit(1) }
                    if let preview { VideoPlayer(player: preview).frame(height: 180) }
                    Text(dub ? "Doublage sans limite fixe de durée. Rien n’est envoyé en ligne." : "Titre animé : vidéo de 3 minutes maximum.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Picker("Montage", selection: $dub) {
                    Text("Doublage hébreu → français").tag(true)
                    Text("Titre et voix off").tag(false)
                }
                if dub { dubbingControls }
                if !dub {
                    Section("Animation") {
                        TextField("Ton titre", text: $title)
                            .onChange(of: title) { value in if value.count > 70 { title = String(value.prefix(70)) } }
                        Picker("Entrée du titre", selection: $style) {
                            ForEach(MotionTitleStyle.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                    Section("Voix off (facultative)") {
                        TextField("Le texte à lire", text: $narration, axis: .vertical)
                            .lineLimit(3...7)
                            .onChange(of: narration) { value in
                                if value.count > 800 { narration = String(value.prefix(800)) }
                            }
                        Picker("Voix de l’iPhone", selection: $voiceID) {
                            Text("Choisir une voix").tag("")
                            ForEach(voices, id: \.identifier) { voice in
                                Text(Self.voiceLabel(voice)).tag(voice.identifier)
                            }
                        }
                        Text("Voix système gratuites. La liste dépend des voix proposées par ton iPhone ; aucun téléchargement n’est lancé ici.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("MP4") {
                    if dub {
                        Button("Exporter la vidéo doublée") { exportDub() }
                            .disabled(busy || input == nil || cues.isEmpty || cues.contains { $0.french.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    } else {
                        Button("Générer le montage") { export() }
                            .disabled(busy || input == nil || cleanTitle.isEmpty || (!cleanNarration.isEmpty && voiceID.isEmpty))
                    }
                    if busy { ProgressView(analysisStage ?? "Préparation du montage sur l’iPhone…") }
                    if let details { Text(details).font(.footnote) }
                    if let output, !busy { ShareLink(item: output) { Label("Partager le MP4", systemImage: "square.and.arrow.up") } }
                }
            }
            .disabled(busy)
            .navigationTitle("Studio vidéo")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let dubTask { Button("Annuler") { dubTask.cancel() } }
                    else { Button("Fermer") { dismiss() }.disabled(busy) }
                }
            }
            .interactiveDismissDisabled(busy)
            .fileImporter(isPresented: $importOpen, allowedContentTypes: importsSubtitles
                          ? [.plainText, UTType(filenameExtension: "srt") ?? .plainText] : [.movie]) { result in
                if importsSubtitles {
                    switch result {
                    case .success(let url): analyzeDub(subtitles: url)
                    case .failure(let error): details = error.localizedDescription
                    }
                    return
                }
                switch result {
                case .success(let picked):
                    preview?.pause()
                    busy = true
                    details = nil
                    Task {
                        defer { busy = false }
                        do {
                            let local = try await Task.detached(priority: .userInitiated) {
                                try MotionLocalFiles.copyMovie(picked)
                            }.value
                            if let input { try? FileManager.default.removeItem(at: input.deletingLastPathComponent()) }
                            input = local
                            preview = AVPlayer(url: local)
                            cues = []
                            dubStartText = ""
                            output = nil
                        } catch { details = error.localizedDescription }
                    }
                case let .failure(error): details = error.localizedDescription
                }
            }

        }
        .onDisappear {
            voicePreview.stopSpeaking(at: .immediate)
            preview?.pause()
            if let input, !busy { try? FileManager.default.removeItem(at: input.deletingLastPathComponent()) }
            // Exported items remain in temporary storage for an outstanding share sheet or OS cleanup.
        }
    }

    private var dubbingControls: some View {
        Group {
            Section("Sous-titres ou voix d’origine") {
                Picker("Source", selection: $captionMode) {
                    ForEach(MotionCaptionMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Début du doublage (ex. 1:25)", text: $dubStartText)
                    .accessibilityLabel("Début du doublage")
                Text("Laisse vide pour analyser depuis le début. Indique un temps pour garder une introduction française intacte.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Analyser et traduire sur l’iPhone") { analyzeDub() }.disabled(input == nil)
                Toggle("Mon fichier SRT est déjà en français", isOn: $subtitlesAreFrench)
                Button("Importer un fichier .srt") { importsSubtitles = true; importOpen = true }.disabled(input == nil)
                Button("Préparer les langues (Internet, une fois)") {
                    TranslationEngine.shared.prepareOfflinePacks(for: ["he", "fr"])
                    details = "Préparation demandée. Relance l’analyse après le téléchargement des langues."
                }
                Text("Le doublage n’envoie ni son ni texte en ligne. Utilise les packs de traduction déjà installés et une voix française de l’iPhone.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Mixage") {
                Picker("Voix française", selection: $dubVoiceID) {
                    Text("Automatique").tag("")
                    ForEach(voices.filter { $0.language.hasPrefix("fr-") }, id: \.identifier) {
                        Text(Self.voiceLabel($0)).tag($0.identifier)
                    }
                }
                Button { playDubVoice() } label: { Label("Écouter la voix française", systemImage: "speaker.wave.2") }
                Slider(value: $originalVolume, in: 0...1)
                    .accessibilityLabel("Volume original pendant la voix française")
                Text("Son original pendant la voix française : \(Int(originalVolume * 100)) %")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !cues.isEmpty {
                Section("Vérifier et corriger le français") {
                    ForEach($cues) { $cue in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(format: "%.1f s", cue.start)).font(.caption.monospacedDigit())
                            Text(cue.hebrew).foregroundStyle(.secondary)
                            TextField("Saisir la traduction", text: $cue.french, axis: .vertical)
                        }
                    }
                    if cues.contains(where: \.google) {
                        Text("Traduit par Google").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func playDubVoice() {
        guard let voice = MotionDesignExporter.frenchVoice(voiceID: dubVoiceID) else {
            details = "Aucune voix française n’est disponible sur cet iPhone."
            return
        }
        preview?.pause()
        voicePreview.stopSpeaking(at: .immediate)
        let line = cues.first(where: { !$0.french.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.french
            ?? "Bonjour, voici la voix française du Studio vidéo. Le son original reste audible en arrière-plan."
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = voice
        voicePreview.speak(utterance)
    }

    private func analyzeDub(subtitles: URL? = nil) {
        guard let input, !busy else { return }
        guard let start = MotionDubAnalysis.startOffset(dubStartText) else {
            details = "Indique le début en minutes et secondes, par exemple 1:25."
            return
        }
        preview?.pause()
        busy = true
        output = nil
        preview = AVPlayer(url: input)
        details = nil
        let mode = captionMode, usesFrenchSRT = subtitlesAreFrench
        analysisStage = "Détection du texte hébreu…"
        dubTask = Task {
            defer { busy = false; analysisStage = nil; dubTask = nil }
            do {
                let scanner = Task.detached(priority: .userInitiated) {
                    try await MotionDubAnalysis.read(input, mode: mode, subtitles: subtitles, start: start, frenchSRT: usesFrenchSRT)
                }
                let found = try await withTaskCancellationHandler(operation: {
                    try await scanner.value
                }, onCancel: { scanner.cancel() })
                analysisStage = "Traduction sur l’iPhone…"
                var translated: [MotionDubCue] = []
                for (index, item) in found.enumerated() {
                    try Task.checkCancellation()
                    if index % 20 == 0 { analysisStage = "Traduction : \(index + 1) / \(found.count) passages…" }
                    var cue = item
                    if cue.french.isEmpty, let result = await TranslationEngine.shared.translateDetailed(
                        text: cue.hebrew, sourceLang: "he", targetLang: .french,
                        quality: .best, allowModelDownload: false
                    ), result.engine != .none, !MotionDubAnalysis.hasHebrew(result.text),
                       result.text != cue.hebrew {
                        cue.french = result.text
                        cue.google = result.engine == .googleOffline
                    }
                    translated.append(cue)
                }
                try Task.checkCancellation()
                cues = translated
                let missing = cues.filter { $0.french.isEmpty }.count
                let source = subtitles != nil ? "SRT" : (found.first?.source ?? "Analyse")
                details = missing == 0 ? "\(source) : \(cues.count) passages. Relis le français avant d’exporter."
                    : "\(source) : \(missing) passage(s) sans traduction fiable. Corrige-les ou installe les langues, puis relance l’analyse."
            } catch is CancellationError { details = "Analyse annulée." }
              catch { details = error.localizedDescription }
        }
    }

    private func exportDub() {
        guard let input, !busy, !cues.isEmpty else { return }
        voicePreview.stopSpeaking(at: .immediate)
        preview?.pause()
        busy = true
        output = nil
        details = nil
        analysisStage = "Création et mixage de la voix française…"
        dubTask = Task {
            defer { busy = false; analysisStage = nil; dubTask = nil }
            do {
                let result = try await MotionDesignExporter.renderDub(input: input, cues: cues, volume: Float(originalVolume), voiceID: dubVoiceID) { done, total in
                    analysisStage = "Voix et mixage : \(done) / \(total) passages…"
                }
                output = result
                preview = AVPlayer(url: result)
                details = "Le MP4 doublé est prêt."
            } catch is CancellationError { details = "Export annulé." }
              catch { details = error.localizedDescription }
        }
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanNarration: String { narration.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func voiceLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        let kind: String
        switch voice.gender {
        case .female: kind = "féminine"
        case .male: kind = "masculine"
        default: kind = "genre non précisé"
        }
        return "\(voice.name) · \(voice.language) · \(kind)"
    }

    private func export() {
        guard let input, !busy else { return }
        let title = cleanTitle, narration = cleanNarration, voiceID = voiceID, style = style
        busy = true
        output = nil
        details = nil
        Task {
            defer { busy = false }
            do {
                output = try await MotionDesignExporter.render(input: input, title: title, style: style,
                                                              narration: narration, voiceID: voiceID)
                details = "Le MP4 est prêt."
            } catch { details = error.localizedDescription }
        }
    }
}

private enum MotionCaptionMode: String, CaseIterable {
    case automatic = "Automatique"
    case visual = "Sous-titres à l’écran"
    case audio = "Piste audio (Whisper)"
}

private struct MotionDubCue: Identifiable {
    let id = UUID()
    var start: Double
    var end: Double
    let hebrew: String
    let source: String
    var french = ""
    var google = false
}

private enum MotionDubError: LocalizedError {
    case noCaptions, noAudio, unsupportedOCR, invalidSRT, emptyTranslation, startBeyondVideo, longPassage(Double)
    var errorDescription: String? {
        switch self {
        case .noCaptions: return "Aucun passage hébreu reconnu. Essaie la piste audio ou importe les sous-titres SRT."
        case .noAudio: return "Piste audio absente ou moteur Whisper local indisponible."
        case .unsupportedOCR: return "Cet iPhone ne reconnaît pas le texte hébreu à l’écran. Utilise Whisper ou un fichier SRT."
        case .invalidSRT: return "Aucun sous-titre SRT valide pour la langue et la partie choisies."
        case .startBeyondVideo: return "Le début du doublage doit être avant la fin de la vidéo."
        case .emptyTranslation: return "Chaque passage doit avoir une traduction française avant le mixage."
        case let .longPassage(time): return String(format: "La voix dépasse le passage à %.1f s. Raccourcis sa traduction sans perdre le sens.", time)
        }
    }
}

/// A forward-only mask for already-captioned moments, keeping hours-long clips linear.
private struct MotionDubCueCoverage {
    let cues: [MotionDubCue]
    private var cursor = 0

    init(_ cues: [MotionDubCue]) { self.cues = cues.sorted { $0.start < $1.start } }

    mutating func gaps(from: Double, to: Double) -> [(Double, Double)] {
        while cursor < cues.count, cues[cursor].end <= from { cursor += 1 }
        var index = cursor
        var position = from
        var uncovered: [(Double, Double)] = []
        while index < cues.count, cues[index].start < to {
            let item = cues[index]
            if item.start > position { uncovered.append((position, item.start)) }
            position = max(position, min(to, item.end))
            index += 1
        }
        if position < to { uncovered.append((position, to)) }
        return uncovered
    }
}

#if canImport(libtesseract)
/// An isolated, on-device OCR session. No image or subtitle data leaves the app.
private final class MotionHebrewOCR {
    private let handle: OpaquePointer
    private var previous: [UInt8] = []
    private var previousResult = ""

    init?() {
        guard let directory = Bundle.main.url(forResource: "heb", withExtension: "traineddata")?.deletingLastPathComponent(),
              let handle = TessBaseAPICreate() else { return nil }
        guard TessBaseAPIInit3(handle, directory.path, "heb") == 0 else {
            TessBaseAPIDelete(handle)
            return nil
        }
        self.handle = handle
        TessBaseAPISetPageSegMode(handle, PSM_SINGLE_BLOCK)
    }

    deinit { TessBaseAPIDelete(handle) }

    func text(in image: CGImage) -> String {
        let crop = CGRect(x: Double(image.width) * 0.05, y: Double(image.height) * 0.62,
                          width: Double(image.width) * 0.90, height: Double(image.height) * 0.34).integral
        guard let strip = image.cropping(to: crop) else { return "" }
        let width = min(1728, strip.width * 3)
        let height = max(1, strip.height * width / strip.width)
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(strip, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew, let low = pixels.min(), let high = pixels.max(), Int(high) - Int(low) >= 24 else {
            return ""
        }

        // White captions on a dark background benefit from crisp, dark strokes.
        // Leave other contrast patterns in grayscale for the recognizer.
        let margin = pixels[0] <= 110 && pixels[width - 1] <= 110
        if margin && high >= 200 {
            for i in pixels.indices { pixels[i] = pixels[i] > 140 ? 0 : 255 }
        }
        if previous == pixels { return previousResult }
        previous = pixels
        previousResult = pixels.withUnsafeBufferPointer { raw -> String in
            guard let bytes = raw.baseAddress else { return "" }
            TessBaseAPISetImage(handle, bytes, Int32(width), Int32(height), 1, Int32(width))
            defer { TessBaseAPIClear(handle) }
            guard TessBaseAPIRecognize(handle, nil) == 0, TessBaseAPIMeanTextConf(handle) >= 44,
                  let text = TessBaseAPIGetUTF8Text(handle) else { return "" }
            defer { TessDeleteText(text) }
            let lines = String(cString: text).split(whereSeparator: \.isWhitespace)
            let clean = lines.joined(separator: " ")
            return MotionDubAnalysis.hasHebrew(clean) ? clean : ""
        }
        return previousResult
    }
}
#endif

private enum MotionDubAnalysis {
    private static let pcmRate = 16_000

    static func hasHebrew(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x05D0...0x05EA).contains($0.value) || (0xFB1D...0xFB4F).contains($0.value) }
    }

    static func read(_ file: URL, mode: MotionCaptionMode, subtitles: URL?,
                     start: Double = 0, frenchSRT: Bool = false) async throws -> [MotionDubCue] {
        let asset = AVURLAsset(url: file)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MotionError.noVideo }
        let range = try await video.load(.timeRange)
        let duration = range.duration.seconds
        guard duration.isFinite, duration > 0.1 else { throw MotionError.noVideo }
        guard start.isFinite, start >= 0, start < duration else { throw MotionDubError.startBeyondVideo }
        let startTime = CMTime(seconds: start, preferredTimescale: 48_000) + range.start
        let analysisRange = CMTimeRange(start: startTime, end: range.end)
        if let subtitles {
            let open = subtitles.startAccessingSecurityScopedResource()
            defer { if open { subtitles.stopAccessingSecurityScopedResource() } }
            guard (try subtitles.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 1_000_000 else {
                throw MotionDubError.invalidSRT
            }
            let cues = parseSRT(try String(contentsOf: subtitles, encoding: .utf8), duration: duration,
                                start: start, frenchSRT: frenchSRT)
            guard !cues.isEmpty else { throw MotionDubError.invalidSRT }
            return cues
        }
        var visual: [MotionDubCue] = []
        if mode != .audio {
            do {
                visual = try recognizeCaptions(asset, range: analysisRange, timelineOffset: start)
            } catch {
                if mode == .visual || error is CancellationError { throw error }
            }
        }
        if mode == .visual {
            guard !visual.isEmpty else { throw MotionDubError.noCaptions }
            return visual
        }
        guard LiveWhisperTranscriber.isAvailable,
              let sound = try await asset.loadTracks(withMediaType: .audio).first else {
            guard !visual.isEmpty else { throw MotionDubError.noAudio }
            return visual
        }
        // OCR is preferred where a Hebrew caption exists; analyze the gaps using
        // automatic speech language detection instead of forcing a French intro to Hebrew.
        let soundRange = try await sound.load(.timeRange)
        let audioRange = soundRange.intersection(analysisRange)
        guard audioRange.isValid, audioRange.duration.seconds > 0 else {
            guard !visual.isEmpty else { throw MotionDubError.noAudio }
            return visual
        }
        let inferred = try await recognizeAudio(asset, track: sound, region: audioRange, origin: range.start, ignore: visual)
        let found = (visual + inferred).sorted { $0.start < $1.start }
        guard !found.isEmpty else { throw MotionDubError.noCaptions }
        return found
    }

    static func startOffset(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return 0 }
        if let direct = Double(value), direct.isFinite, direct >= 0 { return direct }
        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
        if fields.count == 2 { return seconds("0:" + value) }
        return seconds(value)
    }

    static func parseSRT(_ raw: String, duration: Double, start: Double = 0,
                         frenchSRT: Bool = false) -> [MotionDubCue] {
        let lines = raw.replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #"\n[\t ]*\n+"#, with: "\n\n", options: .regularExpression)
        var output: [MotionDubCue] = []
        for block in lines.components(separatedBy: "\n\n") {
            let rows = block.components(separatedBy: "\n")
            guard let index = rows.firstIndex(where: { $0.contains("-->") }) else { continue }
            let boundaries = rows[index].components(separatedBy: "-->")
            guard boundaries.count == 2, let from = seconds(boundaries[0]), let to = seconds(boundaries[1]),
                  from < duration, to > from, to > start else { continue }
            let text = rows.dropFirst(index + 1).joined(separator: " ")
                .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 350, frenchSRT ? !hasHebrew(text) : hasHebrew(text) else { continue }
            output.append(MotionDubCue(start: max(from, start), end: min(to, duration), hebrew: text,
                                       source: frenchSRT ? "SRT français" : "SRT hébreu", french: frenchSRT ? text : ""))
        }
        return output.sorted { $0.start < $1.start }
    }

    private static func seconds(_ value: String) -> Double? {
        let time = value.split(whereSeparator: \.isWhitespace).first ?? ""
        let parts = time.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard parts.count == 3, let h = Int(parts[0]), let m = Int(parts[1]), let s = Double(parts[2]),
              h >= 0, (0..<60).contains(m), s.isFinite, (0..<60).contains(s) else { return nil }
        return Double(h) * 3600 + Double(m) * 60 + s
    }

    private static func recognizeCaptions(_ asset: AVAsset, range: CMTimeRange, timelineOffset: Double) throws -> [MotionDubCue] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let locale = (try? request.supportedRecognitionLanguages())?.first {
            $0 == "he" || $0 == "iw" || $0.hasPrefix("he-") || $0.hasPrefix("iw-")
        }
        #if canImport(libtesseract)
        let fallback = locale == nil ? MotionHebrewOCR() : nil
        guard locale != nil || fallback != nil else { throw MotionDubError.unsupportedOCR }
        #else
        guard locale != nil else { throw MotionDubError.unsupportedOCR }
        #endif
        if let locale { request.recognitionLanguages = [locale] }
        request.regionOfInterest = CGRect(x: 0.05, y: 0.04, width: 0.90, height: 0.34)
        let images = AVAssetImageGenerator(asset: asset)
        images.appliesPreferredTrackTransform = true
        images.maximumSize = CGSize(width: 1280, height: 1280)
        images.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
        images.requestedTimeToleranceAfter = images.requestedTimeToleranceBefore
        var output: [MotionDubCue] = []
        let duration = range.duration.seconds
        for second in stride(from: 0.0, to: duration, by: 0.5) {
            try Task.checkCancellation()
            let frame = CMTime(seconds: second, preferredTimescale: 600) + range.start
            guard let image = try? images.copyCGImage(at: frame, actualTime: nil) else { continue }
            let text: String = autoreleasepool {
                #if canImport(libtesseract)
                if let fallback { return fallback.text(in: image) }
                #endif
                guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return "" }
                return (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                    .compactMap { $0.topCandidates(1).first }
                    .filter { $0.confidence >= 0.45 && hasHebrew($0.string) }
                    .map(\.string).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !text.isEmpty, text.count <= 350 else { continue }
            let begin = timelineOffset + second
            let end = timelineOffset + min(second + 0.5, duration)
            if let last = output.last, last.hebrew == text, begin <= last.end + 0.51 {
                output[output.count - 1].end = end
            } else {
                output.append(MotionDubCue(start: begin, end: end, hebrew: text, source: "Sous-titres à l’écran"))
            }
        }
        return output.filter { $0.end - $0.start >= 0.70 }
    }

    private static func recognizeAudio(_ asset: AVAsset, track: AVAssetTrack,
                                       region: CMTimeRange, origin: CMTime,
                                       ignore: [MotionDubCue] = []) async throws -> [MotionDubCue] {
        guard region.isValid, region.duration.seconds > 0 else { throw MotionDubError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = region
        let format: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: pcmRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let stream = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: format)
        stream.alwaysCopiesSampleData = false
        guard reader.canAdd(stream) else { throw MotionDubError.noAudio }
        reader.add(stream)
        guard reader.startReading() else { throw reader.error ?? MotionDubError.noAudio }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var cues: [MotionDubCue] = []
        var pcm: [Float] = []
        var packetOrigin: Double?
        let windowSize = pcmRate * 10
        var coverage = MotionDubCueCoverage(ignore)

        while let buffer = stream.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let sourceTime = (CMSampleBufferGetPresentationTimeStamp(buffer) - origin).seconds
            let part = try samples(from: buffer)
            if let previous = packetOrigin, sourceTime.isFinite,
               abs(sourceTime - (previous + Double(pcm.count) / Double(pcmRate))) > 0.30 {
                // A timestamp gap must not shift all subsequent voice cues.
                try await appendCue(pcm, offset: previous, coverage: &coverage, to: &cues)
                pcm.removeAll(keepingCapacity: true)
                packetOrigin = nil
            }
            if packetOrigin == nil {
                packetOrigin = sourceTime.isFinite ? max(0, sourceTime) : max(0, (region.start - origin).seconds)
            }
            // Limit decoded audio RAM to a small window even for a feature-length file.
            var consumed = 0
            while consumed < part.count {
                let count = min(windowSize - pcm.count, part.count - consumed)
                pcm.append(contentsOf: part[consumed..<(consumed + count)])
                consumed += count
                if pcm.count == windowSize, let beginning = packetOrigin {
                    let end = quietCut(pcm)
                    try await appendCue(Array(pcm[..<end]), offset: beginning, coverage: &coverage, to: &cues)
                    pcm.removeFirst(end)
                    packetOrigin = beginning + Double(end) / Double(pcmRate)
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? MotionDubError.noAudio }
        if let packetOrigin { try await appendCue(pcm, offset: packetOrigin, coverage: &coverage, to: &cues) }
        return cues
    }

    private static func samples(from buffer: CMSampleBuffer) throws -> [Float] {
        guard let format = CMSampleBufferGetFormatDescription(buffer),
              let spec = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              spec.mSampleRate == Double(pcmRate), spec.mChannelsPerFrame == 1,
              spec.mBitsPerChannel == 32, spec.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              let block = CMSampleBufferGetDataBuffer(buffer) else { throw MotionDubError.noAudio }
        let length = CMBlockBufferGetDataLength(block)
        guard length % MemoryLayout<Float>.size == 0 else { throw MotionDubError.noAudio }
        var part = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        let status = part.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let destination = bytes.baseAddress else { return noErr }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: destination)
        }
        guard status == noErr else { throw MotionDubError.noAudio }
        return part
    }

    private static func energy(_ pcm: [Float], from: Int, to: Int) -> Float {
        pcm[from..<to].reduce(Float(0)) { $0 + $1 * $1 } / Float(max(1, to - from))
    }

    private static func quietCut(_ pcm: [Float]) -> Int {
        let hop = pcmRate / 5
        guard pcm.count > hop * 13 else { return pcm.count }
        return stride(from: pcm.count - hop * 12, through: pcm.count, by: hop).min {
            energy(pcm, from: $0 - hop, to: $0) < energy(pcm, from: $1 - hop, to: $1)
        } ?? pcm.count
    }

    private static func appendCue(_ pcm: [Float], offset: Double, coverage: inout MotionDubCueCoverage,
                                  to cues: inout [MotionDubCue]) async throws {
        if pcm.isEmpty { return }
        let windowEnd = offset + Double(pcm.count) / Double(pcmRate)
        for uncovered in coverage.gaps(from: offset, to: windowEnd) {
            try Task.checkCancellation()
            let hop = pcmRate / 5
            var first = max(0, min(pcm.count, Int(((uncovered.0 - offset) * Double(pcmRate)).rounded())))
            var last = max(first, min(pcm.count, Int(((uncovered.1 - offset) * Double(pcmRate)).rounded())))
            while first + hop < last && energy(pcm, from: first, to: first + hop) < 0.000_03 { first += hop }
            while last - hop > first && energy(pcm, from: last - hop, to: last) < 0.000_03 { last -= hop }
            if last - first >= pcmRate / 3, energy(pcm, from: first, to: last) >= 0.000_03,
               let text = await LiveWhisperTranscriber.shared.transcribe(Array(pcm[first..<last]), language: nil),
               isPredominantlyHebrew(text), text.count <= 350 {
                cues.append(MotionDubCue(start: offset + Double(first) / Double(pcmRate),
                                         end: offset + Double(last) / Double(pcmRate), hebrew: text, source: "Whisper local"))
            }
        }
    }

    private static func isPredominantlyHebrew(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let hebrew = letters.filter { (0x05D0...0x05EA).contains($0.value) || (0xFB1D...0xFB4F).contains($0.value) }
        return !hebrew.isEmpty && hebrew.count * 2 > letters.count
    }

}

enum MotionTitleStyle: String, CaseIterable, Identifiable {
    case lift = "Glissement"
    case fade = "Fondu"
    var id: String { rawValue }
}

private enum MotionError: LocalizedError {
    case noVideo, tooLong, noVoice, audioFailed, voiceTimeout, narrationTooLong, exportFailed
    var errorDescription: String? {
        switch self {
        case .noVideo: return "Cette vidéo est illisible ou ne contient pas d’image."
        case .tooLong: return "Choisis une vidéo de 3 minutes maximum."
        case .noVoice: return "La voix choisie n’est plus disponible. Choisis une autre voix de l’iPhone."
        case .audioFailed: return "L’iPhone n’a pas produit de voix off. Essaie une autre voix ou laisse le texte vide."
        case .voiceTimeout: return "La voix choisie n’a pas répondu. Essaie une autre voix."
        case .narrationTooLong: return "La voix off est plus longue que ta vidéo. Raccourcis le texte ou choisis une vidéo plus longue."
        case .exportFailed: return "L’iPhone n’a pas pu générer le MP4 avec cette vidéo."
        }
    }
}

private enum MotionLocalFiles {
    static func folder(_ prefix: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LAM-Motion-" + prefix + "-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    static func copyMovie(_ source: URL) throws -> URL {
        let open = source.startAccessingSecurityScopedResource()
        defer { if open { source.stopAccessingSecurityScopedResource() } }
        let target = try folder("Import")
        var coordinationError: NSError?
        var outcome: Result<URL, Error> = .failure(MotionError.noVideo)
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { coordinated in
            outcome = Result {
                let name = coordinated.lastPathComponent
                let copy = target.appendingPathComponent(name.isEmpty ? "Vidéo.mov" : name)
                try FileManager.default.copyItem(at: coordinated, to: copy)
                return copy
            }
        }
        do {
            if let coordinationError { throw coordinationError }
            return try outcome.get()
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }
}

/// AVFoundation emits one final zero-frame PCM buffer. Handle terminal paths once.
private final class MotionSpeechWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var waiter: CheckedContinuation<Void, Error>?
    private var file: AVAudioFile?
    private var frames = 0
    private let url: URL

    init(_ url: URL, continuation: CheckedContinuation<Void, Error>) {
        self.url = url
        self.waiter = continuation
    }

    func append(_ audio: AVAudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard waiter != nil else { return }
        guard let data = audio as? AVAudioPCMBuffer else {
            finish(error: MotionError.audioFailed)
            return
        }
        guard data.frameLength > 0 else {
            finish(error: frames > 0 ? nil : MotionError.audioFailed)
            return
        }
        do {
            if file == nil {
                file = try AVAudioFile(forWriting: url, settings: data.format.settings,
                                       commonFormat: data.format.commonFormat, interleaved: data.format.isInterleaved)
            }
            try file?.write(from: data)
            frames += Int(data.frameLength)
        } catch { finish(error: error) }
    }

    func timeout() {
        lock.lock()
        defer { lock.unlock() }
        finish(error: MotionError.voiceTimeout)
    }

    private func finish(error: Error?) {
        guard let waiter else { return }
        self.waiter = nil
        file = nil // Flush CAF prior to reading it.
        if let error { waiter.resume(throwing: error) } else { waiter.resume() }
    }
}

@MainActor
private enum MotionDesignExporter {
    static func render(input: URL, title: String, style: MotionTitleStyle,
                       narration: String, voiceID: String) async throws -> URL {
        let source = AVURLAsset(url: input)
        guard let video = try await source.loadTracks(withMediaType: .video).first else { throw MotionError.noVideo }
        let trackRange = try await video.load(.timeRange)
        let duration = trackRange.duration
        guard duration.seconds.isFinite, duration.seconds > 0.1 else { throw MotionError.noVideo }
        guard duration.seconds <= 180 else { throw MotionError.tooLong }

        let work = try MotionLocalFiles.folder("Export")
        var keep = false
        defer {
            if !keep { try? FileManager.default.removeItem(at: work) }
            else { try? FileManager.default.removeItem(at: work.appendingPathComponent("Voix.caf")) }
        }
        let composition = AVMutableComposition()
        guard let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MotionError.exportFailed }
        try target.insertTimeRange(trackRange, of: video, at: .zero)

        var audioTracks = [AVAudioMixInputParameters]()
        var originalControls: AVMutableAudioMixInputParameters?
        if let sourceSound = try await source.loadTracks(withMediaType: .audio).first,
           let targetSound = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let soundRange = try await sourceSound.load(.timeRange)
            let overlap = trackRange.intersection(soundRange)
            if overlap.isValid, overlap.duration.seconds > 0 {
                try targetSound.insertTimeRange(overlap, of: sourceSound, at: overlap.start - trackRange.start)
                let parameters = AVMutableAudioMixInputParameters(track: targetSound)
                audioTracks.append(parameters)
                originalControls = parameters
            }
        }

        if !narration.isEmpty {
            guard let voice = AVSpeechSynthesisVoice(identifier: voiceID) else { throw MotionError.noVoice }
            let speechURL = work.appendingPathComponent("Voix.caf")
            try await synthesize(narration, voice: voice, to: speechURL)
            let speech = AVURLAsset(url: speechURL)
            guard let voiceTrack = try await speech.loadTracks(withMediaType: .audio).first,
                  let targetVoice = composition.addMutableTrack(withMediaType: .audio,
                                                                  preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw MotionError.audioFailed }
            let range = try await voiceTrack.load(.timeRange)
            guard range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw MotionError.audioFailed }
            let start = CMTime(seconds: min(0.18, duration.seconds * 0.10), preferredTimescale: 600)
            let voiceEnd = start + range.duration
            guard CMTimeCompare(voiceEnd, duration) <= 0 else { throw MotionError.narrationTooLong }
            try targetVoice.insertTimeRange(range, of: voiceTrack, at: start)
            originalControls?.setVolume(0.22, at: .zero)
            if CMTimeCompare(voiceEnd, duration) < 0 {
                let ramp = CMTime(seconds: min(0.28, max(0, duration.seconds - voiceEnd.seconds)), preferredTimescale: 600)
                if ramp.seconds > 0 {
                    originalControls?.setVolumeRamp(fromStartVolume: 0.22, toEndVolume: 1,
                                                      timeRange: CMTimeRange(start: voiceEnd, duration: ramp))
                }
            }
        }

        let size = try await video.load(.naturalSize)
        let preferred = try await video.load(.preferredTransform)
        let oriented = CGRect(origin: .zero, size: size).applying(preferred).standardized
        guard oriented.width.isFinite, oriented.height.isFinite, oriented.width >= 2, oriented.height >= 2 else {
            throw MotionError.noVideo
        }
        let cap = min(1.0, 1920 / max(oriented.width, oriented.height))
        let width = floor(oriented.width * cap / 2) * 2
        let height = floor(oriented.height * cap / 2) * 2
        guard width >= 2, height >= 2 else { throw MotionError.noVideo }
        let renderSize = CGSize(width: width, height: height)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let placement = AVMutableVideoCompositionLayerInstruction(assetTrack: target)
        let corrected = preferred.concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
            .concatenating(CGAffineTransform(scaleX: width / oriented.width, y: height / oriented.height))
        placement.setTransform(corrected, at: .zero)
        instruction.layerInstructions = [placement]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        let inputFPS = try await video.load(.nominalFrameRate)
        let fps: Int32 = inputFPS.isFinite && inputFPS >= 1 ? Int32(min(60, inputFPS.rounded())) : 30
        videoComposition.frameDuration = CMTime(value: 1, timescale: fps)
        videoComposition.instructions = [instruction]
        videoComposition.animationTool = animation(title, style: style, size: renderSize, duration: duration.seconds)

        let out = work.appendingPathComponent("Motion Design.mp4")
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mp4) else { throw MotionError.exportFailed }
        session.videoComposition = videoComposition
        if !audioTracks.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioTracks
            session.audioMix = mix
        }
        session.outputURL = out
        session.outputFileType = .mp4
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            session.exportAsynchronously {
                switch session.status {
                case .completed: waiter.resume()
                case .cancelled: waiter.resume(throwing: CancellationError())
                default: waiter.resume(throwing: session.error ?? MotionError.exportFailed)
                }
            }
        }
        keep = true
        return out
    }

    static func frenchVoice(voiceID: String) -> AVSpeechSynthesisVoice? {
        let french = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("fr-") }
        if !voiceID.isEmpty { return french.first { $0.identifier == voiceID } }
        return french.first { $0.language == "fr-FR" && $0.quality == .default } ?? french.first
    }

    static func renderDub(input: URL, cues: [MotionDubCue], volume: Float, voiceID: String,
                          progress: ((Int, Int) -> Void)? = nil) async throws -> URL {
        let source = AVURLAsset(url: input)
        guard let video = try await source.loadTracks(withMediaType: .video).first else { throw MotionError.noVideo }
        let range = try await video.load(.timeRange)
        let duration = range.duration.seconds
        guard duration.isFinite, duration > 0.1 else { throw MotionError.noVideo }
        guard !cues.isEmpty, cues.allSatisfy({ !$0.french.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw MotionDubError.emptyTranslation }

        guard let voice = frenchVoice(voiceID: voiceID) else { throw MotionError.noVoice }
        let folder = try MotionLocalFiles.folder("Doublage")
        let segments = folder.appendingPathComponent("segments", isDirectory: true)
        var keep = false
        defer { try? FileManager.default.removeItem(at: keep ? segments : folder) }
        try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: false)
        let composition = AVMutableComposition()
        guard let image = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let narration = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MotionError.exportFailed }
        try image.insertTimeRange(range, of: video, at: .zero)
        image.preferredTransform = try await video.load(.preferredTransform)
        var originalControls: AVMutableAudioMixInputParameters?
        if let sourceSound = try await source.loadTracks(withMediaType: .audio).first,
           let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let soundRange = try await sourceSound.load(.timeRange)
            let overlap = range.intersection(soundRange)
            if overlap.isValid, overlap.duration.seconds > 0 {
                try target.insertTimeRange(overlap, of: sourceSound, at: overlap.start - range.start)
                originalControls = AVMutableAudioMixInputParameters(track: target)
            }
        }

        let ordered = cues.sorted { $0.start < $1.start }
        var duck: [(start: Double, end: Double)] = []
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }
        var position = 0.0
        for (index, cue) in ordered.enumerated() {
            try Task.checkCancellation()
            progress?(index + 1, ordered.count)
            let line = cue.french.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = max(position, cue.start)
            let nextStart = index < ordered.count - 1 ? min(duration, ordered[index + 1].start) : duration
            // A short extension into a pause is nicer than rushing every line.
            let room = min(nextStart, cue.end + 1.2) - start
            guard room >= 0.2, line.count <= 350 else { throw MotionDubError.longPassage(cue.start) }
            let speechURL = segments.appendingPathComponent("voix-\(index).caf")
            let rate = min(0.59, AVSpeechUtteranceDefaultSpeechRate + (Double(line.count) / room > 15 ? 0.08 : 0))
            try await synthesize(line, voice: voice, to: speechURL, rate: rate)
            let speech = AVURLAsset(url: speechURL)
            guard let track = try await speech.loadTracks(withMediaType: .audio).first else { throw MotionError.audioFailed }
            let segment = try await track.load(.timeRange)
            let natural = segment.duration.seconds
            guard natural.isFinite, natural > 0 else { throw MotionError.audioFailed }
            // Never cut a word to fit the slot. Correct or shorten the French when too dense.
            guard natural <= room * 1.22 else { throw MotionDubError.longPassage(cue.start) }
            try narration.insertTimeRange(segment, of: track, at: time(start))
            let fitted = min(room, natural)
            if natural > room {
                narration.scaleTimeRange(CMTimeRange(start: time(start), duration: segment.duration),
                                         toDuration: time(fitted))
            }
            position = start + fitted
            if let last = duck.last, start - last.end < 0.24 {
                duck[duck.count - 1].end = position
            } else {
                duck.append((start, position))
            }
        }

        let original = min(1, max(0, volume))
        if let originalControls {
            originalControls.setVolume(1, at: .zero)
            for entry in duck {
                let rampFrom = max(0, entry.start - 0.12)
                if rampFrom < entry.start {
                    originalControls.setVolumeRamp(fromStartVolume: 1, toEndVolume: original,
                                                   timeRange: CMTimeRange(start: time(rampFrom), end: time(entry.start)))
                }
                originalControls.setVolume(original, at: time(entry.start))
                let rampTo = min(duration, entry.end + 0.12)
                if rampTo > entry.end {
                    originalControls.setVolumeRamp(fromStartVolume: original, toEndVolume: 1,
                                                   timeRange: CMTimeRange(start: time(entry.end), end: time(rampTo)))
                }
            }
        }
        let voiceControls = AVMutableAudioMixInputParameters(track: narration)
        voiceControls.setVolume(0.94, at: .zero)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [voiceControls] + (originalControls.map { [$0] } ?? [])
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mp4) else { throw MotionError.exportFailed }
        session.audioMix = mix
        let output = folder.appendingPathComponent("Doublage français.mp4")
        session.outputURL = output
        session.outputFileType = .mp4
        try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                session.exportAsynchronously {
                    switch session.status {
                    case .completed: waiter.resume()
                    case .cancelled: waiter.resume(throwing: CancellationError())
                    default: waiter.resume(throwing: session.error ?? MotionError.exportFailed)
                    }
                }
            }
        }, onCancel: { session.cancelExport() })
        keep = true
        return output
    }

    private static func synthesize(_ text: String, voice: AVSpeechSynthesisVoice, to url: URL, rate: Float = AVSpeechUtteranceDefaultSpeechRate) async throws {
        let synth = AVSpeechSynthesizer()
        defer { _ = synth.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            let writer = MotionSpeechWriter(url, continuation: waiter)
            synth.write(utterance) { writer.append($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 55) { writer.timeout() }
        }
    }

    private static func animation(_ title: String, style: MotionTitleStyle, size: CGSize,
                                  duration: Double) -> AVVideoCompositionCoreAnimationTool {
        let parent = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        let video = CALayer()
        video.frame = parent.bounds
        parent.addSublayer(video)

        let font = min(size.width * 0.058, size.height * 0.08)
        let inset = size.width * 0.064, panelHeight = font * 3.13
        let panel = CALayer()
        panel.frame = CGRect(x: inset, y: size.height * 0.125,
                             width: size.width - 2 * inset, height: panelHeight)
        panel.cornerRadius = font * 0.38
        panel.backgroundColor = CGColor(red: 0.135, green: 0.075, blue: 0.135, alpha: 0.88)
        panel.opacity = 0
        parent.addSublayer(panel)

        let accent = CALayer()
        accent.frame = CGRect(x: font * 0.29, y: font * 0.64,
                              width: font * 0.09, height: panelHeight - font * 1.28)
        accent.cornerRadius = font * 0.045
        accent.backgroundColor = CGColor(red: 0.94, green: 0.63, blue: 0.76, alpha: 1)
        panel.addSublayer(accent)

        let label = CATextLayer()
        label.frame = CGRect(x: font * 0.65, y: font * 0.38,
                             width: panel.bounds.width - font * 1.2, height: panelHeight - font * 0.76)
        label.string = title
        label.font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, font, nil)
        label.fontSize = font
        label.foregroundColor = CGColor(red: 1, green: 0.96, blue: 0.98, alpha: 1)
        label.alignmentMode = .natural
        label.isWrapped = true
        label.truncationMode = .end
        label.contentsScale = 1
        panel.addSublayer(label)

        let seconds = min(duration, 3.5)
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0]
        opacity.keyTimes = [0, 0.16, 0.81, 1]
        opacity.beginTime = AVCoreAnimationBeginTimeAtZero
        opacity.duration = seconds
        opacity.fillMode = .both
        opacity.isRemovedOnCompletion = false
        panel.add(opacity, forKey: "motion-title-opacity")
        if style == .lift {
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = -font * 0.95
            slide.toValue = 0
            slide.beginTime = AVCoreAnimationBeginTimeAtZero
            slide.duration = seconds * 0.22
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            slide.fillMode = .both
            slide.isRemovedOnCompletion = false
            panel.add(slide, forKey: "motion-title-slide")
        }
        return AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: parent)
    }
}
