import SwiftUI
import UniformTypeIdentifiers
@preconcurrency import AVFoundation
import CoreText
import QuartzCore

/// Raphaël's local motion-design pilot. Present as a sheet only after an explicit user tap.
@available(iOS 16.0, *)
@MainActor
struct MotionDesignStudioView: View {
    @Environment(\.dismiss) private var dismiss
    private let initialMovie: URL?
    @State private var initialMovieUsed = false
    @State private var importOpen = false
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

    init(initialMovie: URL? = nil) { self.initialMovie = initialMovie }

    var body: some View {
        NavigationStack {
            Form {
                Section("Vidéo locale") {
                    Button(input == nil ? "Importer une vidéo" : "Changer de vidéo") { importOpen = true }
                        .disabled(busy)
                    if let input { Label(input.lastPathComponent, systemImage: "film").lineLimit(1) }
                    Text("Monte une vidéo jusqu’à 3 minutes. Rien n’est envoyé en ligne.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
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
                Section("MP4") {
                    Button("Générer le montage") { export() }
                        .disabled(busy || input == nil || cleanTitle.isEmpty || (!cleanNarration.isEmpty && voiceID.isEmpty))
                    if busy { ProgressView("Préparation du montage sur l’iPhone…") }
                    if let details { Text(details).font(.footnote) }
                    if let output, !busy { ShareLink(item: output) { Label("Partager le MP4", systemImage: "square.and.arrow.up") } }
                }
            }
            .disabled(busy)
            .navigationTitle("Motion Design")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .interactiveDismissDisabled(busy)
            .fileImporter(isPresented: $importOpen, allowedContentTypes: [.movie]) { result in
                switch result {
                case let .success(picked): importMovie(picked)
                case let .failure(error): details = error.localizedDescription
                }
            }
        }
        .task {
            if let initialMovie, !initialMovieUsed {
                initialMovieUsed = true
                importMovie(initialMovie)
            }
        }
        .onDisappear {
            if let input, !busy { try? FileManager.default.removeItem(at: input.deletingLastPathComponent()) }
            // Exported items remain in temporary storage for an outstanding share sheet or OS cleanup.
        }
    }

    private func importMovie(_ picked: URL) {
        guard !busy else { return }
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
                output = nil
            } catch { details = error.localizedDescription }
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

    private static func synthesize(_ text: String, voice: AVSpeechSynthesisVoice, to url: URL) async throws {
        let synth = AVSpeechSynthesizer()
        defer { _ = synth.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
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
