import SwiftUI
import Combine
import UIKit

/// Translate Live : maquette iPhone paysage validée (FR en haut, HE en bas).
@available(iOS 16.2, *)
public struct LiveTranslationView: View {
    @ObservedObject private var session = LiveTranslationSession.shared
    @ObservedObject private var watch = SarahWatchBridge.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingDevice = true
    @State private var waitingForWatch = false
    @State private var openedFromWatch = false
    @State private var watchRequestTime: Date?
    @State private var choiceError: String?
    private let devicePoll = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    public init() {}

    private var items: [LiveTranscriptItem] { session.items.filter { $0.isSpeech } }
    private var french: String {
        items.compactMap { item in
            item.originalLanguage == "fr" ? item.originalText :
                (item.targetLanguage == "fr" && item.translatedText != "…" ? item.translatedText : nil)
        }.filter { !$0.isEmpty }.joined(separator: " ")
    }
    private var hebrew: String {
        items.compactMap { item in
            item.originalLanguage == "he" ? item.originalText :
                (item.targetLanguage == "he" && item.translatedText != "…" ? item.translatedText : nil)
        }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    public var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            VStack(spacing: 0) {
                header.frame(height: landscape ? 42 : 58)
                if choosingDevice {
                    deviceChooser
                } else {
                VStack(spacing: 0) {
                    panel(label: "🇫🇷  FRANÇAIS", content: french,
                          placeholder: "La traduction s'affichera ici",
                          color: Color(red: 0.008, green: 0.02, blue: 0.075),
                          direction: .leftToRight)
                    directionControls
                    panel(label: "🇮🇱  HÉBREU", content: hebrew,
                          placeholder: "הטקסט יופיע כאן",
                          color: Color(red: 0.015, green: 0.21, blue: 0.63),
                          direction: .rightToLeft)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                if openedFromWatch && !session.isActive {
                    HStack(spacing: 8) {
                        if waitingForWatch { ProgressView().tint(.cyan) }
                        Text(waitingForWatch ? "Connexion à l’Apple Watch…" : (choiceError ?? "Relance Translate Live sur la montre."))
                            .font(.caption).foregroundStyle(.white)
                        if !waitingForWatch {
                            Button("Réessayer") {
                                choiceError = nil
                                waitingForWatch = true
                                watchRequestTime = Date()
                                _ = watch.requestStart()
                            }.font(.caption.bold()).foregroundStyle(.cyan)
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 5)
                }
                footer.frame(height: landscape ? 54 : 74)
                }
            }
            .padding(.horizontal, landscape ? 9 : 12)
            .background(Color.black.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .onAppear {
            SarahTranslationOrientation.setLive(true)
            if let id = watch.translationPresentationID {
                openWatchRoute(id)
            } else if session.isActive && session.microphoneSource == .watch {
                openedFromWatch = true
                choosingDevice = false
            } else {
                resetForNewSession()
            }
        }
        .onChange(of: watch.translationPresentationID) { id in
            if let id { openWatchRoute(id) }
        }
        .onDisappear {
            if waitingForWatch { SarahWatchBridge.shared.requestStop() }
            if session.microphoneSource != .watch { session.resetForNewSession() }
            SarahTranslationOrientation.setLive(false)
        }
        .onChange(of: scenePhase) { phase in
            // A phone session is deliberately fresh after leaving the app.
            // A separately started Watch session survives screen sleep until STOP.
            if phase == .background && session.microphoneSource != .watch && !openedFromWatch {
                resetForNewSession()
            }
        }
        .onReceive(devicePoll) { _ in
            guard waitingForWatch else { return }
            if session.isActive && session.microphoneSource == .watch {
                waitingForWatch = false
                watchRequestTime = nil
                choosingDevice = false
            } else if let start = watchRequestTime, Date().timeIntervalSince(start) >= (openedFromWatch ? 60 : 15) {
                waitingForWatch = false
                watchRequestTime = nil
                if !openedFromWatch { SarahWatchBridge.shared.requestStop() }
                choiceError = "La montre ne répond pas. Relance Translate Live sur la montre."
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    LabeledContent("Microphone", value: session.microphoneSource.rawValue)
                    LabeledContent("Apple Watch", value: watch.isWatchInstalled
                                   ? (watch.isWatchReachable ? "Connectée" : "Non joignable")
                                   : "Non détectée")
                    LabeledContent("Reconnaissance", value: session.recognitionModeLabel)
                    Toggle("Lire la traduction", isOn: Binding(
                        get: { session.languagePair.isVoiceEnabled },
                        set: { _ in session.toggleVoice() }))
                    Button("Inverser les langues") { session.swapLanguages() }
                    Button("Effacer la transcription") { session.clearTranscript() }
                }
                .navigationTitle("Translate Live")
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { showSettings = false }
                }}
            }
            .presentationDetents([.medium])
        }
 
    }

    private func openWatchRoute(_ id: UUID) {
        guard watch.translationPresentationID == id else { return }
        openedFromWatch = true
        choosingDevice = false
        choiceError = nil
        if session.isActive && session.microphoneSource != .watch {
            session.stop(notifyWatch: false)
        }
        if session.isActive && session.microphoneSource == .watch {
            waitingForWatch = false
            watchRequestTime = nil
        } else if watch.presentationMayReconnect {
            waitingForWatch = true
            watchRequestTime = Date()
        } else {
            waitingForWatch = false
            watchRequestTime = nil
            choiceError = "Demande expirée. Relance Translate Live sur la montre."
        }
        watch.consumeTranslationPresentation(id)
    }

