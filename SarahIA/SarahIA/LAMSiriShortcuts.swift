import AppIntents
import Combine
import Foundation

// Only navigation requests cross this boundary. No text is sent and no sensitive
// action is performed by an intent. Keep a request until the active UI can open it.
enum LAMSiriRoute: Equatable {
    case translate, piano, voice
    #if os(iOS)
    case tool(LAMSiriTool), agent(LAMSiriAgent)
    #endif
}

@MainActor
final class LAMSiriNavigation: ObservableObject {
    static let shared = LAMSiriNavigation()
    @Published private(set) var pending: LAMSiriRoute?

    func request(_ route: LAMSiriRoute) { pending = route }
    func take() -> LAMSiriRoute? {
        guard let route = pending else { return nil }
        pending = nil
        return route
    }
}

@available(iOS 16.0, watchOS 9.2, *)
struct LAMOpenTranslateIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate Live"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.translate)
        return .result()
    }
}

@available(iOS 16.0, watchOS 9.2, *)
struct LAMOpenPianoIntent: AppIntent {
    static let title: LocalizedStringResource = "Piano Live"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.piano)
        return .result()
    }
}

@available(iOS 16.0, watchOS 9.2, *)
struct LAMOpenVoiceIntent: AppIntent {
    static let title: LocalizedStringResource = "Parler à Sarah"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.voice)
        return .result()
    }
}

#if os(iOS)
enum LAMSiriTool: String, Equatable {
    case chat, vision, studio, photoText, image, music, connections, skills, settings, engine
}

@available(iOS 16.0, *)
extension LAMSiriTool: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Outil"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .chat: "Discussions",
        .vision: "Vision",
        .studio: "Studio Raphaël",
        .photoText: "Lire le texte d’une photo",
        .image: "Créer une image",
        .music: "Créer de la musique",
        .connections: "Connexions",
        .skills: "Outils",
        .settings: "Réglages",
        .engine: "Moteur local"
    ]
}

@available(iOS 16.0, *)
struct LAMOpenToolIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir un outil"
    static let openAppWhenRun = true

    @Parameter(title: "Outil") var destination: LAMSiriTool

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.tool(destination))
        return .result()
    }
}

enum LAMSiriAgent: String, Equatable {
    case sarah, yohan, raphael, ethel, nathan, tom
}

@available(iOS 16.0, *)
extension LAMSiriAgent: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Agent"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .sarah: "Sarah",
        .yohan: "Yohan",
        .raphael: "Raphaël",
        .ethel: "Ethel",
        .nathan: "Nathan",
        .tom: "Tom"
    ]
}

@available(iOS 16.0, *)
struct LAMOpenAgentIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir un agent"
    static let openAppWhenRun = true

    @Parameter(title: "Agent") var destination: LAMSiriAgent

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.agent(destination))
        return .result()
    }
}

#endif

@available(iOS 16.0, watchOS 9.2, *)
struct LAMAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LAMOpenTranslateIntent(),
                    phrases: ["Ouvre Translate Live dans \(.applicationName)", "Lance la traduction en direct dans \(.applicationName)"],
                    shortTitle: "Translate Live", systemImageName: "arrow.left.arrow.right")
        AppShortcut(intent: LAMOpenPianoIntent(),
                    phrases: ["Ouvre Piano Live dans \(.applicationName)", "Lance Piano Live dans \(.applicationName)"],
                    shortTitle: "Piano Live", systemImageName: "pianokeys")
        AppShortcut(intent: LAMOpenVoiceIntent(),
                    phrases: ["Parler à Sarah dans \(.applicationName)", "Ouvre le mode vocal dans \(.applicationName)"],
                    shortTitle: "Parler à Sarah", systemImageName: "waveform")
#if os(iOS)
        AppShortcut(intent: LAMOpenToolIntent(),
                    phrases: ["Ouvre \(\.$destination) dans \(.applicationName)"],
                    shortTitle: "Ouvrir un outil", systemImageName: "square.grid.2x2")
        AppShortcut(intent: LAMOpenAgentIntent(),
                    phrases: ["Parler à \(\.$destination) dans \(.applicationName)"],
                    shortTitle: "Ouvrir un agent", systemImageName: "person.crop.circle")
#endif
    }
}

#if os(iOS)
extension Notification.Name {
    static let lamSiriOpenPhotoText = Notification.Name("LAMSiriOpenPhotoText")
}

extension LAMSiriAgent {
    var agentType: AgentType {
        switch self {
        case .sarah: return .sarah
        case .yohan: return .yohan
        case .raphael: return .raphael
        case .ethel: return .ethel
        case .nathan: return .nathan
        case .tom: return .tom
        }
    }
}

import CoreMIDI
import SwiftUI

