import AVFoundation
import Combine
import SwiftUI
#if canImport(Translation) && compiler(>=6.2)
import Translation
#endif
import UIKit

/// Translate Live : maquette iPhone paysage validée (FR en haut, HE en bas).
@available(iOS 16.2, *)
public struct LiveTranslationView: View {
    @Environment(\.locale) private var appLocale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .title) private var transcriptTextSize: CGFloat = 34
    @ObservedObject private var session = LiveTranslationSession.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @State private var showKeyboardNotice = false

    public init() {}

    private var pair: LiveLanguagePair { session.languagePair }
    private var items: [LiveTranscriptItem] {
        session.items.filter {
            $0.isSpeech && $0.originalLanguage == pair.sourceLanguage && $0.targetLanguage == pair.targetLanguage
        }
    }
    private var translatedText: String {
        items.map(\.translatedText).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private var originalText: String {
        items.map(\.originalText).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func direction(for code: String) -> LayoutDirection {
        LiveLanguagePair.isRightToLeft(code) ? .rightToLeft : .leftToRight
    }

    public var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            let tablet = UIDevice.current.userInterfaceIdiom == .pad
            // A narrow iPad window (Split View / Stage Manager) uses the single-column layout.
            let sideBySide = tablet && horizontalSizeClass == .regular
                && landscape && geometry.size.width >= 760
            VStack(spacing: tablet ? 8 : 0) {
                header(forTablet: tablet)
                    .frame(minHeight: tablet ? 54 : (landscape ? 42 : 58))
                transcriptPanels(sideBySide: sideBySide, tablet: tablet)
                footer(forTablet: tablet)
                    .frame(minHeight: tablet ? 72 : (landscape ? 54 : 74))
            }
            .padding(.horizontal, tablet ? 20 : (landscape ? 9 : 12))
            .frame(maxWidth: tablet ? 1280 : .infinity, maxHeight: .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .onAppear {
            SarahTranslationOrientation.setLive(true)
        }
        .onDisappear {
            if session.microphoneSource != .watch { session.stop() }
            SarahTranslationOrientation.setLive(false)
        }
        .sheet(isPresented: $showSettings) {
            LiveTranslationSettingsView()
                .presentationDetents([.medium, .large])
        }
        .alert("Clavier", isPresented: $showKeyboardNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("La saisie clavier arrive dans une prochaine version.")
        }
    }

    private func header(forTablet tablet: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                session.stop()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: tablet ? 44 : 32, height: tablet ? 44 : 32)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .accessibilityLabel("Retour")
            .accessibilityIdentifier("lam.translate-live.close")
            Image(systemName: "infinity")
                .font(.title2.weight(.bold))
                .foregroundStyle(LinearGradient(colors: [.blue, .purple],
                                                startPoint: .leading, endPoint: .trailing))
            Text("Sarahia").font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Circle().fill(session.isActive && session.recognitionNotice == nil ? .red : .gray).frame(width: 8, height: 8)
                Text(LocalizedStringKey(session.isActive ? (session.microphoneSource == .watch ? "WATCH" : (tablet ? "IPAD" : "IPHONE")) : "PRÊT"))
                    .font(.system(size: 14, weight: .bold))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.red.opacity(0.13)))
            .overlay(Capsule().stroke(Color.red.opacity(0.65)))
            Spacer(minLength: 4)
            Image(systemName: "waveform").foregroundStyle(.blue)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .frame(width: tablet ? 44 : 32, height: tablet ? 44 : 32)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .accessibilityLabel("Réglages de Translate Live")
            .accessibilityIdentifier("lam.translate-live.settings")
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func transcriptPanels(sideBySide: Bool, tablet: Bool) -> some View {
        if sideBySide {
            HStack(spacing: 0) {
                sourcePanel(tablet: tablet)
                Rectangle().fill(Color.cyan).frame(width: 1).accessibilityHidden(true)
                translatedPanel(tablet: tablet)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("lam.translate-live.layout.columns")
        } else {
            VStack(spacing: 0) {
                translatedPanel(tablet: tablet)
                Rectangle().fill(Color.cyan).frame(height: 1).accessibilityHidden(true)
                sourcePanel(tablet: tablet)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("lam.translate-live.layout.stack")
        }
    }

    private func translatedPanel(tablet: Bool) -> some View {
        let name = (appLocale.localizedString(forLanguageCode: pair.targetLanguage) ?? pair.targetName)
            .uppercased(with: appLocale)
        return panel(label: "\(pair.targetFlag)  \(name)", content: translatedText,
                     placeholder: "La traduction s'affichera ici",
                     color: Color(red: 0.008, green: 0.02, blue: 0.075),
                     direction: direction(for: pair.targetLanguage), tablet: tablet,
                     id: "lam.translate-live.translated")
    }

    private func sourcePanel(tablet: Bool) -> some View {
        let name = (appLocale.localizedString(forLanguageCode: pair.sourceLanguage) ?? pair.sourceName)
            .uppercased(with: appLocale)
        return panel(label: "\(pair.sourceFlag)  \(name)", content: originalText,
                     placeholder: "Le texte entendu s’affichera ici",
                     color: Color(red: 0.015, green: 0.21, blue: 0.63),
                     direction: direction(for: pair.sourceLanguage), tablet: tablet,
                     id: "lam.translate-live.source")
    }

    private func panel(label: String, content: String, placeholder: LocalizedStringKey,
                       color: Color, direction: LayoutDirection, tablet: Bool, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(tablet ? .subheadline.bold() : .system(size: 12, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.leading, tablet ? 20 : 12).padding(.top, tablet ? 14 : 7)
            ScrollViewReader { reader in
                ScrollView(showsIndicators: false) {
                    VStack {
                        (content.isEmpty ? Text(placeholder) : Text(verbatim: content))
                            .font(.system(size: transcriptTextSize, weight: .bold))
                            .foregroundStyle(content.isEmpty ? .white.opacity(0.45) : .white)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, tablet ? 20 : 12)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .frame(maxWidth: .infinity)
                }
                .environment(\.layoutDirection, direction)
                .onChange(of: content) { _ in
                    withAnimation(.easeOut(duration: 0.12)) {
                        reader.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    private func footer(forTablet tablet: Bool) -> some View {
        HStack {
            // Bouton clavier masqué tant que la saisie au clavier n'existe pas :
            // un bouton sans fonction est refusé par la vérification App Store (2.1).
            // L'espace est conservé pour garder la mise en page validée.
            Color.clear.frame(width: 38, height: 38)
            Spacer()
            Button {
                if session.isActive { session.toggleMute() }
                else { session.startPhone(voiceEnabled: pair.isVoiceEnabled) }
            } label: {
                Image(systemName: session.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 24))
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(.black))
                    .overlay(Circle().stroke(
                        LinearGradient(colors: [.blue, .purple],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 3))
                    .shadow(color: .blue.opacity(0.7), radius: 8)
            }
            .accessibilityLabel(Text(LocalizedStringKey(!session.isActive
                ? (tablet ? "Démarrer sur l’iPad" : "Démarrer sur l’iPhone")
                : (session.isMuted ? "Réactiver le micro" : "Couper le micro"))))
            .accessibilityIdentifier("lam.translate-live.microphone")
            Spacer()
            Button { session.toggleVoice() } label: {
                Image(systemName: session.languagePair.isVoiceEnabled
                      ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(width: tablet ? 44 : 38, height: tablet ? 44 : 38)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .accessibilityLabel(Text(session.languagePair.isVoiceEnabled ? "Couper la voix" : "Activer la voix"))
            .accessibilityIdentifier("lam.translate-live.voice")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(maxWidth: tablet ? 420 : .infinity)
        .overlay(alignment: .top) {
            if let error = session.lastError ?? session.recognitionNotice {
                Text(error).font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(2).offset(y: -22)
            }
        }
    }
}

@available(iOS 16.2, *)
private struct LiveTranslationSettingsView: View {
    private enum Device: String, CaseIterable {
        case phone, headphones, watch
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = LiveTranslationSession.shared
    @ObservedObject private var watch = SarahWatchBridge.shared
    @State private var route = AVAudioSession.sharedInstance().currentRoute
    @State private var lastWatchLevelAt = Date.distantPast
    @State private var watchLevel: Float = 0
    @State private var voiceSelection = ""
    @State private var voices: [AVSpeechSynthesisVoice] = []
    private let languages = ["he", "fr", "en"]

    private var pair: LiveLanguagePair { session.languagePair }
    private var headphoneOutput: AVAudioSessionPortDescription? {
        route.outputs.first {
            [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }
    private var isAirPodsOutput: Bool {
        guard let headphoneOutput else { return false }
        let name = headphoneOutput.portName
        return name.localizedCaseInsensitiveContains("AirPods") || AirPodsTranslationSupport.connectedName != nil
    }
    private var activeDevice: Device? {
        guard session.isActive else { return nil }
        if session.microphoneSource == .watch { return .watch }
        return session.headphonesOnly ? .headphones : .phone
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Appareils") {
                    ForEach(Device.allCases, id: \.self) { device in
                        deviceRow(device)
                    }
                    if activeDevice == .watch {
                        watchMicrophoneMeter
                    }
                    if session.isActive {
                        LabeledContent("Micro utilisé", value: session.microphoneSource == .watch
                                       ? "Apple Watch" : (route.inputs.first?.portName ?? "iPhone"))
                        LabeledContent("Sortie audio", value: route.outputs.isEmpty ? "Indisponible" : route.outputs.map(\.portName).joined(separator: ", "))
                    }
                    LabeledContent("Reconnaissance", value: session.recognitionModeLabel)
                    if let error = session.lastError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                }

                Section("Langues") {
                    languagePicker("Langue parlée", isSource: true)
                    languagePicker("Traduire en", isSource: false)
                    if pair.sourceLanguage == "en" || pair.targetLanguage == "en" {
                        Picker("Accent anglais", selection: Binding(
                            get: { session.englishAccent },
                            set: { session.setEnglishAccent($0) }
                        )) {
                            ForEach(session.englishAccentChoices, id: \.self) { code in
                                Text(LiveEnglishAccent.label(for: code)).tag(code)
                            }
                        }
                        Text("Utilisé pour écouter ou lire l’anglais si disponible sur l’iPhone. Sinon, l’app utilise l’anglais général.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        session.swapLanguages()
                    } label: {
                        Label("Inverser les langues", systemImage: "arrow.left.arrow.right")
                    }
                    OfflineLiveLanguageRow(source: pair.sourceLanguage, target: pair.targetLanguage)
                    #if canImport(Translation) && compiler(>=6.2)
                    if #available(iOS 26.0, *) {
                        AppleOfflineTranslationPackRow(source: pair.sourceLanguage, target: pair.targetLanguage)
                            .id(pair.sourceLanguage + "|" + pair.targetLanguage)
                    }
                    #endif
                }

                Section("Voix") {
                    Toggle("Écoute continue sur Apple Watch", isOn: $session.prioritizesContinuousWatchListening)
                    Text("Avec le micro de la montre, le texte continue de s’afficher. La lecture audio utilise des écouteurs pour ne pas se réenregistrer.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("Lire la traduction à voix haute", isOn: Binding(
                        get: { session.languagePair.isVoiceEnabled },
                        set: { enabled in
                            if enabled != session.languagePair.isVoiceEnabled { session.toggleVoice() }
                        }))
                    Picker("Voix de lecture", selection: Binding(
                        get: { voiceSelection },
                        set: { id in
                            LiveSpeechTranslationPipeline.saveVoice(id: id, for: pair.targetLanguage)
                            voiceSelection = LiveSpeechTranslationPipeline.selectedVoiceID(for: pair.targetLanguage)
                        })) {
                        Text("Automatique").tag("")
                        ForEach(voices, id: \.identifier) { voice in
                            Text(voiceLabel(voice)).tag(voice.identifier)
                        }
                    }
                    Text("Voix de \(pair.targetName.lowercased()) disponibles sur cet iPhone. Certaines voix s’ajoutent dans Réglages → Accessibilité.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button("Effacer la transcription", role: .destructive) { session.clearTranscript() }
                }
            }
            .navigationTitle("Translate Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Fermer") { dismiss() }
            }}
        }
        .onAppear(perform: refreshVoices)
        .onChange(of: pair.targetLanguage) { _ in refreshVoices() }
        .onChange(of: session.englishAccent) { _ in refreshVoices() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            route = AVAudioSession.sharedInstance().currentRoute
        }
        .onReceive(session.$micEnergy.dropFirst()) { level in
            guard session.isActive, session.microphoneSource == .watch, !session.isMuted else { return }
            watchLevel = level
            lastWatchLevelAt = Date()
        }
        .onChange(of: activeDevice) { _ in lastWatchLevelAt = .distantPast }
        .onChange(of: session.isMuted) { muted in
            if muted { lastWatchLevelAt = .distantPast }
        }
    }

    private func deviceRow(_ device: Device) -> some View {
        let title: String
        let detail: String
        let symbol: String
        let available: Bool
        switch device {
        case .phone:
            title = "iPhone"
            detail = "Utiliser le micro de l’iPhone"
            symbol = "iphone"
            available = true
        case .headphones:
            title = isAirPodsOutput ? "AirPods" : "AirPods / écouteurs"
            detail = headphoneOutput.map { "Sortie audio : \($0.portName)" } ?? "Aucun écouteur sur la sortie audio"
            symbol = isAirPodsOutput || headphoneOutput == nil ? "airpodspro" : "headphones"
            available = headphoneOutput != nil
        case .watch:
            title = "Apple Watch"
            detail = !watch.isWatchInstalled ? "Non détectée"
                : watch.isWatchReachable ? "Joignable"
                : "Jumelée, liaison non disponible pour le moment"
            symbol = "applewatch"
            available = watch.isWatchInstalled && watch.isWatchReachable
        }
        return Button {
            selectDevice(device)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 38)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if activeDevice == device {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                }
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(!available && activeDevice != device)
        .accessibilityAddTraits(activeDevice == device ? .isSelected : [])
    }

    private var watchMicrophoneMeter: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let recent = !session.isMuted && context.date.timeIntervalSince(lastWatchLevelAt) < 1
            let level = recent ? min(max(Double(watchLevel), 0), 1) : 0
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: level) {
                    Label("Micro de la montre", systemImage: "waveform")
                }
                Text(LocalizedStringKey(session.isMuted ? "Micro coupé" : (recent ? "Signal reçu sur l’iPhone" : "En attente d’audio")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func selectDevice(_ device: Device) {
        guard activeDevice != device else { return }
        let voiceEnabled = pair.isVoiceEnabled
        if device == .watch {
            guard watch.isWatchInstalled, watch.isWatchReachable else { return }
            session.stop()
            if !watch.requestStart() {
                session.setWatchError("Apple Watch non joignable. Ouvre LAM sur la montre puis réessaie.")
            }
        } else {
            guard device == .phone || headphoneOutput != nil else { return }
            session.stop()
            session.startPhone(voiceEnabled: voiceEnabled, headphonesOnly: device == .headphones)
        }
    }

    private func languagePicker(_ title: LocalizedStringKey, isSource: Bool) -> some View {
        Picker(title, selection: Binding(
            get: { isSource ? pair.sourceLanguage : pair.targetLanguage },
            set: { code in
                var next = pair
                if isSource {
                    if code == next.targetLanguage { next.targetLanguage = next.sourceLanguage }
                    next.sourceLanguage = code
                } else {
                    if code == next.sourceLanguage { next.sourceLanguage = next.targetLanguage }
                    next.targetLanguage = code
                }
                if next != pair { session.setLanguages(next) }
            })) {
            ForEach(languages, id: \.self) { code in
                Text("\(LiveLanguagePair.flag(for: code))  \(LiveLanguagePair.name(for: code))").tag(code)
            }
        }
    }

    private func refreshVoices() {
        let code = pair.targetLanguage
        voices = LiveSpeechTranslationPipeline.systemVoices(for: code)
        voiceSelection = LiveSpeechTranslationPipeline.selectedVoiceID(for: code)
    }

    private func voiceLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        let region = Locale(identifier: "fr").localizedString(forIdentifier: voice.language) ?? voice.language
        let quality = voice.quality == .premium ? " · Premium" : (voice.quality == .enhanced ? " · Améliorée" : "")
        let timbre = voice.gender == .female ? " · Féminine" : (voice.gender == .male ? " · Masculine" : "")
        return "\(voice.name) · \(region)\(timbre)\(quality)"
    }
}

enum SarahTranslationOrientation {
    static var isLive = false
    static func setLive(_ value: Bool) {
        // iPad follows the window/device, including when a Translate Live cover is open.
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        isLive = value
        if #available(iOS 16.0, *) {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return }
            let mask: UIInterfaceOrientationMask = value ? .landscape : .portrait
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                print("[Translate Live] Rotation : \(error.localizedDescription)")
            }
            scene.windows.first?.rootViewController?
                .setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}

#if canImport(Translation) && compiler(>=6.2)
/// Les modèles sont gérés par iOS et partagés avec l’application Traduire.
@available(iOS 26.0, *)
private struct AppleOfflineTranslationPackRow: View {
    let source: String
    let target: String
    @State private var status: TranslationEngine.OnDeviceStatus?
    @State private var configuration: TranslationSession.Configuration?
    @State private var downloading = false
    @State private var downloadMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let status {
                switch status {
                case .installed:
                    Label("Packs Apple installés pour cette paire", systemImage: "checkmark.circle")
                case .downloadable:
                    Button {
                        guard !downloading else { return }
                        downloadMessage = nil
                        downloading = true
                        configuration = TranslationSession.Configuration(
                            source: Locale.Language(identifier: source),
                            target: Locale.Language(identifier: target)
                        )
                    } label: {
                        Label(downloading ? "Préparation des packs Apple…" : "Télécharger les packs Apple",
                              systemImage: "arrow.down.circle")
                    }
                    .disabled(downloading)
                case .unsupported:
                    Label("Packs Apple indisponibles pour cette paire", systemImage: "info.circle")
                }
            } else {
                Text("Vérification des packs Apple…")
            }
            if let downloadMessage { Text(downloadMessage).font(.footnote).foregroundStyle(.secondary) }
        }
        .task {
            status = await TranslationEngine.shared.onDeviceStatus(from: source, to: target)
        }
        .translationTask(configuration) { translator in
            var failure: String?
            do { try await translator.prepareTranslation() }
            catch { failure = "Téléchargement annulé ou indisponible. Réessaie avec Internet." }
            guard !Task.isCancelled else { return }
            let checked = await TranslationEngine.shared.onDeviceStatus(from: source, to: target)
            guard !Task.isCancelled else { return }
            status = checked
            downloadMessage = failure
            downloading = false
            configuration = nil
        }
    }
}
#endif

/// Readiness of the exact selected direction, not a network reachability guess.
struct OfflineLiveLanguageRow: View {
    let source: String
    let target: String
    @State private var status: TranslationEngine.LivePackState?
    @State private var usesApple = false
    @State private var requested = false

    private var engine: TranslationEngine { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch status {
            case .none:
                Label("Vérification des langues hors ligne…", systemImage: "internaldrive")
            case .some(.ready):
                Label("Langues installées sur l’iPhone", systemImage: "checkmark.circle")
            case .some(.downloading):
                Label("Téléchargement des langues…", systemImage: "arrow.down.circle")
            case .some(.unavailable):
                if engine.isGoogleOfflineAvailable {
                    Button {
                        guard !requested else { return }
                        requested = true
                        engine.prepareOfflinePacks(for: [source, target])
                    } label: {
                        Label(requested ? "Préparation des langues…" : "Installer les langues hors ligne",
                              systemImage: "arrow.down.circle")
                    }
                    .disabled(requested)
                    Text("Internet est nécessaire pour l’installation des langues, pas pour traduire ensuite.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Label("Packs hors ligne indisponibles pour cette paire", systemImage: "info.circle")
                }
            }
        }
        .accessibilityIdentifier("lam.translate-live.offline-pack")
        .task(id: "\(source)|\(target)") {
            usesApple = false
            requested = false
            status = nil
            while !Task.isCancelled {
                #if canImport(Translation) && compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    let apple = await engine.onDeviceStatus(from: source, to: target)
                    guard !Task.isCancelled else { return }
                    if case .installed = apple { usesApple = true } else { usesApple = false }
                }
                #endif
                let current = usesApple ? TranslationEngine.LivePackState.ready
                    : engine.livePackState(from: source, to: target)
                if status != current { status = current }
                if current != .unavailable { requested = false }
                do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
                if requested { requested = false }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: TranslationEngine.offlinePairFinished)) { note in
            guard note.userInfo?["pair"] as? String == "\(source)|\(target)", !usesApple else { return }
            status = engine.livePackState(from: source, to: target)
            requested = false
        }
    }
}