    private func resetForNewSession() {
        if waitingForWatch { SarahWatchBridge.shared.requestStop() }
        openedFromWatch = false
        waitingForWatch = false
        watchRequestTime = nil
        choiceError = nil
        session.resetForNewSession()
        choosingDevice = true
    }

    private var directionControls: some View {
        HStack(spacing: 16) {
            Button {
                session.setLanguages(LiveLanguagePair(sourceLanguage: "fr", targetLanguage: "he", isVoiceEnabled: session.languagePair.isVoiceEnabled))
            } label: {
                Label("FR → HE", systemImage: "arrow.down")
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(session.languagePair.sourceLanguage == "fr" ? Color.blue : Color.white.opacity(0.10), in: Capsule())
            }
            Button {
                session.setLanguages(LiveLanguagePair(sourceLanguage: "he", targetLanguage: "fr", isVoiceEnabled: session.languagePair.isVoiceEnabled))
            } label: {
                Label("HE → FR", systemImage: "arrow.up")
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(session.languagePair.sourceLanguage == "he" ? Color.blue : Color.white.opacity(0.10), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(Color(red: 0.025, green: 0.04, blue: 0.13))
    }

    private var deviceChooser: some View {
        VStack(spacing: 8) {
            Text("Choisissez votre périphérique").font(.headline)
            HStack(spacing: 16) {
                deviceCard("Écouteurs", symbol: "airpodspro", detail: "Micro et traduction vocale") {
                    guard LiveTranslationSession.headphonesConnected else {
                        choiceError = "Connectez vos écouteurs Bluetooth ou filaires, puis réessayez."
                        return
                    }
                    session.startPhone(voiceEnabled: true, headphonesOnly: true)
                    choosingDevice = false
                }
                deviceCard("Montre", symbol: "applewatch", detail: waitingForWatch ? "Connexion…" : "Apple Watch · 10:15") {
                    guard !waitingForWatch else { return }
                    guard watch.isWatchReachable, watch.requestStart() else {
                        choiceError = "Ouvrez Local Agent sur votre Apple Watch."
                        return
                    }
                    choiceError = nil
                    waitingForWatch = true
                    watchRequestTime = Date()
                }
            }
            if let choiceError { Text(choiceError).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center) }
            Button("Plus tard") {
                if waitingForWatch { watch.requestStop() }
                waitingForWatch = false
                watchRequestTime = nil
                session.startPhone(voiceEnabled: true)
                choosingDevice = false
            }.font(.subheadline.bold()).padding(.vertical, 6)
        }.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func deviceCard(_ title: String, symbol: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 44, weight: .medium))
                Text(title).font(.headline)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(red: 0.07, green: 0.13, blue: 0.27)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.cyan.opacity(0.45)))
        }.buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                if waitingForWatch { watch.requestStop() }
                session.resetForNewSession()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            Image(systemName: "infinity")
                .font(.title2.weight(.bold))
                .foregroundStyle(LinearGradient(colors: [.blue, .purple],
                                                startPoint: .leading, endPoint: .trailing))
            Text("Sarahia").font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Circle().fill(session.isActive ? Color.red : Color.orange).frame(width: 8, height: 8)
                Text(session.isActive ? "LIVE" : waitingForWatch ? "CONNEXION" : "EN ATTENTE")
                    .font(.system(size: 12, weight: .bold))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.red.opacity(0.13)))
            .overlay(Capsule().stroke(Color.red.opacity(0.65)))
            Spacer(minLength: 4)
            Image(systemName: "waveform").foregroundStyle(.blue)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
        }
        .foregroundStyle(.white)
    }

    private func panel(label: String, content: String, placeholder: String,
                       color: Color, direction: LayoutDirection) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.leading, 12).padding(.top, 7)
            ScrollViewReader { reader in
                ScrollView(showsIndicators: false) {
                    VStack {
                        Text(content.isEmpty ? placeholder : content)
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(content.isEmpty ? .white.opacity(0.45) : .white)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 12)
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
    }

    private var footer: some View {
        HStack {
            // Bouton clavier masqué tant que la saisie au clavier n'existe pas :
            // un bouton sans fonction est refusé par la vérification App Store (2.1).
            // L'espace est conservé pour garder la mise en page validée.
            Color.clear.frame(width: 38, height: 38)
            Spacer()
            Button { session.toggleMute() } label: {
                Image(systemName: session.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 24))
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(.black))
                    .overlay(Circle().stroke(
                        LinearGradient(colors: [.blue, .purple],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 3))
                    .shadow(color: .blue.opacity(0.7), radius: 8)
            }.disabled(!session.isActive)
            Spacer()
            Button { session.toggleVoice() } label: {
                Image(systemName: session.languagePair.isVoiceEnabled
                      ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(.white.opacity(0.12)))
            }.disabled(!session.isActive)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .overlay(alignment: .top) {
            if let error = session.lastError {
                Text(error).font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(2).offset(y: -22)
            }
        }
    }
}

enum SarahTranslationOrientation {
    static var isLive = false
    static func setLive(_ value: Bool) {
        isLive = value
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        let mask: UIInterfaceOrientationMask = value ? .landscape : .portrait
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            print("[Translate Live] Rotation : \(error.localizedDescription)")
        }
        scene.windows.first?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}
