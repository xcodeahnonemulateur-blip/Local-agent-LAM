import AVFoundation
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
        case apps, connections, skills, settings, engine, piano, photoText
        var id: String { rawValue }
    }
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(LAMAppearance.storageKey) private var appearance = ""
    @State private var showAppearancePrompt = false
    @State private var didResolveAppearanceLaunch = false
    @State private var interruptedAppearanceLaunch = false
    private let showsAppearanceOnLaunch: Bool
    private let existingInstallation: Bool

    init(showsAppearanceOnLaunch: Bool = false, existingInstallation: Bool = true) {
        self.showsAppearanceOnLaunch = showsAppearanceOnLaunch
        self.existingInstallation = existingInstallation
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
    @State private var chatAgent: AgentType = .sarah
    @StateObject private var history = LegacyConversationHistory()
    @State private var historyQuery = ""
    @State private var showingArchives = false
    @State private var pendingDeletion: UUID?
    @State private var confirmDeletion = false
    @ObservedObject private var siriNavigation = LAMSiriNavigation.shared
    @State private var siriLegacyVoice = false

    var body: some View {
        GeometryReader { geometry in
            let drawerWidth = min(320, geometry.size.width * 0.84)
            ZStack(alignment: .leading) {
                LegacyAppearance.background(colorScheme).ignoresSafeArea()

                ZStack(alignment: .bottom) {
                    if visionOpened {
                        studio
                            .opacity(tab == .studio ? 1 : 0)
                            .allowsHitTesting(tab == .studio)
                            .accessibilityHidden(tab != .studio)
                    }
                    // Keep the exact same composer and local thread in Chat and Vision.
                    LegacyBundledChatView(
                        history: history, conversationID: chatIdentity, activeAgent: $chatAgent,
                        showsHistory: tab == .chat, useVisionPalette: tab == .studio,
                        isVisible: tab != .translate && !drawerOpen && presentedSheet == nil,
                        openTools: { present(.skills) }, siriVoiceRequested: $siriLegacyVoice
                    )
                    .id(chatIdentity)
                    .opacity(tab == .translate ? 0 : 1)
                    .allowsHitTesting(tab != .translate && !drawerOpen)
                    .accessibilityHidden(tab == .translate)
                    .padding(.top, tab == .chat ? 56 : 0)
                    if translationOpened {
                        LegacyTranslateLiveView()
                            .opacity(tab == .translate ? 1 : 0)
                            .allowsHitTesting(tab == .translate)
                            .accessibilityHidden(tab != .translate)
                            .padding(.top, 56)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Only the header itself is overlaid; its transparent area must not cover the scene or composer.
                .overlay(alignment: .top) { topBar }
                .allowsHitTesting(!drawerOpen)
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
        .lamAppearancePrompt(isPresented: $showAppearancePrompt)
        .fullScreenCover(item: $presentedSheet, onDismiss: openSiriDestination) { item in
            LAMAppearancePresentation { menuSheet(item) }
        }
        .confirmationDialog("Supprimer cette discussion ?", isPresented: $confirmDeletion, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                guard let id = pendingDeletion else { return }
                history.delete(id)
                if chatIdentity == id { chatIdentity = UUID() }
                pendingDeletion = nil
            }
            Button("Annuler", role: .cancel) { pendingDeletion = nil }
        }
        .onAppear {
            presentPendingEngineProgress()
            presentPinnedStudioAttachment()
            guard !didResolveAppearanceLaunch else { return }
            openSiriDestination()
            didResolveAppearanceLaunch = true
            DispatchQueue.main.async {
                guard showsAppearanceOnLaunch && !interruptedAppearanceLaunch &&
                    presentedSheet == nil && tab == .chat && !LiveTranslationSession.shared.isActive else { return }
                switch LAMAppearance.startup(existingInstallation: existingInstallation, stored: appearance) {
                case .installer: presentedSheet = .engine
                case .prompt: showAppearancePrompt = true
                case .none: break
                }
            }
        }
        .onChange(of: siriNavigation.pending) { _ in openSiriDestination() }
        .onChange(of: scenePhase) { _ in openSiriDestination() }
        .onReceive(NotificationCenter.default.publisher(for: .lamStudioChatAttachmentQueued)) { _ in
            interruptedAppearanceLaunch = true
            showAppearancePrompt = false
            presentPinnedStudioAttachment()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SarahOpenDeepLink"))) { _ in
            interruptedAppearanceLaunch = true
            showAppearancePrompt = false
        }
        .onChange(of: agent) { selected in
            chatAgent = selected == .raphael ? .raphael : (AgentType(rawValue: selected.label) ?? .sarah)
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.engineProgressNotification)) { _ in
            presentPendingEngineProgress()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sarahPresentLiveTranslation)) { notice in
            let current = LiveTranslationSession.shared
            let fromWatchNotice = notice.userInfo?["watchNotificationTap"] as? Bool == true
            guard fromWatchNotice || (current.isActive && current.microphoneSource == .watch) else { return }
            interruptedAppearanceLaunch = true
            showAppearancePrompt = false
            if presentedSheet == .engine { presentedSheet = nil }
            open(.translate)
        }
    }

    @MainActor
    private func openSiriDestination() {
        guard scenePhase == .active, siriNavigation.pending != nil else { return }
        if presentedSheet != nil { presentedSheet = nil; return }
        guard let route = siriNavigation.take() else { return }
        interruptedAppearanceLaunch = true
        showAppearancePrompt = false
        switch route {
        case .translate: self.open(.translate)
        case .piano: present(.piano)
        case .voice:
            chatAgent = .sarah
            self.open(.chat)
            siriLegacyVoice = true
        case .agent(let selection):
            chatAgent = selection.agentType
            self.open(.chat)
        case .tool(let tool):
            switch tool {
            case .vision: self.open(.studio)
            case .studio: present(.apps)
            case .chat, .image, .music: self.open(.chat)
            case .photoText: present(.photoText)
            case .connections: present(.connections)
            case .skills: present(.skills)
            case .settings: present(.settings)
            case .engine: present(.engine)
            }
        }
    }

    private func presentPinnedStudioAttachment() {
        guard let file = LAMStudioIncomingFiles.shared.takeChatAttachment() else { return }
        let task = LAMCodeHandoff(id: file.id, name: file.fileName, kind: file.kind.rawValue,
                                  excerpt: file.excerpt, isExcerpt: file.isExcerpt)
        history.append(LegacyChatTurn(question: "Fichier joint : " + task.name,
            answer: "Je passe la main à Raphaël. Dis-lui ce que tu veux modifier ou vérifier.",
            agentName: "Sarah"), to: chatIdentity)
        history.setCodeHandoff(task, in: chatIdentity)
        chatAgent = .esther
        presentedSheet = nil
        open(.chat)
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
        showAppearancePrompt = false
        setDrawer(false)
        presentedSheet = .engine
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            LAMHomeChrome.menu(onDarkCanvas: colorScheme == .dark) { setDrawer(true) }
                .accessibilityIdentifier("legacy.menu.button")
            HStack(spacing: 8) {
                LAMHomeChrome.mode("Vision", icon: "eye.fill", selected: tab == .studio, onDarkCanvas: colorScheme == .dark) { open(.studio) }
                    .accessibilityIdentifier("legacy.mode.vision")
                LAMHomeChrome.mode("Chat", icon: "bubble.left.and.bubble.right.fill", selected: tab == .chat, onDarkCanvas: colorScheme == .dark) { open(.chat) }
                    .accessibilityIdentifier("legacy.mode.chat")
            }
            .frame(maxWidth: .infinity, alignment: .center)

            // Mirror the menu's 44-pt rail to center the modes on the screen, not in the leftover space.
            Color.clear.frame(width: 44, height: 44)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var drawer: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                drawerContent
            }
            drawerFooter
        }
        .foregroundColor(LAMInterfaceColors.ink)
        .background(LAMInterfaceColors.background.ignoresSafeArea())
        .accessibilityIdentifier("legacy.drawer")
    }

    private var drawerFooter: some View {
        HStack(spacing: 12) {
            Button {
                chatIdentity = UUID()
                open(.chat)
            } label: {
                Label("Nouveau chat", systemImage: "square.and.pencil")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(LAMInterfaceColors.rose, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("legacy.menu.new-chat")

            Spacer(minLength: 4)

            Button { present(.settings) } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(LAMInterfaceColors.surface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Réglages")
            .accessibilityIdentifier("legacy.menu.settings")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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

            drawerRow("Apps", icon: "square.grid.2x2", selected: false) { present(.apps) }
                .accessibilityIdentifier("legacy.menu.apps")
            drawerRow("Connexions", icon: "at", selected: false) { present(.connections) }
                .accessibilityIdentifier("legacy.menu.connections")
            drawerRow("Skills", icon: "sparkles.rectangle.stack", selected: false) { present(.skills) }
                .accessibilityIdentifier("legacy.menu.skills")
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
        .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 10))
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
            Text(LocalizedStringKey(showingArchives ? "Archives" : (query.isEmpty ? "Récents" : "Résultats")))
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
                .accessibilityAddTraits(.isHeader)
            if visible.isEmpty {
                Text(LocalizedStringKey(showingArchives && query.isEmpty ? "Aucune discussion archivée." : (query.isEmpty ? "Aucune discussion pour le moment." : "Aucune discussion trouvée.")))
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
        case .piano:
            NavigationView { LAMSiriPhonePianoView().toolbar { closeCatalogToolbar } }
                .navigationViewStyle(.stack)
        case .photoText:
            LAMPhotoTextTool()
        case .apps:
            NavigationView { LAMAppsHubView().toolbar { closeCatalogToolbar } }
                .navigationViewStyle(.stack)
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
                    .accessibilityIdentifier("legacy.skills.translate")
                    NavigationLink(destination: LAMAppsHubView()) {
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
                    #if LAM_STAFF_PILOT
                    if LAMStaffPilot.endpoint != nil {
                        Section {
                            NavigationLink(destination: LAMStaffView()) {
                                HStack(spacing: 14) {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundColor(.white)
                                        .frame(width: 52, height: 52)
                                        .background(Color(red: 0.37, green: 0.36, blue: 0.9), in: Circle())
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Staff").font(.headline)
                                        Text("Espace administrateur").font(.footnote).foregroundColor(.secondary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .accessibilityIdentifier("lam.settings.staff")
                        }
                    }
                    #endif
                    Section("Général") {
                        LAMAppearanceSettingsToggle()
                        NavigationLink(destination: LAMLanguageSettingsView()) {
                            LAMSettingsRow(title: "Langue", icon: "globe", tint: Color(red: 0.04, green: 0.52, blue: 1))
                        }
                        .accessibilityIdentifier("lam.settings.language")
                        NavigationLink(destination: LAMNicknameSettingsView()) {
                            LAMSettingsRow(title: "Prénom ou pseudo", icon: "person.crop.circle", tint: Color(red: 0.37, green: 0.36, blue: 0.9))
                        }
                        .accessibilityIdentifier("lam.settings.nickname")
                    }
                    Section("Cet iPhone") {
                        LAMSettingsRow(title: SarahEnginePackInstaller.detectedDeviceName, icon: "iphone", tint: Color(white: 0.39))
                        LAMSettingsRow(title: "Moteur léger intégré", icon: "cpu", tint: Color(red: 0.19, green: 0.82, blue: 0.35))
                        LAMShakeReportToggle()
                    }
                    Section("Local Agent") {
                        NavigationLink(destination: SarahEngineInstallerView(engine: SarahEnginePackInstaller.shared)) {
                            LAMSettingsRow(title: "Sarah Engine", icon: "sparkles", tint: Color(red: 0.37, green: 0.36, blue: 0.9))
                        }
                        .accessibilityIdentifier("legacy.sarah-engine.open")
                        NavigationLink(destination: ConnectionsSettingsView()) {
                            LAMSettingsRow(title: "Connexions", icon: "link", tint: Color(red: 0.19, green: 0.69, blue: 0.78))
                        }
                        .accessibilityIdentifier("legacy.settings.connections")
                        NavigationLink(destination: AirPodsTranslationSettingsView()) {
                            LAMSettingsRow(title: "Écouteurs et traduction", icon: "airpodspro", tint: Color(red: 1, green: 0.22, blue: 0.37))
                        }
                        .accessibilityIdentifier("legacy.settings.headphones")
                        NavigationLink(destination: LocalGenerationSettingsView()) {
                            LAMSettingsRow(title: "Création locale", icon: "wand.and.stars", tint: Color(red: 1, green: 0.62, blue: 0.04))
                        }
                        .accessibilityIdentifier("legacy.settings.creation")
                    }
                    Section {
                        NavigationLink(destination: AboutSettingsView()) {
                            LAMSettingsRow(title: "À propos", icon: "info.circle", tint: Color(white: 0.56))
                        }
                        .accessibilityIdentifier("legacy.settings.about")
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle("Réglages")
                .tint(LAMInterfaceColors.accent)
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
                .accessibilityIdentifier("legacy.catalog.close")
        }
    }

    private func drawerRow(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(LocalizedStringKey(title), systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .padding(.horizontal, 10)
                .foregroundColor(LAMInterfaceColors.ink)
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

            Menu {
                Picker("Agent", selection: $agent) {
                    ForEach(LiteOfficeAgent.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
            } label: {
                Label(agent.label, systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LAMInterfaceColors.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(LAMInterfaceColors.surface, in: Capsule())
            }
            .accessibilityLabel("Choisir un agent")
            .accessibilityValue(agent.label)
            .accessibilityIdentifier("legacy.vision.agent-picker")
            .padding(.horizontal, 12)
            .padding(.bottom, 70)
        }
        .accessibilityIdentifier("legacy.vision.bureau")
    }
}

private enum LegacyAppearance {
    static let powderRose = Color(red: 0.83, green: 0.59, blue: 0.65)
    static let roseMuted = Color(red: 0.75, green: 0.58, blue: 0.63)
    static let deepPlum = Color(red: 0.22, green: 0.12, blue: 0.19)
    static let drawerSelection = LAMInterfaceColors.rose
    static let officeBackground = UIColor(red: 0.09, green: 0.06, blue: 0.11, alpha: 1)
    static let lightOfficeBackground = UIColor(red: 0.95, green: 0.92, blue: 0.96, alpha: 1)

    static func background(_ scheme: ColorScheme) -> RadialGradient {
        RadialGradient(colors: scheme == .dark
                       ? [Color(red: 0.15, green: 0.09, blue: 0.15), .black]
                       : [Color(uiColor: lightOfficeBackground), LAMInterfaceColors.background],
                       center: .top, startRadius: 8, endRadius: 480)
    }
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
                .accessibilityIdentifier("legacy.translate.title")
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
            OfflineLiveLanguageRow(source: pair.sourceLanguage, target: pair.targetLanguage)
                .font(.footnote)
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
        view.backgroundColor = context.environment.colorScheme == .dark
            ? LegacyAppearance.officeBackground : LegacyAppearance.lightOfficeBackground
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
        view.backgroundColor = context.environment.colorScheme == .dark
            ? LegacyAppearance.officeBackground : LegacyAppearance.lightOfficeBackground
        context.coordinator.onSelection = { self.selection = $0 }
        view.isPlaying = active
        view.isUserInteractionEnabled = active
        context.coordinator.highlight(selection)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Director) {
        view.isPlaying = false
        view.scene = nil
    }

    final class Director: NSObject, UIGestureRecognizerDelegate {
        private weak var view: SCNView?
        private let scene = SCNScene()
        private let camera = SCNNode()
        private var markers: [LiteOfficeAgent: SCNNode] = [:]
        private var agentModels: [LiteOfficeAgent: SCNNode] = [:]
        private var visibleSelection: LiteOfficeAgent?
        private var cameraYaw: Float = 0.48
        private var cameraHeight: Float = 6.7
        private var cameraTarget = SCNVector3(0, 0.45, 0)
        private var panOrigin: (yaw: Float, height: Float)?
        private var zoomOrigin = 1.0
        private var zoomTargetOrigin = SCNVector3Zero
        private var zoomAnchor: SCNVector3?
        private weak var orbitGesture: UIPanGestureRecognizer?
        private weak var zoomGesture: UIPinchGestureRecognizer?
        private static let selectableMask = 1 << 8
        var onSelection: ((LiteOfficeAgent) -> Void)?

        func configure(_ view: SCNView) {
            self.view = view
            let root = scene.rootNode
            let walls = matte(UIColor(red: 0.27, green: 0.25, blue: 0.36, alpha: 1))
            let floor = matte(UIColor(red: 0.25, green: 0.20, blue: 0.32, alpha: 1))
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
            optics.orthographicScale = LiteOfficeViewport.baseScale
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
            pan.delegate = self
            orbitGesture = pan
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(officePinched(_:)))
            pinch.delegate = self
            zoomGesture = pinch
            let tap = UITapGestureRecognizer(target: self, action: #selector(deskTapped(_:)))
            tap.require(toFail: pan)
            tap.require(toFail: pinch)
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
            camera.position = SCNVector3(cameraTarget.x + sin(cameraYaw) * 10.7, cameraHeight,
                                        cameraTarget.z + cos(cameraYaw) * 10.7)
            camera.look(at: cameraTarget)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (gestureRecognizer === orbitGesture && other === zoomGesture)
                || (gestureRecognizer === zoomGesture && other === orbitGesture)
        }

        @objc private func orbitDragged(_ gesture: UIPanGestureRecognizer) {
            guard zoomGesture?.state != .began, zoomGesture?.state != .changed else {
                panOrigin = nil
                return
            }
            switch gesture.state {
            case .began:
                panOrigin = (cameraYaw, cameraHeight)
            case .changed:
                guard let start = panOrigin else { return }
                let delta = gesture.translation(in: gesture.view)
                cameraYaw = start.yaw - Float(delta.x) * 0.009
                cameraHeight = min(11.8, max(4.0, start.height + Float(delta.y) * 0.025))
                updateCamera()
            default:
                panOrigin = nil
            }
        }

        @objc private func officePinched(_ gesture: UIPinchGestureRecognizer) {
            guard let viewport = view as? LiteOfficeViewport else { return }
            switch gesture.state {
            case .began:
                panOrigin = nil
                zoomOrigin = viewport.zoomFactor
                zoomTargetOrigin = cameraTarget
                // Anchor zoom to the furniture or character under the user's fingertips.
                zoomAnchor = viewport.hitTest(gesture.location(in: viewport), options: [
                    .searchMode: SCNHitTestSearchMode.closest.rawValue
                ]).first?.worldCoordinates
            case .changed:
                let fraction = zoomOrigin / Double(max(0.01, gesture.scale))
                let zoom = min(1.35, max(0.20, fraction))
                viewport.zoomFactor = zoom
                let anchoredProgress = Float(max(0, min(0.90, 1 - zoom / zoomOrigin)))
                if zoom < zoomOrigin, let zoomAnchor {
                    cameraTarget.x = zoomTargetOrigin.x + (zoomAnchor.x - zoomTargetOrigin.x) * anchoredProgress
                    cameraTarget.z = zoomTargetOrigin.z + (zoomAnchor.z - zoomTargetOrigin.z) * anchoredProgress
                } else {
                    let recenter = Float(max(0, 1 - (zoom - zoomOrigin) / 0.45))
                    cameraTarget.x = zoomTargetOrigin.x * recenter
                    cameraTarget.z = zoomTargetOrigin.z * recenter
                }
                updateCamera()
            default:
                zoomAnchor = nil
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
    static let baseScale = 4.65
    var zoomFactor = 1.0 { didSet { updateProjection() } }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateProjection()
    }

    private func updateProjection() {
        guard bounds.width > 0, bounds.height > 0, let camera = pointOfView?.camera else { return }
        let aspect = Double(bounds.width / bounds.height)
        let scale = max(Self.baseScale, aspect * 4.4) * zoomFactor
        if abs(camera.orthographicScale - scale) > 0.0005 { camera.orthographicScale = scale }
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
    var agentName: String? = nil
    var webActivity: SarahWebActivity? = nil
}

private struct LegacyConversation: Identifiable, Codable {
    let id: UUID
    let title: String
    var turns: [LegacyChatTurn]
    var codeHandoff: LAMCodeHandoff? = nil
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

    func codeHandoff(in id: UUID) -> LAMCodeHandoff? {
        conversations.first(where: { $0.id == id })?.codeHandoff
    }

    func setCodeHandoff(_ task: LAMCodeHandoff?, in id: UUID) {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].codeHandoff = task
        persist()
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

    func answer(_ text: String, to turnID: UUID, in conversationID: UUID, agentName: String? = nil, webActivity: SarahWebActivity? = nil) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              let turnIndex = conversations[index].turns.firstIndex(where: { $0.id == turnID }) else { return }
        conversations[index].turns[turnIndex].agentName = agentName
        conversations[index].turns[turnIndex].answer = text
        conversations[index].turns[turnIndex].webActivity = webActivity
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
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var history: LegacyConversationHistory
    let conversationID: UUID
    @Binding var activeAgent: AgentType
    let showsHistory: Bool
    let useVisionPalette: Bool
    let isVisible: Bool
    let openTools: () -> Void
    @Binding var siriVoiceRequested: Bool
    private var turns: [LegacyChatTurn] { history.turns(for: conversationID) }
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var whisper = WhisperService.shared
    @ObservedObject private var translator = LiveTranslationSession.shared
    @State private var input = ""
    @State private var didCheck = false
    @State private var model: URL?
    @State private var activeTurn: UUID?
    @State private var status = ""
    @State private var showsVoice = false
    @State private var showsPhotoText = false
    @State private var voiceGeneration = UUID()
    @State private var voiceStarted = false
    @State private var voiceProcessing = false
    @State private var voiceNotice = ""
    @State private var speaker = AVSpeechSynthesizer()

    private var busy: Bool { activeTurn != nil }

    init(history: LegacyConversationHistory, conversationID: UUID, activeAgent: Binding<AgentType>,
         showsHistory: Bool, useVisionPalette: Bool, isVisible: Bool, openTools: @escaping () -> Void,
         siriVoiceRequested: Binding<Bool>) {
        self.history = history
        self.conversationID = conversationID
        self._activeAgent = activeAgent
        self.showsHistory = showsHistory
        self.useVisionPalette = useVisionPalette
        self.isVisible = isVisible
        self.openTools = openTools
        self._siriVoiceRequested = siriVoiceRequested
    }

    var body: some View {
        VStack(spacing: 4) {
            if showsHistory { conversation }
            if isVisible {
                MessageBar(
                    text: $input, activeAgent: $activeAgent, isRecording: whisper.isRecording,
                    isProcessing: busy, usesVisionPalette: useVisionPalette,
                    onSend: { ask($0) },
                    onCancel: cancelReply,
                    onToggleMic: beginVoice,
                    onOpenVoiceOrb: beginVoice,
                    onOpenVAICoding: {},
                    onOpenTools: openTools,
                    onOpenPhotoText: { showsPhotoText = true },
                    offersAttachments: false,
                    offersCodingShortcut: false,
                    allowsDictation: !translator.isActive
                )
            }
        }
        .onAppear(perform: checkBundle)
        .onDisappear(perform: stopVoice)
        .onChange(of: isVisible) { if !$0 { closeVoice() } }
        .onChange(of: scenePhase) { if $0 == .background { closeVoice() } }
        .onChange(of: translator.isActive) { if $0 { closeVoice() } }
        .onChange(of: whisper.isRecording) { listening in
            guard listening, voiceStarted, showsVoice else { return }
            let generation = voiceGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 18) {
                guard generation == voiceGeneration, showsVoice, voiceStarted, whisper.isRecording else { return }
                finishVoice()
            }
        }
        .onChange(of: whisper.lastError) { message in
            guard showsVoice, voiceStarted, let message else { return }
            voiceStarted = false
            voiceNotice = message
        }
        .onChange(of: siriVoiceRequested) { _ in openSiriVoiceIfVisible() }
        .onChange(of: isVisible) { _ in openSiriVoiceIfVisible() }
        .onAppear(perform: openSiriVoiceIfVisible)
        .sheet(isPresented: $showsPhotoText) { LAMPhotoTextTool() }
        .fullScreenCover(isPresented: $showsVoice, onDismiss: stopVoice) {
            voicePanel.preferredColorScheme(colorScheme)
        }
    }

    @State private var legacyLiveWebID: UUID?
    @State private var legacyPendingWeb: SarahWebActivity?

    private var conversation: some View {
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
                                Text(LocalizedStringKey(model == nil ? "Modèle indisponible" : "Sarah répond sur ton iPhone"))
                                    .font(.subheadline).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                            .padding(.bottom, 8)
                            LAMChatWelcomeView(onAskAboutAgents: { ask(LAMChatQuickStart.question) })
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
                                if let webActivity = turn.webActivity ?? (turn.id == activeTurn ? legacyPendingWeb : nil) {
                                    SarahWebActivityCard(activity: webActivity, live: legacyLiveWebID == turn.id)
                                } else if let answer = turn.answer {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let agentName = turn.agentName {
                                            Text(agentName).font(.caption.weight(.semibold))
                                        }
                                        Text(answer).textSelection(.enabled)
                                    }
                                        .padding(11)
                                        .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 16))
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
    }

    private var voicePanel: some View {
        VStack(spacing: 20) {
            HStack {
                Spacer()
                Button("Terminé", action: closeVoice)
                    .accessibilityIdentifier("legacy.voice.close")
            }
            Spacer()
            Text("Mode vocal").font(.title2.bold())
            Text("Discute avec \(activeAgent.displayName) hors ligne.")
                .font(.subheadline)
                .foregroundColor(.secondary)
            ZStack {
                Circle().fill(
                    RadialGradient(colors: [.white.opacity(0.82), activeAgent.themeColor],
                                   center: .topLeading, startRadius: 4, endRadius: 130)
                )
                Image(systemName: whisper.isRecording ? "waveform" : "mic.fill")
                    .font(.system(size: 45, weight: .semibold))
                    .foregroundColor(.white)
            }
            .frame(width: 132, height: 132)
            .accessibilityHidden(true)
            Text(voiceState).font(.body.weight(.medium)).multilineTextAlignment(.center)
                .accessibilityIdentifier("legacy.voice.status")
            if whisper.isRecording {
                Button(action: finishVoice) {
                    Label("Terminer et envoyer", systemImage: "arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("legacy.voice.send")
            } else if !voiceStarted && !voiceProcessing && !busy {
                Button(action: startVoiceRecording) {
                    Label("Parler", systemImage: "mic.fill")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("legacy.voice.record")
            } else {
                ProgressView()
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LegacyAppearance.background(colorScheme).ignoresSafeArea())
    }

    private var voiceState: String {
        if whisper.isRecording { return "Je t’écoute…" }
        if voiceProcessing { return "Transcription sur cet iPhone…" }
        if busy { return "Préparation de la réponse…" }
        if voiceStarted { return "Préparation du microphone…" }
        return voiceNotice.isEmpty ? "Touche Parler pour activer le micro." : voiceNotice
    }

    private func openSiriVoiceIfVisible() {
        guard siriVoiceRequested, isVisible else { return }
        siriVoiceRequested = false
        beginVoice()
    }

    private func beginVoice() {
        guard isVisible, !busy else { return }
        voiceNotice = ""
        showsVoice = true
    }

    private func startVoiceRecording() {
        guard showsVoice, isVisible, scenePhase == .active, !voiceStarted, !voiceProcessing, !busy else { return }
        guard !translator.isActive else {
            voiceNotice = "Arrête Translate Live pour utiliser le microphone ici."
            return
        }
        guard !whisper.isTranscribing else {
            voiceNotice = "Attends la fin de la transcription en cours."
            return
        }
        speaker.stopSpeaking(at: .immediate)
        voiceNotice = ""
        if AVAudioSession.sharedInstance().recordPermission == .denied {
            voiceNotice = "Autorise le microphone dans les réglages de l’iPhone."
            return
        }
        voiceGeneration = UUID()
        voiceStarted = true
        whisper.startRecording(autoFinalizeOnSilence: false)
    }

    private func finishVoice() {
        guard showsVoice, whisper.isRecording, !voiceProcessing else { return }
        let generation = voiceGeneration
        voiceProcessing = true
        whisper.stopRecordingAndTranscribe { text in
            guard generation == voiceGeneration, showsVoice else { return }
            voiceStarted = false
            voiceProcessing = false
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                voiceNotice = "Je n’ai pas entendu de phrase. Réessaie."
                return
            }
            ask(text, spokenSession: generation)
        }
    }

    private func closeVoice() {
        stopVoice()
        showsVoice = false
    }

    private func stopVoice() {
        voiceGeneration = UUID()
        if voiceStarted { whisper.stopRecordingWithoutTranscription() }
        voiceStarted = false
        voiceProcessing = false
        speaker.stopSpeaking(at: .immediate)
    }

    private func readVoiceReply(_ text: String, as agent: AgentType, session: UUID?, language: String? = nil) {
        guard let session, session == voiceGeneration, showsVoice, scenePhase == .active else { return }
        let utterance = AVSpeechUtterance(string: text)
        if let language {
            utterance.voice = AVSpeechSynthesisVoice(language: language)
        } else {
            utterance.voice = agent.preferredSpeechVoiceIdentifiers.compactMap { AVSpeechSynthesisVoice(identifier: $0) }.first
                ?? AVSpeechSynthesisVoice(language: agent.localeCode)
        }
        speaker.usesApplicationAudioSession = false
        speaker.speak(utterance)
        voiceNotice = "Réponse lue. Touche Parler pour continuer."
    }

    private func cancelReply() {
        guard let turn = activeTurn else { return }
        activeTurn = nil
        history.answer("Réponse interrompue.", to: turn, in: conversationID)
        status = ""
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

    private func sendCodingHandoffIfActive(_ text: String) -> Bool {
        guard let task = history.codeHandoff(in: conversationID) else { return false }
        input = ""
        if LAMCodeHandoff.userRequestsReturn(text) {
            history.setCodeHandoff(nil, in: conversationID)
            activeAgent = .sarah
            history.append(LegacyChatTurn(question: text, answer: "Je reprends la conversation.",
                                          agentName: "Sarah"), to: conversationID)
            return true
        }
        activeAgent = .esther
        let turn = LegacyChatTurn(question: text, answer: nil)
        history.append(turn, to: conversationID)
        guard let model else {
            history.answer("Le moteur local est indisponible. Je garde la main sur ce projet.",
                           to: turn.id, in: conversationID, agentName: "Raphaël")
            return true
        }
        activeTurn = turn.id
        status = "Raphaël examine le fichier…"
        let prompt = task.prompt(instruction: text, compact: true)
        QwenLocalCodeRuntime.shared.generate(modelURL: model, system: prompt.system, user: prompt.user,
                                             maxTokens: 110, compact: true) { result in
            guard activeTurn == turn.id else { return }
            activeTurn = nil
            status = ""
            guard var current = history.codeHandoff(in: conversationID), current.id == task.id else {
                history.answer("L’analyse a été arrêtée : un autre fichier a été ouvert.",
                               to: turn.id, in: conversationID, agentName: "Raphaël")
                return
            }
            guard let raw = try? result.get(), let reply = LAMCodeHandoff.Reply.parse(raw) else {
                history.answer("La réponse du moteur local n’est pas exploitable. Rien n’a été modifié.",
                               to: turn.id, in: conversationID, agentName: "Raphaël")
                return
            }
            current.lastInstruction = LAMCodeHandoff.prefix(text, bytes: 240)
            current.lastReply = LAMCodeHandoff.prefix(reply.reply, bytes: 300)
            history.setCodeHandoff(reply.phase == .finished ? nil : current, in: conversationID)
            history.answer(reply.reply + (reply.phase == .finished ? "\n\nSarah reprend la conversation." : ""),
                           to: turn.id, in: conversationID, agentName: "Raphaël")
            if reply.phase == .finished { activeAgent = .sarah }
        }
        return true
    }

    private func ask(_ typed: String, spokenSession: UUID? = nil) {
        let clean = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let replyingAgent = activeAgent
        guard !busy, !clean.isEmpty else { return }
        if LAMChatQuickStart.answers(clean) {
            LAMChatQuickStart.markPickerResolved()
            let answer = LAMChatQuickStart.guide(lightweight: true)
            history.append(LegacyChatTurn(question: clean, answer: answer, agentName: AgentType.sarah.displayName),
                           to: conversationID)
            input = ""
            status = ""
            readVoiceReply(answer, as: .sarah, session: spokenSession)
            return
        }
        if sendCodingHandoffIfActive(clean) { return }
        guard clean.utf8.count <= 320 else {
            status = "Écris une question plus courte."
            if spokenSession != nil { voiceNotice = "La phrase est trop longue. Essaie une question plus courte." }
            return
        }
        legacyLiveWebID = nil
        legacyPendingWeb = nil
        if let query = SarahWebActivity.explicitQuery(clean) {
            let turn = LegacyChatTurn(question: clean, answer: nil)
            history.append(turn, to: conversationID)
            input = ""
            guard !query.isEmpty else {
                history.answer("Qu’est-ce que tu veux chercher sur Internet ?", to: turn.id, in: conversationID, agentName: "Sarah")
                return
            }
            activeTurn = turn.id
            legacyLiveWebID = turn.id
            legacyPendingWeb = WebSearchService.shared.pendingChatActivity(query: query)
            status = ""
            Task { @MainActor in
                let result = await WebSearchService.shared.activity(for: query)
                guard activeTurn == turn.id else { return }
                history.answer("", to: turn.id, in: conversationID, agentName: "Sarah", webActivity: result)
                activeTurn = nil
            }
            return
        }
        if let request = BureauAgentCallCommand.pointTranslation(clean), let word = request.word {
            let turn = LegacyChatTurn(question: clean, answer: nil)
            let target = request.target.flatMap { TranslationEngine.TargetLanguage(rawValue: $0.rawValue) }
            history.append(turn, to: conversationID)
            input = ""
            activeTurn = turn.id
            status = "Yohan traduit…"
            Task { @MainActor in
                let result = await BureauAgentChatLocal.translate(
                    word, preferredTarget: target, preferredSource: request.source?.rawValue
                )
                guard activeTurn == turn.id else { return }
                history.answer(result.display + result.attribution, to: turn.id, in: conversationID, agentName: "Yohan")
                activeTurn = nil
                status = ""
                // Point translation replies can be in Hebrew; only use French voice for ordinary chat.
                let code = request.target?.rawValue
                readVoiceReply(result.display, as: .yohan, session: spokenSession,
                               language: code == "he" ? "he-IL" : (code == "en" ? "en-US" : nil))
            }
            return
        }
        guard let model else {
            status = "Cette version ne contient pas un modèle local utilisable."
            if spokenSession != nil { voiceNotice = status }
            return
        }
        let safe = clean.replacingOccurrences(of: "<|", with: "")
            .replacingOccurrences(of: "|>", with: "")
        let turn = LegacyChatTurn(question: clean, answer: nil)
        history.append(turn, to: conversationID)
        activeTurn = turn.id
        status = "\(replyingAgent.displayName) prépare une réponse…"
        input = ""
        QwenLocalCodeRuntime.shared.generate(
            modelURL: model,
            system: "Tu es \(replyingAgent.displayName), un assistant local. Réponds clairement en français, en deux phrases, sans prétendre avoir utilisé des outils.",
            user: safe,
            maxTokens: 72,
            compact: true
        ) { result in
            // The runtime's public completion is delivered on the main queue.
            guard activeTurn == turn.id else { return }
            activeTurn = nil
            switch result {
            case .success(let response) where !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                history.answer(response, to: turn.id, in: conversationID, agentName: replyingAgent.displayName)
                status = ""
                readVoiceReply(response, as: replyingAgent, session: spokenSession)
            case .success:
                history.answer("Le moteur local n’a produit aucun texte.", to: turn.id, in: conversationID)
                if input.isEmpty { input = clean }
                status = "Tu peux renvoyer la question."
                if spokenSession != nil { voiceNotice = "Le moteur local n’a produit aucun texte. Réessaie." }
            case .failure(let error):
                // Keep the attempted turn and its real failure instead of leaving a blank chat.
                history.answer(error.localizedDescription, to: turn.id, in: conversationID)
                if input.isEmpty { input = clean }
                status = "Tu peux renvoyer la question."
                if spokenSession != nil { voiceNotice = error.localizedDescription }
            }
        }
    }
}

/// One settings line: a coloured rounded icon and its title.
private struct LAMSettingsRow: View {
    let title: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
        }
        .frame(minHeight: 36)
    }
}