/// The phone can run the same pitch exercise without requiring a Watch.
/// Bluetooth and MusicXML setup continue to use the existing Piano screen.
struct LAMSiriPhonePianoView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var midi = LAMPhonePianoMIDI()
    @State private var score = LAMPianoScore.saved
    @State private var index = 0
    @State private var wrongNote: Int?
    @State private var listening = false

    private var pitches: [Int] { score?.pitches ?? LAMPianoScore.sample }
    private var target: Int? { pitches.indices.contains(index) ? pitches[index] : nil }

    var body: some View {
        List {
            Section(score?.title ?? "Do, Ré, Mi") {
                if let target {
                    Text("Joue " + Self.note(target)).font(.title2.bold())
                    if let wrongNote {
                        Text("Entendu : " + Self.note(wrongNote)).foregroundStyle(.secondary)
                    }
                    if score == nil {
                        HStack {
                            ForEach(LAMPianoScore.sample, id: \.self) { pitch in
                                Button(Self.note(pitch)) { play(pitch) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    Text("\(index + 1) sur \(pitches.count)").foregroundStyle(.secondary)
                } else {
                    Text("Bravo, exercice terminé !")
                }
                Button("Recommencer", action: reloadExercise)
            }
            Section("Clavier MIDI") {
                Button(listening ? "Arrêter l’écoute MIDI" : "Écouter le clavier MIDI") {
                    if listening { stop() }
                    else { listening = midi.start() }
                }
                if listening { Text(midi.sourceCount == 0 ? "Aucun clavier connecté." : "Clavier détecté.") }
                if let error = midi.error { Text(error) }
                NavigationLink("Connecter un clavier ou choisir une partition") { PianoBluetoothPicker() }
            }
        }
        .navigationTitle("Piano Live")
        .onAppear(perform: loadNewScoreIfNeeded)
        .onDisappear(perform: stop)
        .onChange(of: scenePhase) { if $0 != .active { stop() } }
        .onReceive(midi.notes) { $0.forEach(play) }
    }

    private func play(_ pitch: Int) {
        guard let target else { return }
        if pitch == target { index += 1; wrongNote = nil }
        else { wrongNote = pitch }
    }

    private func loadNewScoreIfNeeded() {
        let saved = LAMPianoScore.saved
        if score?.title != saved?.title || score?.pitches != saved?.pitches {
            reloadExercise()
        }
    }

    private func reloadExercise() {
        score = LAMPianoScore.saved
        index = 0
        wrongNote = nil
    }

    private func stop() { listening = false; midi.stop() }

    private static func note(_ pitch: Int) -> String {
        let names = ["Do", "Do♯", "Ré", "Ré♯", "Mi", "Fa", "Fa♯", "Sol", "Sol♯", "La", "La♯", "Si"]
        return names[pitch % 12] + (pitch >= 60 && pitch <= 64 ? "" : " \(pitch / 12 - 1)")
    }
}

private final class LAMPhonePianoMIDI: ObservableObject {
    @Published private(set) var sourceCount = 0
    @Published private(set) var error: String?
    let notes = PassthroughSubject<[Int], Never>()
    private var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private var sources = Set<MIDIEndpointRef>()
    private var generation = UUID()

    // All state is modified on main. The generation drops late MIDI callbacks.
    func start() -> Bool {
        stop()
        error = nil
        let ticket = generation
        let created = MIDIClientCreateWithBlock("LAM Piano iPhone" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == ticket else { return }
                self.refreshSources()
            }
        }
        guard created == noErr, let midi1 = MIDIProtocolID(rawValue: 1) else { return fail() }
        let opened = MIDIInputPortCreateWithProtocol(client, "LAM iPhone Notes" as CFString, midi1, &port) { [weak self] list, _ in
            let values = SarahPianoMIDIInput.noteOns(in: list)
            guard !values.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == ticket else { return }
                self.notes.send(values)
            }
        }
        guard opened == noErr else { return fail() }
        refreshSources()
        return true
    }

    private func fail() -> Bool {
        stop()
        error = "Le clavier MIDI n’a pas pu démarrer."
        return false
    }

    func stop() {
        generation = UUID()
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
        port = 0
        client = 0
        sources.removeAll()
        sourceCount = 0
    }

    private func refreshSources() {
        guard port != 0 else { return }
        let available = Set((0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != 0 })
        for source in sources.subtracting(available) {
            MIDIPortDisconnectSource(port, source)
            sources.remove(source)
        }
        for source in available.subtracting(sources) {
            if MIDIPortConnectSource(port, source, nil) == noErr { sources.insert(source) }
        }
        sourceCount = sources.count
    }

    deinit {
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
    }
}
#endif

// Opt-in development or internal TestFlight variant only. Keep the standard
// iPhone target and the Watch target on their existing App Shortcuts.
#if os(iOS) && LAM_SIRI_AI_PREVIEW
@available(iOS 27.3, *)
@AppIntent(.tool)
struct LAMPreviewOpenTranslateIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir Translate Live"
    static let description = IntentDescription("Ouvre l’écran de traduction en direct de LAM. Choisis cette action pour « Translate Live » ou « traduction en direct ». L’utilisateur démarre ensuite la traduction dans l’app.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.translate)
        return .result()
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct LAMPreviewOpenPianoIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir Piano Live"
    static let description = IntentDescription("Ouvre les exercices de piano et de clavier MIDI de LAM. Cette action ne lance pas l’écoute du clavier.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.piano)
        return .result()
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct LAMPreviewOpenVoiceIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir Parler à Sarah"
    static let description = IntentDescription("Ouvre l’écran vocal de Sarah dans LAM sans transmettre de message à l’agent. L’utilisateur garde le contrôle de l’enregistrement.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.voice)
        return .result()
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct LAMPreviewOpenToolIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir une fonction de LAM"
    static let description = IntentDescription("Ouvre uniquement l’écran choisi dans LAM. Aucun fichier, message ou brouillon n’est transmis.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Fonction", description: "Écran à ouvrir : Discussions, Vision, Studio Raphaël, lecture de photo, image, musique, Connexions, Outils, Réglages ou Moteur local.")
    var destination: LAMSiriTool

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.tool(destination))
        return .result()
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct LAMPreviewOpenAgentIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir un agent de LAM"
    static let description = IntentDescription("Ouvre la conversation avec l’agent choisi sans envoyer de message ni renvoyer le contenu de la conversation à Siri.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Agent", description: "Agent à ouvrir : Sarah, Yohan, Raphaël, Ethel, Nathan ou Tom.")
    var destination: LAMSiriAgent

    @MainActor
    func perform() async throws -> some IntentResult {
        LAMSiriNavigation.shared.request(.agent(destination))
        return .result()
    }
}

#endif
