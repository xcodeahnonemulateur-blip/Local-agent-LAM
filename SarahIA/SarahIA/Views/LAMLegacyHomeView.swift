import Combine
import Foundation
import SceneKit
import SwiftUI
import UIKit

/// The compatibility UI shares the app target and native inference runtime.
@available(iOS 15.0, *)
struct LAMLegacyHomeView: View {
    private enum Tab { case studio, chat, translate }
    private enum MenuSheet: String, Identifiable {
        case apps, connections, skills, settings, engine
        var id: String { rawValue }
    }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: Tab = .chat
    @State private var visionOpened = false
    @State private var translationOpened = false
    @State private var agent: LiteOfficeAgent = .sarah
    @State private var presentedSheet: MenuSheet?
    @State private var chatIdentity = UUID()
    @State private var drawerOpen = false
    @StateObject private var history = LegacyConversationHistory()
    @State private var historyQuery = ""
    @State private var showingArchives = false
    @State private var pendingDeletion: UUID?
    @State private var confirmDeletion = false

    var body: some View {
        GeometryReader { geometry in
            let drawerWidth = min(320, geometry.size.width * 0.84)
            ZStack(alignment: .leading) {
                LegacyAppearance.background.ignoresSafeArea()

                ZStack(alignment: .top) {
                    if visionOpened {
                        studio
                            .opacity(tab == .studio ? 1 : 0)
                            .allowsHitTesting(tab == .studio)
                            .accessibilityHidden(tab != .studio)
                    }
                    // Preserve in-memory chat and real live translation state across navigation.
                    LegacyBundledChatView(history: history, conversationID: chatIdentity)
                        .id(chatIdentity)
                        .opacity(tab == .chat ? 1 : 0)
                        .allowsHitTesting(tab == .chat)
                        .accessibilityHidden(tab != .chat)
                        .padding(.top, 56)
                    if translationOpened {
                        LegacyTranslateLiveView()
                            .opacity(tab == .translate ? 1 : 0)
                            .allowsHitTesting(tab == .translate)
                            .accessibilityHidden(tab != .translate)
                            .padding(.top, 56)
                    }
                    topBar
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(drawerOpen)

                if drawerOpen {
                    Color.black.opacity(0.55).ignoresSafeArea()
                        .onTapGesture { setDrawer(false) }
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    drawer.frame(width: drawerWidth)
                        .transition(.move(edge: .leading))
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $presentedSheet, content: menuSheet)
        .confirmationDialog("Supprimer cette discussion ?", isPresented: $confirmDeletion, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                guard let id = pendingDeletion else { return }
                history.delete(id)
                if chatIdentity == id { chatIdentity = UUID() }
                pendingDeletion = nil
            }
            Button("Annuler", role: .cancel) { pendingDeletion = nil }
        }
        .onAppear(perform: presentPendingEngineProgress)
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.engineProgressNotification)) { _ in
            presentPendingEngineProgress()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sarahPresentLiveTranslation)) { _ in
            let current = LiveTranslationSession.shared
            guard current.isActive, current.microphoneSource == .watch else { return }
            open(.translate)
        }
    }

    private func open(_ target: Tab) {
        if target == .studio { visionOpened = true }
        if target == .translate { translationOpened = true }
        if target != tab { dismissKeyboard() }
        tab = target
        setDrawer(false)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func setDrawer(_ open: Bool) {
        if open { dismissKeyboard() }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.21)) { drawerOpen = open }
    }

    private func presentPendingEngineProgress() {
        guard AppDelegate.consumeEngineProgressPresentation() else { return }
        setDrawer(false)
        presentedSheet = .engine
    }

    private var topBar: some View {
        ZStack {
            HStack {
                Button { setDrawer(true) } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay(Circle().strokeBorder(.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ouvrir le menu")
                .accessibilityIdentifier("legacy.menu.button")
                Spacer()
            }
            HStack(spacing: 8) {
                modeButton("Vision A", icon: "eye.fill", target: .studio)
                    .accessibilityIdentifier("legacy.mode.vision")
                modeButton("Chat", icon: "bubble.left.and.bubble.right.fill", target: .chat)
                    .accessibilityIdentifier("legacy.mode.chat")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private func modeButton(_ title: String, icon: String, target: Tab) -> some View {
        Button { open(target) } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(LegacyAppearance.deepPlum)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(Capsule().fill(target == tab ? LegacyAppearance.powderRose : LegacyAppearance.roseMuted))
                .overlay(Capsule().strokeBorder(.white.opacity(target == tab ? 0.24 : 0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(target == tab ? .isSelected : [])
    }

    private var drawer: some View {
        ScrollView {
            drawerContent
        }
        .background(LegacyAppearance.drawerBackground.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .accessibilityIdentifier("legacy.drawer")
    }

    private var drawerContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Local Agent").font(.title2.bold())
                    Text(SarahEnginePackInstaller.detectedDeviceName)
                        .font(.footnote).foregroundColor(.secondary)
                }
                Spacer()
                Button { setDrawer(false) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fermer le menu")
            }
            .padding(.bottom, 12)

            discussionSearch

            drawerRow("Nouveau chat", icon: "square.and.pencil", selected: false) {
                chatIdentity = UUID()
                open(.chat)
            }
            .accessibilityIdentifier("legacy.menu.new-chat")
            drawerRow("Apps", icon: "square.grid.2x2", selected: false) { present(.apps) }
                .accessibilityIdentifier("legacy.menu.apps")
            drawerRow("Connexions", icon: "at", selected: false) { present(.connections) }
                .accessibilityIdentifier("legacy.menu.connections")
            drawerRow("Skills", icon: "sparkles.rectangle.stack", selected: false) { present(.skills) }
                .accessibilityIdentifier("legacy.menu.skills")
            Divider().padding(.vertical, 6)
            drawerRow("Chat", icon: "bubble.left.and.bubble.right", selected: tab == .chat) { open(.chat) }
            drawerRow("Vision A", icon: "eye", selected: tab == .studio) { open(.studio) }
            drawerRow("Traduire", icon: "waveform", selected: tab == .translate) { open(.translate) }
                .accessibilityIdentifier("legacy.menu.translate")
            Divider().padding(.vertical, 6)
            drawerRow("Sarah Engine", icon: "cpu", selected: false) { present(.engine) }
                .accessibilityIdentifier("legacy.sarah-engine.open")
            drawerRow("Réglages", icon: "gearshape", selected: false) { present(.settings) }
                .accessibilityIdentifier("legacy.menu.settings")
            Divider().padding(.vertical, 6)
            discussionHistory
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var discussionSearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField("Rechercher", text: $historyQuery)
                .accessibilityIdentifier("legacy.history.search")
        }
        .padding(10)
        .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
    }

    private var discussionHistory: some View {
        let query = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = history.conversations.filter { item in
            item.isArchived == showingArchives && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
                || item.turns.contains { $0.question.localizedCaseInsensitiveContains(query)
                    || ($0.answer?.localizedCaseInsensitiveContains(query) ?? false) })
        }
        let ordered = visible.filter(\.isPinned) + visible.filter { !$0.isPinned }
        return VStack(alignment: .leading, spacing: 7) {
            drawerRow(showingArchives ? "Retour aux discussions" : "Archives",
                      icon: showingArchives ? "chevron.left" : "archivebox", selected: false) {
                showingArchives.toggle()
            }
            Text(showingArchives ? "Archives" : (query.isEmpty ? "Récents" : "Résultats"))
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
                .accessibilityAddTraits(.isHeader)
            if visible.isEmpty {
                Text(showingArchives && query.isEmpty ? "Aucune discussion archivée." :
                     (query.isEmpty ? "Aucune discussion pour le moment." : "Aucune discussion trouvée."))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            ForEach(ordered) { item in
                drawerRow(item.title, icon: item.isPinned ? "pin.fill" : "bubble.left", selected: item.id == chatIdentity) {
                    chatIdentity = item.id
                    open(.chat)
                }
                .contextMenu {
                    Button {
                        history.togglePinned(item.id)
                    } label: {
                        Label(item.isPinned ? "Désépingler" : "Épingler", systemImage: item.isPinned ? "pin.slash" : "pin")
                    }
                    Button {
                        history.setArchived(!item.isArchived, for: item.id)
                    } label: {
                        Label(item.isArchived ? "Désarchiver" : "Archiver", systemImage: "archivebox")
                    }
                    Button(role: .destructive) {
                        pendingDeletion = item.id
                        confirmDeletion = true
                    } label: {
                        Label("Supprimer", systemImage: "trash")
                    }
                }
            }
        }
        .accessibilityIdentifier("legacy.history")
    }

    private func present(_ sheet: MenuSheet) {
        setDrawer(false)
        presentedSheet = sheet
    }

    @ViewBuilder
    private func menuSheet(_ sheet: MenuSheet) -> some View {
        switch sheet {
        case .apps:
            NavigationView { LAMAppsHubView().toolbar { closeCatalogToolbar } }
                .navigationViewStyle(.stack)
                .preferredColorScheme(.light)
        case .connections:
            NavigationView { ConnectionsSettingsView().toolbar { closeCatalogToolbar } }
                .navigationViewStyle(.stack)
        case .skills:
            NavigationView {
                List {
                    Button {
                        presentedSheet = nil
                        open(.translate)
                    } label: { Label("Translate Live", systemImage: "waveform") }
                    NavigationLink(destination: LAMAppsHubView().preferredColorScheme(.light)) {
                        Label("Create App", systemImage: "square.grid.2x2")
                    }
                    NavigationLink(destination: SarahEngineInstallerView(engine: SarahEnginePackInstaller.shared)) {
                        Label("Sarah Engine", systemImage: "cpu")
                    }
                }
                .navigationTitle("Skills")
                .toolbar { closeCatalogToolbar }
            }
            .navigationViewStyle(.stack)
        case .settings:
            NavigationView {
                List {
                    Section("Cet iPhone") {
                        Label(SarahEnginePackInstaller.detectedDeviceName, systemImage: "iphone")
                        Label("Moteur léger intégré", systemImage: "cpu")
                    }
                    Section("Local Agent") {
                        NavigationLink(destination: SarahEngineInstallerView(engine: SarahEnginePackInstaller.shared)) {
                            Label("Sarah Engine", systemImage: "cpu")
                        }
                        NavigationLink(destination: ConnectionsSettingsView()) {
                            Label("Connexions", systemImage: "at")
                        }
                    }
                }
                .navigationTitle("Réglages")
                .toolbar { closeCatalogToolbar }
            }
            .navigationViewStyle(.stack)
        case .engine:
            SarahEngineInstallerView(engine: SarahEnginePackInstaller.shared)
        }
    }

    private var closeCatalogToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Button("Terminé") { presentedSheet = nil }
        }
    }

    private func drawerRow(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .padding(.horizontal, 10)
                .foregroundColor(selected ? LegacyAppearance.deepPlum : LegacyAppearance.drawerInk)
                .background(selected ? LegacyAppearance.drawerSelection : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var studio: some View {
        ZStack(alignment: .bottomLeading) {
            LiteOfficeScene(selection: $agent, active: tab == .studio && !drawerOpen && scenePhase == .active)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(LiteOfficeAgent.allCases) { item in
                        Button { agent = item } label: {
                            Text(item.label)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundColor(item == agent ? LegacyAppearance.deepPlum : .primary)
                                .background(item == agent ? LegacyAppearance.powderRose : .white.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item == agent ? .isSelected : [])
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(agent.role).font(.footnote.weight(.semibold))
                    Text("Touchez un bureau pour choisir un agent.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .accessibilityIdentifier("legacy.vision.bureau")
    }
}

private enum LegacyAppearance {
    static let powderRose = Color(red: 0.83, green: 0.59, blue: 0.65)
    static let roseMuted = Color(red: 0.75, green: 0.58, blue: 0.63)
    static let deepPlum = Color(red: 0.22, green: 0.12, blue: 0.19)
    static let drawerBackground = Color(red: 0.965, green: 0.953, blue: 0.965)
    static let drawerInk = Color(red: 0.145, green: 0.137, blue: 0.161)
    static let drawerSelection = Color(red: 0.937, green: 0.871, blue: 0.914)
    static let officeBackground = UIColor(red: 0.09, green: 0.06, blue: 0.11, alpha: 1)
    static let background = RadialGradient(
        colors: [Color(red: 0.15, green: 0.09, blue: 0.15), .black],
        center: .top, startRadius: 8, endRadius: 480
    )
}

/// Reuses the real capture and translation session; opening the tab never opens the mic.
private struct LegacyTranslateLiveView: View {
    @ObservedObject private var session = LiveTranslationSession.shared
    @State private var readsTranslation = false
    private var pair: LiveLanguagePair { session.languagePair }
    private var phrases: [LiveTranscriptItem] {
        Array(session.items.lazy.filter {
            $0.isSpeech && $0.originalLanguage == pair.sourceLanguage && $0.targetLanguage == pair.targetLanguage
        }.suffix(40).reversed())
    }

    var body: some View {
        VStack(spacing: 10) {
            Text("Translate Live").font(.title2.bold())
            HStack {
                Menu("\(pair.sourceFlag) \(pair.sourceName) → \(pair.targetFlag) \(pair.targetName)") {
                    Button("Hébreu → Français") { select("he", "fr") }
                    Button("Français → Hébreu") { select("fr", "he") }
                    Button("Anglais → Français") { select("en", "fr") }
                    Button("Français → Anglais") { select("fr", "en") }
                    Button("Anglais → Hébreu") { select("en", "he") }
                    Button("Hébreu → Anglais") { select("he", "en") }
                }
                .disabled(session.isActive && session.microphoneSource == .watch)
                Button { session.swapLanguages() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .accessibilityLabel("Inverser les langues")
            }
            .padding(.horizontal)
            if let error = session.lastError ?? session.recognitionNotice {
                Text(error).font(.footnote).foregroundColor(.secondary)
                    .padding(.horizontal)
            }
            if session.isActive {
                Text(session.microphoneSource == .watch ? "Micro : Apple Watch" : "Micro : iPhone")
                    .font(.footnote)
            }
            List {
                if phrases.isEmpty { Text("Les sous-titres apparaîtront ici.").foregroundColor(.secondary) }
                ForEach(phrases) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        caption(item.originalText, language: item.originalLanguage).foregroundColor(.secondary)
                        if !item.translatedText.isEmpty {
                            caption(item.translatedText, language: item.targetLanguage)
                        }
                        if let attribution = item.attribution {
                            Text(attribution).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .listStyle(.plain)
            Button {
                if session.isActive { session.stop() }
                else { session.startPhone(voiceEnabled: readsTranslation) }
            } label: {
                Label(session.isActive ? "Stop" : "Démarrer sur l’iPhone",
                      systemImage: session.isActive ? "stop.fill" : "mic.fill")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal)
            Button {
                if session.isActive {
                    session.toggleVoice()
                    readsTranslation = session.languagePair.isVoiceEnabled
                } else {
                    readsTranslation.toggle()
                }
            } label: {
                Label(readsTranslation ? "Lecture vocale activée" : "Lecture vocale désactivée",
                      systemImage: readsTranslation ? "speaker.wave.2" : "speaker.slash")
                    .font(.footnote.weight(.semibold))
            }
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
    }

    private func select(_ source: String, _ target: String) {
        session.setLanguages(LiveLanguagePair(sourceLanguage: source, targetLanguage: target,
                                             isVoiceEnabled: pair.isVoiceEnabled))
    }

    private func caption(_ text: String, language: String) -> some View {
        let rtl = LiveLanguagePair.isRightToLeft(language)
        return Text(text).frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

private enum LiteOfficeAgent: String, CaseIterable, Identifiable {
    case sarah, nathan, ethel, yohan, raphael
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sarah: return "Sarah"
        case .nathan: return "Nathan"
        case .yohan: return "Yohan"
        case .raphael: return "Raphaël"
        case .ethel: return "Ethel"
        }
    }
    var role: String {
        switch self {
        case .sarah: return "Sarah · Assistante"
        case .nathan: return "Nathan · Médias"
        case .yohan: return "Yohan · Traduction"
        case .raphael: return "Raphaël · Code"
        case .ethel: return "Ethel · Création"
        }
    }
    var position: SCNVector3 {
        switch self {
        case .sarah: return SCNVector3(0, 0, 0)
        case .nathan: return SCNVector3(0, 0, -2.52)
        case .ethel: return SCNVector3(2.84, 0, 0)
        case .yohan: return SCNVector3(0, 0, 2.52)
        case .raphael: return SCNVector3(-2.84, 0, 0)
        }
    }
    var tint: UIColor {
        switch self {
        case .sarah: return UIColor(red: 0.80, green: 0.26, blue: 0.51, alpha: 1)
        case .nathan: return UIColor(red: 0.53, green: 0.34, blue: 0.71, alpha: 1)
        case .yohan: return UIColor(red: 0.20, green: 0.44, blue: 0.82, alpha: 1)
        case .raphael: return UIColor(red: 0.23, green: 0.61, blue: 0.61, alpha: 1)
        case .ethel: return UIColor(red: 0.76, green: 0.34, blue: 0.65, alpha: 1)
        }
    }
}

private struct LiteOfficeScene: UIViewRepresentable {
    @Binding var selection: LiteOfficeAgent
    let active: Bool

    func makeCoordinator() -> Director { Director() }

    func makeUIView(context: Context) -> SCNView {
        let view = LiteOfficeViewport(frame: .zero)
        view.backgroundColor = LegacyAppearance.officeBackground
        view.antialiasingMode = .none
        view.preferredFramesPerSecond = 24
        view.rendersContinuously = false
        view.autoenablesDefaultLighting = false
        view.isPlaying = false
        view.allowsCameraControl = false
        context.coordinator.configure(view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onSelection = { self.selection = $0 }
        view.isPlaying = active
        view.isUserInteractionEnabled = active
        context.coordinator.highlight(selection)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Director) {
        view.isPlaying = false
        view.scene = nil
    }

    final class Director: NSObject {
        private weak var view: SCNView?
        private let scene = SCNScene()
        private let camera = SCNNode()
        private var markers: [LiteOfficeAgent: SCNNode] = [:]
        private var agentModels: [LiteOfficeAgent: SCNNode] = [:]
        private var visibleSelection: LiteOfficeAgent?
        private var cameraYaw: Float = 0.48
        private var cameraHeight: Float = 8.2
        private var panOrigin: (yaw: Float, height: Float)?
        private var zoomOrigin = 1.0
        private static let selectableMask = 1 << 8
        var onSelection: ((LiteOfficeAgent) -> Void)?

        func configure(_ view: SCNView) {
            self.view = view
            let root = scene.rootNode
            let walls = matte(UIColor(red: 0.40, green: 0.34, blue: 0.47, alpha: 1))
            let floor = matte(UIColor(red: 0.39, green: 0.30, blue: 0.43, alpha: 1))
            let table = matte(UIColor(red: 0.84, green: 0.67, blue: 0.53, alpha: 1))
            let casing = matte(UIColor(red: 0.12, green: 0.16, blue: 0.20, alpha: 1))
            let teal = matte(UIColor(red: 0.54, green: 0.73, blue: 0.78, alpha: 1))
            let face = matte(UIColor(red: 0.95, green: 0.78, blue: 0.64, alpha: 1))
            let eye = matte(UIColor(red: 0.67, green: 0.91, blue: 0.95, alpha: 1))
            let aquariumBlue = matte(UIColor(red: 0.19, green: 0.40, blue: 0.49, alpha: 1))

            let base = SCNCylinder(radius: 4.12, height: 0.12)
            base.radialSegmentCount = 28
            base.firstMaterial = floor
            let floorNode = SCNNode(geometry: base)
            floorNode.position.y = -0.07
            root.addChildNode(floorNode)
            addBox((2.7, 1.50, 0.12), at: SCNVector3(0, 0.72, -3.64), material: walls, on: root)
            // A sculpted aquarium instead of an image panel. Low-cost native geometry.
            addBox((2.34, 0.74, 0.27), at: SCNVector3(0, 1.01, -3.51), material: casing, on: root)
            addBox((2.18, 0.55, 0.12), at: SCNVector3(0, 1.03, -3.34), material: aquariumBlue, on: root)
            addBox((2.18, 0.035, 0.045), at: SCNVector3(0, 1.28, -3.265), material: teal, on: root)
            for x: Float in [-0.67, 0.15, 0.78] {
                let fish = addBox((0.14, 0.062, 0.025), at: SCNVector3(x, x < 0 ? 0.98 : 1.18, -3.258),
                                  material: face, on: root)
                let tail = addBox((0.053, 0.053, 0.025), at: SCNVector3(-0.085, 0, 0), material: face, on: fish)
                tail.eulerAngles.z = .pi / 4
                let move = SCNAction.moveBy(x: x > 0.5 ? -0.27 : 0.25, y: 0.016, z: 0, duration: 2.8)
                move.timingMode = .easeInEaseOut
                fish.runAction(.repeatForever(.sequence([move, move.reversed()])), forKey: "aquarium.swim")
            }
            let seat = matte(UIColor(red: 0.80, green: 0.60, blue: 0.70, alpha: 1))
            for index in 0..<5 {
                let angle = Float(index) * 2 * .pi / 5 + .pi
                let chair = SCNNode()
                chair.position = SCNVector3(sin(angle) * 1.24, 0, cos(angle) * 1.24)
                chair.eulerAngles.y = angle
                root.addChildNode(chair)
                addBox((0.38, 0.13, 0.39), at: SCNVector3(0, 0.31, 0), material: seat, on: chair)
                addBox((0.38, 0.31, 0.09), at: SCNVector3(0, 0.47, 0.17), material: seat, on: chair)
                addBox((0.08, 0.28, 0.08), at: SCNVector3(0, 0.14, 0), material: casing, on: chair)
            }

            for agent in LiteOfficeAgent.allCases {
                let desk = SCNNode()
                desk.name = agent.rawValue
                desk.position = agent.position
                desk.eulerAngles.y = atan2(-agent.position.x, -agent.position.z)
                root.addChildNode(desk)
                let accent = matte(agent.tint)
                let top: SCNNode
                if agent == .sarah {
                    let round = SCNCylinder(radius: 0.88, height: 0.13)
                    round.radialSegmentCount = 20
                    round.firstMaterial = table
                    top = SCNNode(geometry: round)
                    top.position = SCNVector3(0, 0.61, 0)
                    desk.addChildNode(top)
                    addBox((0.25, 0.54, 0.25), at: SCNVector3(0, 0.27, 0), material: table, on: desk)
                } else {
                    top = addBox((1.12, 0.13, 1.12), at: SCNVector3(0, 0.61, 0.31),
                                 material: table, on: desk)
                    addBox((0.13, 0.53, 0.95), at: SCNVector3(-0.49, 0.28, 0.31), material: table, on: desk)
                    addBox((0.13, 0.53, 0.95), at: SCNVector3(0.49, 0.28, 0.31), material: table, on: desk)
                    addBox((0.44, 0.10, 0.44), at: SCNVector3(0, 0.34, -0.45), material: seat, on: desk)
                    addBox((0.44, 0.34, 0.09), at: SCNVector3(0, 0.49, -0.66), material: seat, on: desk)
                }
                top.categoryBitMask |= Self.selectableMask
                addBox((0.46, 0.32, 0.09), at: SCNVector3(0.12, 0.86, 0.23), material: casing, on: desk)
                addBox((0.38, 0.23, 0.02), at: SCNVector3(0.12, 0.86, 0.18), material: teal, on: desk)

                let seatZ: Float = agent == .sarah ? -1.24 : -0.44
                let figure = SCNNode()
                figure.name = agent.rawValue
                figure.position.z = seatZ
                desk.addChildNode(figure)
                agentModels[agent] = figure
                let body = addBox((0.36, 0.36, 0.28), at: SCNVector3(0, 0.62, 0), material: accent, on: figure)
                body.categoryBitMask |= Self.selectableMask
                let avatar = addBox((0.36, 0.30, 0.31), at: SCNVector3(0, 0.97, 0), material: accent, on: figure)
                avatar.categoryBitMask |= Self.selectableMask
                addBox((0.26, 0.13, 0.026), at: SCNVector3(0, 0.97, 0.17), material: casing, on: figure)
                for side: Float in [-1, 1] {
                    addBox((0.055, 0.044, 0.025), at: SCNVector3(side * 0.071, 0.975, 0.19), material: eye, on: figure)
                    addBox((0.083, 0.23, 0.09), at: SCNVector3(side * 0.22, 0.61, 0.016), material: accent, on: figure)
                    addBox((0.087, 0.10, 0.18), at: SCNVector3(side * 0.10, 0.36, 0.085), material: casing, on: figure)
                }

                let marker = addBox((1.72, 0.035, 1.24), at: SCNVector3(0, 0.025, -0.02), material: accent, on: desk)
                marker.isHidden = true
                markers[agent] = marker
            }

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 470
            ambient.light?.castsShadow = false
            root.addChildNode(ambient)
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 750
            key.light?.castsShadow = false
            key.eulerAngles = SCNVector3(-0.85, -0.55, 0)
            root.addChildNode(key)

            let optics = SCNCamera()
            optics.usesOrthographicProjection = true
            optics.projectionDirection = .horizontal
            optics.orthographicScale = 7.55
            optics.wantsHDR = false
            optics.zFar = 45
            camera.camera = optics
            root.addChildNode(camera)
            updateCamera()
            view.scene = scene
            view.pointOfView = camera
            view.setNeedsLayout()
            let pan = UIPanGestureRecognizer(target: self, action: #selector(orbitDragged(_:)))
            pan.maximumNumberOfTouches = 1
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(officePinched(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(deskTapped(_:)))
            tap.require(toFail: pan)
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(pinch)
            view.addGestureRecognizer(tap)
        }

        func highlight(_ agent: LiteOfficeAgent) {
            guard visibleSelection != agent else { return }
            if let visibleSelection = visibleSelection { markers[visibleSelection]?.isHidden = true }
            markers[agent]?.isHidden = false
            if visibleSelection != nil, let figure = agentModels[agent] {
                figure.removeAction(forKey: "figure.greeting")
                figure.position.y = 0
                let rise = SCNAction.moveBy(x: 0, y: 0.12, z: 0, duration: 0.16)
                rise.timingMode = .easeInEaseOut
                figure.runAction(.sequence([rise, rise.reversed()]), forKey: "figure.greeting")
            }
            visibleSelection = agent
        }

        private func updateCamera() {
            camera.position = SCNVector3(sin(cameraYaw) * 10.7, cameraHeight, cos(cameraYaw) * 10.7)
            camera.look(at: SCNVector3(0, 0.35, 0))
        }

        @objc private func orbitDragged(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                panOrigin = (cameraYaw, cameraHeight)
            case .changed:
                guard let start = panOrigin else { return }
                let delta = gesture.translation(in: gesture.view)
                cameraYaw = start.yaw - Float(delta.x) * 0.009
                cameraHeight = min(11.8, max(5.2, start.height + Float(delta.y) * 0.025))
                updateCamera()
            default:
                panOrigin = nil
            }
        }

        @objc private func officePinched(_ gesture: UIPinchGestureRecognizer) {
            guard let viewport = view as? LiteOfficeViewport else { return }
            if gesture.state == .began { zoomOrigin = viewport.zoomFactor }
            if gesture.state == .changed {
                viewport.zoomFactor = min(1.0, max(0.65, zoomOrigin / Double(max(0.01, gesture.scale))))
            }
        }

        @objc private func deskTapped(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let view = view else { return }
            let hit = view.hitTest(gesture.location(in: view), options: [
                .categoryBitMask: Self.selectableMask,
                .searchMode: SCNHitTestSearchMode.closest.rawValue
            ]).first
            guard let name = hit?.node.parent?.name,
                  let agent = LiteOfficeAgent(rawValue: name) else { return }
            onSelection?(agent)
        }

        private func matte(_ color: UIColor) -> SCNMaterial {
            let material = SCNMaterial()
            material.diffuse.contents = color
            material.lightingModel = .lambert
            return material
        }

        @discardableResult
        private func addBox(_ size: (CGFloat, CGFloat, CGFloat), at location: SCNVector3,
                            material: SCNMaterial, on parent: SCNNode) -> SCNNode {
            let box = SCNBox(width: size.0, height: size.1, length: size.2, chamferRadius: 0)
            box.firstMaterial = material
            let node = SCNNode(geometry: box)
            node.position = location
            node.castsShadow = false
            parent.addChildNode(node)
            return node
        }
    }
}

private final class LiteOfficeViewport: SCNView {
    var zoomFactor = 1.0 { didSet { setNeedsLayout() } }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let camera = pointOfView?.camera else { return }
        let aspect = Double(bounds.width / bounds.height)
        let scale = max(7.55, aspect * 5.7) * zoomFactor
        if abs(camera.orthographicScale - scale) > 0.01 { camera.orthographicScale = scale }
    }
}

/// Assets are verified against the upstream SHA-256 by release CI. The signed
/// resource is read from the bundle directly (never downloaded or duplicated).
enum LegacyBundledModel {
    static let basename = "qwen2.5-0.5b-instruct-q2_k"
    static let folder = "LegacyModels"

    static func locate(in bundle: Bundle = .main) -> URL? {
        guard let url = bundle.url(forResource: basename, withExtension: "gguf", subdirectory: folder),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? 0) > 400_000_000,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 4), header == Data([0x47, 0x47, 0x55, 0x46]) else {
            return nil
        }
        return url
    }
}

private struct LegacyChatTurn: Identifiable, Codable {
    var id = UUID()
    let question: String
    var answer: String?
}

private struct LegacyConversation: Identifiable, Codable {
    let id: UUID
    let title: String
    var turns: [LegacyChatTurn]
    var isArchived = false
    var isPinned = false
}

private final class LegacyConversationHistory: ObservableObject {
    private static let key = "lam.legacy.conversationHistory.v1"
    @Published private(set) var conversations: [LegacyConversation]

    init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        conversations = data.flatMap { try? JSONDecoder().decode([LegacyConversation].self, from: $0) } ?? []
    }

    func turns(for id: UUID) -> [LegacyChatTurn] {
        conversations.first(where: { $0.id == id })?.turns ?? []
    }

    func append(_ turn: LegacyChatTurn, to id: UUID) {
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            var item = conversations.remove(at: index)
            if item.turns.count >= 12 { item.turns.removeFirst() }
            item.turns.append(turn)
            conversations.insert(item, at: 0)
        } else {
            conversations.insert(LegacyConversation(id: id, title: String(turn.question.prefix(64)), turns: [turn]), at: 0)
        }
        persist()
    }

    func answer(_ text: String, to turnID: UUID, in conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              let turnIndex = conversations[index].turns.firstIndex(where: { $0.id == turnID }) else { return }
        conversations[index].turns[turnIndex].answer = text
        persist()
    }

    func togglePinned(_ id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].isPinned.toggle()
        persist()
    }

    func setArchived(_ archived: Bool, for id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].isArchived = archived
        persist()
    }

    func delete(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(conversations) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

@available(iOS 15.0, *)
private struct LegacyBundledChatView: View {
    @ObservedObject var history: LegacyConversationHistory
    let conversationID: UUID
    private var turns: [LegacyChatTurn] { history.turns(for: conversationID) }
    @State private var input = ""
    @State private var didCheck = false
    @State private var model: URL?
    @State private var busy = false
    @State private var status = ""
    @FocusState private var composing: Bool

    init(history: LegacyConversationHistory, conversationID: UUID) {
        self.history = history
        self.conversationID = conversationID
    }

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if turns.isEmpty {
                            VStack(spacing: 9) {
                                Image(systemName: "sparkle")
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundColor(LegacyAppearance.powderRose)
                                    .frame(width: 58, height: 58)
                                    .background(LegacyAppearance.powderRose.opacity(0.13), in: Circle())
                                Text("Comment puis-je t’aider ?").font(.title3.bold())
                                Text(model == nil ? "Modèle indisponible" : "Sarah répond sur ton iPhone")
                                    .font(.subheadline).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                            .padding(.bottom, 24)
                        }

                        ForEach(turns) { turn in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Spacer(minLength: 30)
                                    Text(turn.question)
                                        .foregroundColor(LegacyAppearance.deepPlum)
                                        .padding(11)
                                        .background(LegacyAppearance.powderRose, in: RoundedRectangle(cornerRadius: 16))
                                }
                                if let answer = turn.answer {
                                    Text(answer).textSelection(.enabled)
                                        .padding(11)
                                        .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if !status.isEmpty {
                            HStack {
                                if busy { ProgressView() }
                                Text(status).font(.footnote).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("legacy.chat.latest").accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                }
                .onChange(of: turns.last?.id) { _ in reader.scrollTo("legacy.chat.latest", anchor: .bottom) }
                .onChange(of: turns.last?.answer) { _ in reader.scrollTo("legacy.chat.latest", anchor: .bottom) }
            }
            HStack(spacing: 8) {
                TextField("Ta question…", text: $input)
                    .focused($composing)
                    .submitLabel(.send).onSubmit(ask)
                    .disabled(model == nil || busy)
                    .padding(.leading, 14)
                Button(action: ask) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(LegacyAppearance.deepPlum)
                        .frame(width: 44, height: 44)
                        .background(LegacyAppearance.powderRose, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Envoyer")
                .disabled(model == nil || busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(4)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .onAppear(perform: checkBundle)
    }

    private func checkBundle() {
        guard !didCheck else { return }
        didCheck = true
        guard QwenLocalCodeRuntime.shared.isRuntimeLinked else {
            status = "Cette version ne contient pas le moteur de conversation."
            return
        }
        model = LegacyBundledModel.locate()
        if model == nil {
            status = "Cette version ne contient pas un modèle local utilisable."
        }
    }

    private func ask() {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let model, !busy, !clean.isEmpty else { return }
        guard clean.utf8.count <= 320 else {
            status = "Écris une question plus courte."
            return
        }
        let safe = clean.replacingOccurrences(of: "<|", with: "")
            .replacingOccurrences(of: "|>", with: "")
        let turn = LegacyChatTurn(question: clean, answer: nil)
        history.append(turn, to: conversationID)
        busy = true
        status = "Sarah prépare une réponse…"
        input = ""
        composing = false
        QwenLocalCodeRuntime.shared.generate(
            modelURL: model,
            system: "Tu es Sarah. Réponds clairement en français, en deux phrases au maximum.",
            user: safe,
            maxTokens: 72,
            compact: true
        ) { result in
            // The runtime's public completion is delivered on the main queue.
            busy = false
            switch result {
            case .success(let response) where !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                history.answer(response, to: turn.id, in: conversationID)
                status = ""
            case .success:
                history.answer("Le moteur local n’a produit aucun texte.", to: turn.id, in: conversationID)
                if input.isEmpty { input = clean }
                status = "Tu peux renvoyer la question."
            case .failure(let error):
                // Keep the attempted turn and its real failure instead of leaving a blank chat.
                history.answer(error.localizedDescription, to: turn.id, in: conversationID)
                if input.isEmpty { input = clean }
                status = "Tu peux renvoyer la question."
            }
        }
    }
}
