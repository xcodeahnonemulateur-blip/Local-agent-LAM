import SwiftUI
import UIKit
import AVFoundation
import SarayaDesktopBridge
import CoreAudioKit
import UniformTypeIdentifiers

/// Vue Réglages de Sarah AI Multi-Agents : moteurs locaux, voix et runtime de code agentique optionnel :
/// - Section Mode : Bouton et sélecteur interactif des Modes (Sarah, Nathan, Esther, Tom, Yohan, Ethel)
/// - Connexions locales et raccourcis vers les fonctions natives
/// - Écosystème des 6 Agents & Voix Siri dédiées
/// - Contrôles de vitesse, tonalité et détection vocale VAD
@available(iOS 15.0, *)
public struct SettingsView: View {
    @Environment(\.presentationMode) var presentationMode
    @ObservedObject var viewModel: ChatViewModel
    let onTestVoice: () -> Void
    let onOpenTranslateLive: () -> Void
    
    @State private var speechRate: Double = 0.52
    @State private var speechPitch: Double = 1.05
    @State private var vadSensitivity: Double = 0.65
    @State private var showsAccessibleAssistance = false
    
    // Connexions Réseaux Sociaux
    @State private var isInstagramConnected: Bool = false
    @State private var isTikTokConnected: Bool = false
    @State private var isYouTubeConnected: Bool = false
    @State private var isTwitterConnected: Bool = false
    @State private var isGitHubConnected: Bool = false
    @State private var isGoogleConnected: Bool = false
    
    public init(viewModel: ChatViewModel, onTestVoice: @escaping () -> Void,
                onOpenTranslateLive: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onTestVoice = onTestVoice
        self.onOpenTranslateLive = onOpenTranslateLive
    }

    /// Accueil des réglages : sombre, compact et cohérent avec le menu latéral.
    public var body: some View {
        NavigationView {
            ZStack {
                LAMInterfaceColors.background
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        #if LAM_STAFF_PILOT
                        if LAMStaffPilot.endpoint != nil {
                            staffCard
                        }
                        #endif

                        settingsGroup("Général") {
                            LAMAppearanceSettingsToggle()
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            settingsDivider
                            settingsLink(
                                destination: LAMLanguageSettingsView(),
                                icon: "globe",
                                tint: .blue,
                                title: "Langue",
                                detail: "Langue de l’interface",
                                accessibilityID: "lam.settings.language"
                            )
                            settingsDivider
                            settingsLink(
                                destination: LAMNicknameSettingsView(),
                                icon: "person.crop.circle",
                                tint: .indigo,
                                title: "Prénom ou pseudo",
                                detail: "Personnaliser l’accueil de Sarah",
                                accessibilityID: "lam.settings.nickname"
                            )
                        }

                        settingsGroup("Agents et connexions") {
                            settingsLink(
                                destination: AgentsSettingsView(viewModel: viewModel),
                                icon: "person.2.fill",
                                tint: .purple,
                                title: "Agents",
                                detail: "Les assistants et leurs rôles"
                            )
                            settingsDivider
                            settingsLink(
                                destination: SkillsSettingsView(openTranslateLive: openTranslateLive, openWebsiteStudio: openWebsiteStudio),
                                icon: "sparkles.rectangle.stack",
                                tint: .orange,
                                title: "Skills",
                                detail: "Fonctions de Local Agent LLM"
                            )
                            settingsDivider
                            settingsLink(
                                destination: ConnectionsSettingsView(),
                                icon: "link",
                                tint: .teal,
                                title: "Connexions",
                                detail: "Appareils et intégrations"
                            )
                            if #available(iOS 16.0, *) {
                                settingsDivider
                                settingsLink(
                                    destination: LAMDesktopPairingScreen(),
                                    icon: "desktopcomputer",
                                    tint: .cyan,
                                    title: "Connexion Desktop",
                                    detail: "Scanner Orbit et jumelage local"
                                )
                            }
                        }

                        settingsGroup("Voix et audio") {
                            settingsLink(
                                destination: VoiceAndSpeechSettingsView(
                                    viewModel: viewModel,
                                    speechRate: $speechRate,
                                    vadSensitivity: $vadSensitivity
                                ),
                                icon: "waveform",
                                tint: .pink,
                                title: "Voix et parole",
                                detail: "Voix, vitesse et microphone"
                            )
                            settingsDivider
                            settingsLink(
                                destination: AirPodsTranslationSettingsView(),
                                icon: "airpodspro",
                                tint: .gray,
                                title: "Écouteurs et traduction",
                                detail: "AirPods, français et hébreu"
                            )
                        }

                        settingsGroup("Assistance") {
                            Button { showsAccessibleAssistance = true } label: {
                                settingsRow(icon: "accessibility", tint: .blue, title: "Accessibilité et assistance",
                                            detail: "Réveil, appels et messages avec validation", chevron: false)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("lam.accessibility.assistance")
                            settingsDivider
                            settingsLink(
                                destination: SarahIsraelAlertSettingsView(),
                                icon: "bell.badge.fill",
                                tint: .red,
                                title: "Informations Israël",
                                detail: "Flux Pikoud HaOref, notifications complémentaires"
                            )
                        }

                        settingsGroup("Moteur et création") {
                            settingsLink(
                                destination: SarahEngineSettingsView(viewModel: viewModel, onTestVoice: onTestVoice),
                                icon: "cpu.fill",
                                tint: .indigo,
                                title: "Sarah Engine",
                                detail: HardwareDetector.detectTier() == .highEnd ? "Optimisé pour cet iPhone" : "Adapté à cet iPhone"
                            )
                            settingsDivider
                            settingsLink(
                                destination: LocalGenerationSettingsView(),
                                icon: "wand.and.stars",
                                tint: .orange,
                                title: "Création locale",
                                detail: "Images et vidéo adaptées à l’iPhone"
                            )
                        }

                        settingsGroup("Données") {
                            settingsLink(
                                destination: DataAndConversationsSettingsView(
                                    viewModel: viewModel,
                                    onStartNewChat: startNewChatAndDismiss
                                ),
                                icon: "bubble.left.and.bubble.right.fill",
                                tint: .green,
                                title: "Données et discussions",
                                detail: "Historique et nouvelle conversation"
                            )
                            settingsDivider
                            LAMShakeReportToggle()
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            settingsDivider
                            settingsLink(
                                destination: AboutSettingsView(),
                                icon: "info.circle.fill",
                                tint: .gray,
                                title: "À propos",
                                detail: "Version, licences et notices"
                            )
                        }

                        Text("Local Agent LAM · Sarah Engine, sur l’iPhone")
                            .font(.footnote)
                            .foregroundColor(LAMInterfaceColors.muted)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
                .accessibilityIdentifier("lam.localized.settings.scroll")
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Terminé") {
                        saveVoiceSettingsAndDismiss()
                    }
                    .foregroundColor(viewModel.activeAgent.themeColor)
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: loadVoiceSettings)
        .fullScreenCover(isPresented: $showsAccessibleAssistance) {
            AssistedActionsView(onEmergencyStop: { viewModel.stopAssistance() })
        }
    }

    private var engineHeader: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.sarahCyan.opacity(0.15))

                Image(systemName: "cpu.fill")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(.sarahCyan)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 4) {
                Text("Sarah Engine")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(LAMInterfaceColors.ink)

                Text("Agents, voix et modèles locaux")
                    .font(.system(size: 14))
                    .foregroundColor(LAMInterfaceColors.muted)
            }

            Spacer(minLength: 8)

            Text(LocalizedStringKey(HardwareDetector.detectTier() == .highEnd ? "Optimisé" : "Adapté"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.green)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LAMInterfaceColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LAMInterfaceColors.surface, lineWidth: 1)
        )
    }

    #if LAM_STAFF_PILOT
    /// Staff in a card of its own, first, as in the admin mock-up.
    private var staffCard: some View {
        NavigationLink(destination: LAMStaffView()) {
            HStack(spacing: 14) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 52, height: 52)
                    .background(Color.indigo, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Staff").font(.system(size: 18, weight: .bold)).foregroundColor(LAMInterfaceColors.ink)
                    Text("Espace administrateur").font(.system(size: 13)).foregroundColor(LAMInterfaceColors.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LAMInterfaceColors.muted)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LAMInterfaceColors.card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(LAMInterfaceColors.surface, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lam.settings.staff")
    }
    #endif

    /// A titled group of rows on one rounded card.
    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 13, weight: .semibold))
                .textCase(.uppercase)
                .foregroundColor(LAMInterfaceColors.muted)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LAMInterfaceColors.card))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(LAMInterfaceColors.surface, lineWidth: 1))
        }
    }

    private func settingsRow(icon: String, tint: Color, title: String, detail: String, chevron: Bool) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title)).font(.system(size: 17)).foregroundColor(LAMInterfaceColors.ink)
                Text(LocalizedStringKey(detail)).font(.system(size: 13)).foregroundColor(LAMInterfaceColors.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(LAMInterfaceColors.muted)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
    }

    private var settingsDivider: some View {
        Rectangle()
            .fill(LAMInterfaceColors.surface)
            .frame(height: 1)
            .padding(.leading, 62)
    }

    private func settingsLink<Destination: View>(
        destination: Destination,
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        accessibilityID: String? = nil
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(tint)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(title))
                        .font(.system(size: 17, weight: .regular))
                        .foregroundColor(LAMInterfaceColors.ink)

                    Text(LocalizedStringKey(detail))
                        .font(.system(size: 13))
                        .foregroundColor(LAMInterfaceColors.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LAMInterfaceColors.muted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .modifier(LAMOptionalAccessibilityID(identifier: accessibilityID))
    }

    private func loadVoiceSettings() {
        let settings = StorageService.shared.loadState().voiceSettings
        speechRate = Double(settings.speechRate)
        speechPitch = Double(settings.speechPitch)
        vadSensitivity = Double(settings.vadSensitivity)
    }

    private func saveVoiceSettingsAndDismiss() {
        HapticService.shared.buttonTap()
        viewModel.saveVoiceSettings(
            rate: Float(speechRate),
            pitch: Float(speechPitch),
            vadSensitivity: Float(vadSensitivity)
        )
        presentationMode.wrappedValue.dismiss()
    }

    private func openTranslateLive() {
        HapticService.shared.buttonTap()
        onOpenTranslateLive()
    }

    private func openWebsiteStudio() {
        HapticService.shared.buttonTap()
        viewModel.isShowingWebsiteBuilder = true
        presentationMode.wrappedValue.dismiss()
    }

    private func startNewChatAndDismiss() {
        HapticService.shared.buttonTap()
        viewModel.startNewChat()
        presentationMode.wrappedValue.dismiss()
    }

    // Conservé temporairement comme référence des anciens réglages détaillés.
    // L'interface affichée par `body` est désormais l'accueil hiérarchisé ci-dessus.
    private var legacySettingsBody: some View {
        NavigationView {
            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.07)
                    .ignoresSafeArea()
                
                Form {
                    // 0. Section Mode de Fonctionnement & Agent Actif
                    Section(header: Text("✨ Mode de Fonctionnement").foregroundColor(Color(red: 0.85, green: 0.55, blue: 1.0))) {
                        
                        // Carte du Mode Actuel avec bouton interactif
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(viewModel.activeAgent.themeColor.opacity(0.20))
                                        .frame(width: 44, height: 44)
                                    
                                    Image(systemName: viewModel.activeAgent.iconName)
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundColor(viewModel.activeAgent.themeColor)
                                }
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("Mode \(viewModel.activeAgent.rawValue)")
                                            .font(.system(size: 16, weight: .bold, design: .rounded))
                                            .foregroundColor(.white)
                                        
                                        Text("ACTIF")
                                            .font(.system(size: 9, weight: .black, design: .rounded))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(viewModel.activeAgent.themeColor)
                                            .cornerRadius(4)
                                    }
                                    
                                    Text(viewModel.activeAgent.specialtySubtitle)
                                        .font(.system(size: 11))
                                        .foregroundColor(.gray)
                                        .lineLimit(1)
                                }
                                
                                Spacer()
                            }
                            
                            // Barre horizontale des 6 capsules d'agents
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(AgentType.allCases) { agent in
                                        Button(action: {
                                            HapticService.shared.buttonTap()
                                            viewModel.activeAgent = agent
                                        }) {
                                            HStack(spacing: 5) {
                                                Image(systemName: agent.iconName)
                                                    .font(.system(size: 11, weight: .bold))
                                                Text(agent.rawValue)
                                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            }
                                            .foregroundColor(viewModel.activeAgent == agent ? .white : .gray)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                viewModel.activeAgent == agent ?
                                                agent.themeColor.opacity(0.35) :
                                                Color.white.opacity(0.06)
                                            )
                                            .cornerRadius(12)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .stroke(
                                                        viewModel.activeAgent == agent ? agent.themeColor : Color.clear,
                                                        lineWidth: 1
                                                    )
                                            )
                                        }
                                        .buttonStyle(PlainButtonStyle())
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    
                    // 1. Section Moteur IA Local On-Device (Sarah Neural Engine)
                    Section(header: Text("🧠 Moteur 100% Local On-Device").foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Moteur Actif :")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text("Sarah Neural Engine")
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))
                            }
                            
                            HStack {
                                Text("Mode d'Inférence :")
                                    .font(.system(size: 12))
                                    .foregroundColor(.gray)
                                Spacer()
                                Text("100% Local (Apple Neural Engine / GPU)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.green)
                            }
                            
                            Text("Toutes les réponses textuelles et traitements neuronaux sont exécutés localement sur la puce de votre iPhone, sans aucun recours à des serveurs distants.")
                                .font(.system(size: 11))
                                .foregroundColor(.gray.opacity(0.85))
                                .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color(red: 0.12, green: 0.12, blue: 0.16))
                    
                    // 2. Section Connexions & Réseaux Sociaux
                    Section(header: Text("🔗 Réseaux Sociaux & Connexions").foregroundColor(Color(red: 0.85, green: 0.55, blue: 1.0))) {
                        
                        // Instagram
                        connectionRow(
                            title: "Instagram",
                            icon: "camera.fill",
                            iconColor: Color(red: 0.85, green: 0.15, blue: 0.55),
                            isConnected: $isInstagramConnected,
                            description: "Partage de photos & publications",
                            onConnect: {
                                openURL("https://www.instagram.com/accounts/login/")
                            }
                        )
                        
                        // TikTok
                        connectionRow(
                            title: "TikTok",
                            icon: "music.note",
                            iconColor: Color(red: 0.95, green: 0.15, blue: 0.35),
                            isConnected: $isTikTokConnected,
                            description: "Partage & publications",
                            onConnect: {
                                openURL("https://www.tiktok.com/login")
                            }
                        )
                        
                        // YouTube
                        connectionRow(
                            title: "YouTube",
                            icon: "play.rectangle.fill",
                            iconColor: Color.red,
                            isConnected: $isYouTubeConnected,
                            description: "Gestion de chaîne & vidéos",
                            onConnect: {
                                openURL("https://youtube.com")
                            }
                        )
                        
                        // Twitter / X
                        connectionRow(
                            title: "Twitter / X",
                            icon: "xmark.circle.fill",
                            iconColor: Color.white,
                            isConnected: $isTwitterConnected,
                            description: "Publications & interactions",
                            onConnect: {
                                openURL("https://twitter.com/login")
                            }
                        )
                        
                        // GitHub
                        connectionRow(
                            title: "GitHub",
                            icon: "chevron.left.forwardslash.chevron.right",
                            iconColor: Color.white,
                            isConnected: $isGitHubConnected,
                            description: "Accès dépôts & code",
                            onConnect: {
                                openURL("https://github.com/login")
                            }
                        )
                        
                        // Google / Firebase
                        connectionRow(
                            title: "Google / Firebase",
                            icon: "g.circle.fill",
                            iconColor: Color(red: 0.98, green: 0.45, blue: 0.15),
                            isConnected: $isGoogleConnected,
                            description: "Services & synchronisation",
                            onConnect: {
                                openURL("https://accounts.google.com")
                            }
                        )
                    }
                    .listRowBackground(Color(red: 0.12, green: 0.12, blue: 0.16))
                    
                    // 3. Écosystème des 6 Agents & Voix Siri Dédiées
                    Section(header: Text("Écosystème des 6 Agents Autonomes").foregroundColor(.white)) {
                        agentRow(
                            agent: .sarah,
                            subtitle: "Voix système principale (Rose néon)",
                            testPhrase: "Bonjour ! Je suis Sarah, votre agent pilote."
                        )
                        
                        agentRow(
                            agent: .nathan,
                            subtitle: "Expert Réseaux Sociaux & Automatisation (Violet Néon)",
                            testPhrase: "Salut ! C'est Nathan. Je suis prêt pour la gestion de tes réseaux sociaux et automatisations."
                        )
                        
                        agentRow(
                            agent: .esther,
                            subtitle: "Voix de synthèse build & code (Bleu ciel)",
                            testPhrase: "Bonjour ! C'est Esther. Prête pour le build et le voice coding !"
                        )
                        
                        agentRow(
                            agent: .tom,
                            subtitle: "Voix conversationnelle dédiée (Vert émeraude)",
                            testPhrase: "Salut ! C'est Tom. Je suis prêt pour analyser l'histoire et la géopolitique mondiale."
                        )
                        
                        agentRow(
                            agent: .yohan,
                            subtitle: "Voix masculine bilingue FR ⇄ HE (Siri Canadien)",
                            testPhrase: "Shalom ! C'est Yoann à votre service pour toutes vos traductions en hébreu."
                        )
                        
                        agentRow(
                            agent: .ethel,
                            subtitle: "Voix féminine dédiée (Thème Bleu & Rouge)",
                            testPhrase: "Bonjour ! Je suis Ethel. Mon espace est prêt et attend vos prochaines instructions !"
                        )
                    }
                    .listRowBackground(Color(red: 0.12, green: 0.12, blue: 0.16))
                    
                    // 4. Microphone & Détection Vocale Full-Duplex
                    Section(header: Text("Microphone & Détection Vocale VAD").foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Sensibilité VAD Full-Duplex")
                                Spacer()
                                Text("\(Int(vadSensitivity * 100))%")
                                    .foregroundColor(.gray)
                            }
                            Slider(value: $vadSensitivity, in: 0.3...0.9, step: 0.05)
                                .tint(Color(red: 0.0, green: 0.78, blue: 1.0))
                        }
                        
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Vitesse de parole")
                                Spacer()
                                Text(String(format: "%.2fx", speechRate * 2.0))
                                    .foregroundColor(.gray)
                            }
                            Slider(value: $speechRate, in: 0.35...0.65, step: 0.01)
                                .tint(Color(red: 0.0, green: 0.78, blue: 1.0))
                        }
                    }
                    .listRowBackground(Color(red: 0.12, green: 0.12, blue: 0.16))
                    
                    // 5. Historique & Réinitialisation
                    Section(header: Text("Historique de Discussion").foregroundColor(.red)) {
                        Button(role: .destructive, action: {
                            HapticService.shared.buttonTap()
                            viewModel.startNewChat()
                            presentationMode.wrappedValue.dismiss()
                        }) {
                            HStack {
                                Image(systemName: "arrow.counterclockwise")
                                Text("Réinitialiser la conversation")
                            }
                        }
                    }
                    .listRowBackground(Color(red: 0.12, green: 0.12, blue: 0.16))

                    Section(header: Text("À propos").foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))) {
                        NavigationLink(destination: LegalNoticesView()) {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Licences et notices")
                                        .foregroundColor(.white)
                                    Text("Sarah Engine, modèle IA et composants système")
                                        .font(.system(size: 11))
                                        .foregroundColor(.gray)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color(red: 0.12, green: 0.12, blue: 0.16))
                }
                .hideScrollContentBackground()
            }
            .navigationTitle("⚙️ Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") {
                        HapticService.shared.buttonTap()
                        viewModel.saveVoiceSettings(
                            rate: Float(speechRate),
                            pitch: Float(speechPitch),
                            vadSensitivity: Float(vadSensitivity)
                        )
                        presentationMode.wrappedValue.dismiss()
                    }
                    .foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))
                }
            }
            .onAppear {
                let s = StorageService.shared.loadState().voiceSettings
                self.speechRate = Double(s.speechRate)
                self.speechPitch = Double(s.speechPitch)
                self.vadSensitivity = Double(s.vadSensitivity)
            }
        }
    }
    
    // MARK: - Ligne de connexion réseau social
    
    @ViewBuilder
    private func connectionRow(
        title: String,
        icon: String,
        iconColor: Color,
        isConnected: Binding<Bool>,
        description: String,
        onConnect: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(iconColor.opacity(0.15))
                    .frame(width: 36, height: 36)
                
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(iconColor)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                Text(description)
                    .font(.system(size: 11))
                    .foregroundColor(.gray)
            }
            
            Spacer()
            
            if isConnected.wrappedValue {
                Button(action: {
                    HapticService.shared.buttonTap()
                    isConnected.wrappedValue = false
                }) {
                    Text("Connecté")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
            } else {
                Button(action: {
                    HapticService.shared.buttonTap()
                    onConnect()
                }) {
                    Text("Connecter")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.0, green: 0.78, blue: 1.0))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(red: 0.0, green: 0.78, blue: 1.0).opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(.vertical, 4)
    }
    
    // MARK: - Ouverture URL
    
    private func openURL(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url)
    }
    
    // MARK: - Ligne Agent
    
    @ViewBuilder
    private func agentRow(agent: AgentType, subtitle: String, testPhrase: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(agent.themeColor.opacity(0.2))
                    .frame(width: 36, height: 36)
                
                Image(systemName: agent.iconName)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(agent.themeColor)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.rawValue)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
            }
            
            Spacer()
            
            Button(action: {
                HapticService.shared.buttonTap()
                MultiAgentVoiceManager.shared.speak(text: testPhrase, for: agent)
            }) {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundColor(agent.themeColor)
                    .padding(8)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Accueil et destinations des réglages

/// Une ligne compacte, inspirée des listes de réglages iOS, réutilisée par
/// l'accueil pour garder la hiérarchie lisible sans masquer les informations.
@available(iOS 15.0, *)
private struct SettingsHomeRow: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundColor(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

@available(iOS 15.0, *)
private struct AgentsSettingsView: View {
    @ObservedObject var viewModel: ChatViewModel

    var body: some View {
        List {
            Section("Agent actif") {
                HStack(spacing: 12) {
                    Image(systemName: viewModel.activeAgent.iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(viewModel.activeAgent.themeColor)
                        .frame(width: 38, height: 38)
                        .background(viewModel.activeAgent.themeColor.opacity(0.14))
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(settingsDisplayName(for: viewModel.activeAgent))
                            .font(.headline)
                        Text(viewModel.activeAgent.specialtySubtitle)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("Tous les agents") {
                ForEach(AgentType.allCases) { agent in
                    HStack(spacing: 8) {
                        Button {
                            HapticService.shared.buttonTap()
                            viewModel.activeAgent = agent
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: agent.iconName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(agent.themeColor)
                                    .frame(width: 34, height: 34)
                                    .background(agent.themeColor.opacity(0.12))
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(settingsDisplayName(for: agent))
                                        .font(.body.weight(.semibold))
                                        .foregroundColor(.primary)
                                    Text(agent.specialtySubtitle)
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 8)

                                if viewModel.activeAgent == agent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(agent.themeColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())

                        Button {
                            HapticService.shared.buttonTap()
                            MultiAgentVoiceManager.shared.speak(
                                text: settingsTestPhrase(for: agent),
                                for: agent
                            )
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(agent.themeColor)
                                .frame(width: 34, height: 34)
                                .background(agent.themeColor.opacity(0.12))
                                .clipShape(Circle())
                        }
                        .buttonStyle(BorderlessButtonStyle())
                        .accessibilityLabel("Écouter la voix de \(settingsDisplayName(for: agent))")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@available(iOS 15.0, *)
private struct SettingsCapabilityGrid<Content: View>: View {
    private let title: String
    private let intro: String
    private let content: Content

    init(title: String, intro: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.intro = intro
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(intro)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                content
            }
            .padding(18)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(LAMInterfaceColors.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@available(iOS 15.0, *)
private struct SettingsCapabilityTile: View {
    let title: String
    let detail: String
    let icon: String
    let tint: Color
    var actionable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                Spacer(minLength: 4)
                if actionable {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 117, alignment: .topLeading)
        .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(LAMInterfaceColors.surface, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

@available(iOS 15.0, *)
struct ConnectionsSettingsView: View {
    @AppStorage(LAMModules.pianoKey) private var pianoEnabled = true
    @ObservedObject private var watch = SarahWatchBridge.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 290 : 142), spacing: 10)]
    }

    init() {}

    private var watchDetail: String {
        if watch.isWatchReachable { return "Disponible pour Translate Live" }
        if watch.isWatchInstalled { return "App installée, montre non joignable" }
        return "App Watch non détectée"
    }

    var body: some View {
        SettingsCapabilityGrid(
            title: "Connexions",
            intro: "Gère les appareils que LAM peut utiliser. Aucun compte de service externe n’est relié ici."
        ) {
            Text("Sur l’iPhone")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                SettingsCapabilityTile(title: "Apple Watch", detail: watchDetail, icon: "applewatch", tint: .blue)
                NavigationLink(destination: AirPodsTranslationSettingsView()) {
                    SettingsCapabilityTile(title: "AirPods et écouteurs", detail: "Réglages audio de Translate Live",
                                           icon: "airpodspro", tint: .cyan, actionable: true)
                }
                .buttonStyle(.plain)
                if pianoEnabled {
                    NavigationLink(destination: PianoBluetoothPicker()) {
                        SettingsCapabilityTile(title: "Clavier MIDI", detail: "Jumeler un clavier Bluetooth pour Piano Live",
                                               icon: "pianokeys", tint: .purple, actionable: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lam.connections.piano-midi")
                }
            }

            Text("Sur l’ordinateur")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)
            if #available(iOS 16.0, *) {
                NavigationLink(destination: LAMDesktopPairingScreen()) {
                    SettingsCapabilityTile(title: "Connexion Desktop", detail: "Jumelage local avec le scanner Orbit rond",
                                           icon: "desktopcomputer", tint: .blue, actionable: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lam.connections.desktop")
            } else {
                SettingsCapabilityTile(title: "Connexion Desktop", detail: "Nécessite iOS 16 ou plus récent",
                                       icon: "desktopcomputer", tint: .blue)
            }

            Text("Services non intégrés")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)
            Text("Ces services ne peuvent pas encore être connectés à LAM.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                unavailableTile("Gmail", "envelope.fill", .red)
                unavailableTile("Google Agenda", "calendar", .blue)
                unavailableTile("Google Drive", "folder.fill", .green)
                unavailableTile("GitHub", "chevron.left.forwardslash.chevron.right", .gray)
                unavailableTile("Suno", "music.note", .purple)
            }
        }
    }

    private func unavailableTile(_ title: String, _ icon: String, _ tint: Color) -> some View {
        SettingsCapabilityTile(title: title, detail: "Non disponible", icon: icon, tint: tint)
    }
}

@available(iOS 15.0, *)
struct SkillsSettingsView: View {
    let openTranslateLive: () -> Void
    let openWebsiteStudio: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsMotionDesign = false

    init(openTranslateLive: @escaping () -> Void, openWebsiteStudio: @escaping () -> Void) {
        self.openTranslateLive = openTranslateLive
        self.openWebsiteStudio = openWebsiteStudio
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 290 : 142), spacing: 10)]
    }

    var body: some View {
        SettingsCapabilityGrid(
            title: "Skills",
            intro: "Retrouve les fonctions intégrées à LAM. Certaines demandent un modèle téléchargé."
        ) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                if #available(iOS 16.2, *) {
                    Button(action: openTranslateLive) {
                        SettingsCapabilityTile(title: "Translate Live", detail: "Traduction vocale en direct",
                                               icon: "waveform", tint: .cyan, actionable: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lam.skills.translate")
                }
                Button(action: openWebsiteStudio) {
                    SettingsCapabilityTile(title: "Agent développeur", detail: "Ouvrir l’atelier de création de sites",
                                           icon: "chevron.left.forwardslash.chevron.right", tint: .blue, actionable: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lam.skills.website")
                if #available(iOS 16.0, *) {
                    Button { showsMotionDesign = true } label: {
                        SettingsCapabilityTile(title: "Studio vidéo", detail: "Doublage hors ligne, montage et voix off",
                                               icon: "film", tint: .pink, actionable: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lam.skills.motionDesign")
                }
                NavigationLink(destination: LocalGenerationSettingsView()) {
                    SettingsCapabilityTile(title: "Création locale", detail: "Voir les modèles et les options de création",
                                           icon: "wand.and.stars", tint: .purple, actionable: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lam.skills.localCreation")
            }
        }
        .fullScreenCover(isPresented: $showsMotionDesign) {
            if #available(iOS 16.0, *) { MotionDesignStudioView() }
        }
    }
}

@available(iOS 15.0, *)
private struct VoiceAndSpeechSettingsView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Binding var speechRate: Double
    @Binding var vadSensitivity: Double

    var body: some View {
        List {
            Section("Voix active") {
                HStack(spacing: 12) {
                    Image(systemName: viewModel.activeAgent.iconName)
                        .foregroundColor(viewModel.activeAgent.themeColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settingsDisplayName(for: viewModel.activeAgent))
                        Text("\(settingsDisplayName(for: viewModel.activeAgent)) · Voix système Apple")
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.72))
                    }
                }
            }

            Section("Français canadien") {
                NavigationLink(destination: AgentVoicePickerView(agent: .sarah, canadianFrenchOnly: true)) {
                    Label("Voix canadiennes de Sarah", systemImage: "waveform")
                }
                .accessibilityIdentifier("sarah.voice.canadianFrench")
            }

            Section {
                ForEach(AgentType.allCases) { agent in
                    NavigationLink(destination: AgentVoicePickerView(agent: agent)) {
                        HStack(spacing: 12) {
                            Image(systemName: agent.iconName)
                                .foregroundColor(agent.themeColor)
                                .frame(width: 24)
                            Text(settingsDisplayName(for: agent))
                            Spacer()
                            Text(AgentVoicePickerView.currentVoiceLabel(for: agent))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } header: {
                Text("Voix de chaque agent")
            } footer: {
                Text("Choisissez une voix française (France, Canada, Belgique, Suisse) pour chaque agent. Le choix est appliqué tout de suite.")
            }

            Section("Parole") {
                settingSlider(
                    title: "Vitesse de parole",
                    value: String(format: "%.2fx", speechRate * 2.0),
                    binding: $speechRate,
                    range: 0.35...0.65,
                    step: 0.01
                )

                Text("La voix Apple conserve sa hauteur naturelle.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section("Microphone") {
                settingSlider(
                    title: "Sensibilité de détection vocale",
                    value: "\(Int(vadSensitivity * 100)) %",
                    binding: $vadSensitivity,
                    range: 0.30...0.90,
                    step: 0.05
                )
            }

            Section {
                Text("Les modifications sont enregistrées lorsque vous touchez Terminé dans les réglages.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("Voix et parole")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func settingSlider(
        title: String,
        value: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(value)
                    .foregroundColor(.secondary)
            }
            Slider(value: binding, in: range, step: step)
                .tint(.sarahCyan)
        }
        .padding(.vertical, 2)
    }
}

/// Choix de la voix d'un agent parmi les voix de synthèse que l’iPhone fournit aux apps.
@available(iOS 15.0, *)
private struct AgentVoicePickerView: View {
    let agent: AgentType
    private let canadianFrenchOnly: Bool
    @State private var chosenID: String?
    @State private var voices: [AVSpeechSynthesisVoice] = []

    init(agent: AgentType, canadianFrenchOnly: Bool = false) {
        self.agent = agent
        self.canadianFrenchOnly = canadianFrenchOnly
    }

    private struct Region: Identifiable {
        let code: String
        let title: String
        var id: String { code }
    }

    private static let regions: [Region] = [
        Region(code: "fr-FR", title: "France"), Region(code: "fr-CA", title: "Canada"),
        Region(code: "fr-BE", title: "Belgique"), Region(code: "fr-CH", title: "Suisse")
    ]

    static func currentVoiceLabel(for agent: AgentType) -> String {
        let manager = AgentVoiceManager.shared
        guard let id = manager.chosenVoiceIdentifier(for: agent) else { return "Automatique" }
        return manager.installedFrenchVoices().first(where: { $0.identifier == id })?.name
            ?? "Voix non installée"
    }

    var body: some View {
        List {
            if let chosenID, !voices.contains(where: { $0.identifier == chosenID }) {
                Section {
                    Text("La voix choisie n’est plus disponible. Ton choix reste enregistré ; LAM utilise temporairement une autre voix.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                Button {
                    select(nil)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatique").foregroundColor(.primary)
                            Text("Voix Apple disponible, qualité Premium ou Améliorée si possible")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if chosenID == nil {
                            Image(systemName: "checkmark").foregroundColor(.sarahCyan)
                        }
                    }
                }
            }

            ForEach(canadianFrenchOnly ? Self.regions.filter { $0.code == "fr-CA" } : Self.regions) { region in
                let regionVoices = voices.filter { normalized($0.language) == region.code.lowercased() }
                if !regionVoices.isEmpty || region.code == "fr-FR" || region.code == "fr-CA" {
                    Section(region.code == "fr-CA" ? "Français (Canada)" : region.title) {
                        if regionVoices.isEmpty {
                            Text(region.code == "fr-CA"
                                 ? "Aucune voix canadienne disponible sur cet iPhone. Ajoute-en une dans les réglages d’accessibilité de l’iPhone, puis reviens ici."
                                 : "Aucune voix disponible pour cette région sur cet iPhone.")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(regionVoices, id: \.identifier) { voice in
                                voiceRow(voice)
                            }
                        }
                    }
                }
            }

            let others = voices.filter { voice in !Self.regions.contains { $0.code.lowercased() == normalized(voice.language) } }
            if !canadianFrenchOnly && !others.isEmpty {
                Section("Autres voix françaises") {
                    ForEach(others, id: \.identifier) { voice in
                        voiceRow(voice)
                    }
                }
            }

            Section {
                Text("Sur l’iPhone : Réglages › Accessibilité › Lire et énoncer (ou Contenu énoncé) › Voix › Français (Canada). Télécharge une voix Premium ou Améliorée si elle est proposée, puis reviens dans LAM. Cet écran affiche les voix que l’iPhone fournit aux apps, pas forcément celles de l’assistant Siri.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle(canadianFrenchOnly ? "Voix de Sarah · Canada" : "Voix de \(settingsDisplayName(for: agent))")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: AgentVoiceManager.systemVoiceListDidChange)) { _ in reload() }
    }

    private func voiceRow(_ voice: AVSpeechSynthesisVoice) -> some View {
        HStack(spacing: 12) {
            Button {
                select(voice.identifier)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voice.name).foregroundColor(.primary)
                        Text(details(for: voice))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if chosenID == voice.identifier {
                        Image(systemName: "checkmark").foregroundColor(.sarahCyan)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())

            Button {
                AgentVoiceManager.shared.preview(voiceIdentifier: voice.identifier, for: agent, text: settingsTestPhrase(for: agent))
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundColor(agent.themeColor)
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel("Écouter \(voice.name)")
        }
        .padding(.vertical, 2)
    }

    private func details(for voice: AVSpeechSynthesisVoice) -> String {
        var parts: [String] = []
        switch voice.gender {
        case .female: parts.append("Femme")
        case .male: parts.append("Homme")
        default: break
        }
        // 3 = Premium (iOS 16+), 2 = Améliorée, 1 = Standard : valeurs brutes pour rester compatible.
        switch voice.quality.rawValue {
        case 3...: parts.append("Premium")
        case 2: parts.append("Améliorée")
        default: parts.append("Standard")
        }
        return parts.joined(separator: " · ")
    }

    private func normalized(_ language: String) -> String {
        language.replacingOccurrences(of: "_", with: "-").lowercased()
    }

    private func reload() {
        voices = AgentVoiceManager.shared.installedFrenchVoices()
        chosenID = AgentVoiceManager.shared.chosenVoiceIdentifier(for: agent)
    }

    private func select(_ identifier: String?) {
        guard AgentVoiceManager.shared.setChosenVoice(identifier, for: agent) else {
            reload()
            return
        }
        chosenID = identifier
        if let identifier {
            AgentVoiceManager.shared.preview(voiceIdentifier: identifier, for: agent, text: settingsTestPhrase(for: agent))
        }
    }
}

@available(iOS 15.0, *)
struct LocalGenerationSettingsView: View {
    @AppStorage("sarahAllowCloudGeneration") private var allowCloudGeneration: Bool = false
    @StateObject private var downloader = GenerativeModelDownloader.shared
    @State private var musicDownloadProgress: Double = 0
    @State private var musicStatus: String = ""
    @State private var isPreparingMusic: Bool = false

    private let imageProfile = SarahGenerativeModelCatalog.imageProfile()
    private let videoProfile = SarahGenerativeModelCatalog.videoProfile()
    private let musicProfile = SarahGenerativeModelCatalog.musicProfile()
    private let vocalSongProfile = SarahGenerativeModelCatalog.vocalSongProfile()

    var body: some View {
        ZStack {
            LAMInterfaceColors.background.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    capabilityCard(
                        icon: "photo.fill",
                        tint: .purple,
                        title: "Images",
                        profile: imageProfile,
                        kind: .image
                    )

                    capabilityCard(
                        icon: "video.fill",
                        tint: .orange,
                        title: "Vidéo",
                        profile: videoProfile,
                        kind: .video
                    )

                    musicCapabilityCard

                    vocalSongCapabilityCard

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Sélection automatique", systemImage: "cpu")
                            .font(.headline)
                            .foregroundColor(LAMInterfaceColors.ink)

                        Text("Sarah choisit le profil selon la RAM et la version d’iOS. Un futur iPhone plus puissant basculera automatiquement vers un profil plus lourd sans modifier l’interface.")
                            .font(.footnote)
                            .foregroundColor(LAMInterfaceColors.muted)

                        Text(String(format: "RAM détectée : %.1f Go • iOS %d", SarahGenerativeModelCatalog.physicalRAMGB, SarahGenerativeModelCatalog.iosMajor))
                            .font(.caption.monospaced())
                            .foregroundColor(LAMInterfaceColors.muted)
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(LAMInterfaceColors.card)
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $allowCloudGeneration) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Fallback réseau")
                                    .font(.headline)
                                    .foregroundColor(LAMInterfaceColors.ink)

                                Text("Utiliser un service distant seulement si le modèle local est indisponible.")
                                    .font(.footnote)
                                    .foregroundColor(LAMInterfaceColors.muted)
                            }
                        }
                        .tint(.purple)

                        if allowCloudGeneration {
                            Text("Les prompts de génération peuvent alors quitter l’iPhone. Sarah l’indiquera dans la réponse.")
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(LAMInterfaceColors.card)
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Règle de confidentialité", systemImage: "checkmark.shield.fill")
                            .font(.headline)
                            .foregroundColor(.green)

                        Text("Sarah n’affiche « local » que si les poids et l’inférence s’exécutent réellement sur l’iPhone. Un service distant doit être annoncé comme tel et reste désactivé par défaut pour les fonctions génératives.")
                            .font(.footnote)
                            .foregroundColor(LAMInterfaceColors.muted)
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(LAMInterfaceColors.card)
                    )
                }
                .padding(18)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("Création locale")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var musicCapabilityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.pink)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.pink.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Musique / instrumental")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LAMInterfaceColors.muted)

                    Text(musicProfile.displayName)
                        .font(.headline)
                        .foregroundColor(LAMInterfaceColors.ink)
                }

                Spacer(minLength: 8)
                statusBadge(musicProfile.runtimeState)
            }

            HStack(spacing: 8) {
                capsule(musicProfile.resolution)
                capsule(musicProfile.licenseName)
            }

            Text(musicProfile.note)
                .font(.footnote)
                .foregroundColor(LAMInterfaceColors.muted)
                .fixedSize(horizontal: false, vertical: true)

            if isPreparingMusic {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: musicDownloadProgress)
                        .tint(.pink)

                    HStack {
                        Text(musicStatus.isEmpty ? "Préparation du modèle…" : musicStatus)
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.58))
                        Spacer()
                        Text("\(Int(musicDownloadProgress * 100)) %")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(Color.white.opacity(0.58))
                    }
                }
            } else if musicProfile.runtimeState != .unsupported {
                Button {
                    HapticService.shared.buttonTap()
                    prepareMusicModel()
                } label: {
                    HStack {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Préparer le modèle musical local")
                        Spacer()
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.pink)
                    .padding(.vertical, 4)
                }
                .buttonStyle(PlainButtonStyle())
            }

            if !musicStatus.isEmpty && !isPreparingMusic {
                Text(musicStatus)
                    .font(.caption)
                    .foregroundColor(
                        musicStatus.contains("prêt") ? .green : LAMInterfaceColors.muted
                    )
            }

            if let source = URL(string: musicProfile.sourceURL), !musicProfile.sourceURL.isEmpty {
                Link(destination: source) {
                    Label("Source du modèle", systemImage: "arrow.up.right.square")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.pink)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LAMInterfaceColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LAMInterfaceColors.surface, lineWidth: 1)
        )
    }

    private var vocalSongCapabilityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "music.mic")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.cyan)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.cyan.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Chanson avec paroles")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LAMInterfaceColors.muted)

                    Text(vocalSongProfile.displayName)
                        .font(.headline)
                        .foregroundColor(LAMInterfaceColors.ink)
                }

                Spacer(minLength: 8)
                statusBadge(vocalSongProfile.runtimeState)
            }

            HStack(spacing: 8) {
                capsule(vocalSongProfile.resolution)
                capsule(vocalSongProfile.licenseName)
            }

            Text(vocalSongProfile.note)
                .font(.footnote)
                .foregroundColor(LAMInterfaceColors.muted)
                .fixedSize(horizontal: false, vertical: true)

            Text("Français et anglais prévus. L'option reste verrouillée tant qu'un runtime iPhone réellement local n'a pas été validé.")
                .font(.caption)
                .foregroundColor(.orange)

            if let source = URL(string: vocalSongProfile.sourceURL), !vocalSongProfile.sourceURL.isEmpty {
                Link(destination: source) {
                    Label("Projet ACE-Step", systemImage: "arrow.up.right.square")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.cyan)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LAMInterfaceColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LAMInterfaceColors.surface, lineWidth: 1)
        )
    }

    private func prepareMusicModel() {
        guard #available(iOS 27.0, *) else {
            musicStatus = "La génération musicale locale nécessite iOS 27."
            return
        }

        isPreparingMusic = true
        musicDownloadProgress = 0
        musicStatus = "Téléchargement du modèle musical…"

        SarahLocalMusicGenEngine.shared.prepareInstrumentalModel(
            progress: { value, file in
                musicDownloadProgress = value
                musicStatus = file.isEmpty ? "Téléchargement du modèle musical…" : file
            },
            completion: { result in
                isPreparingMusic = false
                switch result {
                case .success:
                    musicDownloadProgress = 1
                    musicStatus = "Modèle musical local prêt"
                case .failure(let error):
                    musicStatus = error.localizedDescription
                }
            }
        )
    }

    private func capabilityCard(
        icon: String,
        tint: Color,
        title: String,
        profile: SarahGenerativeModelProfile,
        kind: GenerativeModelDownloader.DownloadKind
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(tint.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LAMInterfaceColors.muted)

                    Text(profile.displayName)
                        .font(.headline)
                        .foregroundColor(LAMInterfaceColors.ink)
                }

                Spacer(minLength: 8)

                statusBadge(profile.runtimeState)
            }

            HStack(spacing: 8) {
                if profile.resolution != "—" {
                    capsule(profile.resolution)
                }
                if profile.licenseName != "—" {
                    capsule(profile.licenseName)
                }
            }

            Text(profile.note)
                .font(.footnote)
                .foregroundColor(LAMInterfaceColors.muted)
                .fixedSize(horizontal: false, vertical: true)

            modelInstallControls(profile: profile, kind: kind, tint: tint)

            if let source = URL(string: profile.sourceURL), !profile.sourceURL.isEmpty {
                Link(destination: source) {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.up.right.square")
                        Text("Source du modèle")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(tint)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LAMInterfaceColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LAMInterfaceColors.surface, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func modelInstallControls(
        profile: SarahGenerativeModelProfile,
        kind: GenerativeModelDownloader.DownloadKind,
        tint: Color
    ) -> some View {
        let installed = downloader.isInstalled(kind: kind)
        let isActive = downloader.isDownloading && downloader.activeKind == kind

        if profile.runtimeState == .unsupported {
            EmptyView()
        } else if isActive {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: downloader.progress)
                    .tint(tint)

                HStack {
                    Text(downloader.statusText)
                        .font(.caption)
                        .foregroundColor(Color.white.opacity(0.58))

                    Spacer()

                    Text("\(Int(downloader.progress * 100)) %")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(Color.white.opacity(0.58))
                }

                Button("Annuler") {
                    downloader.cancel()
                }
                .font(.footnote.weight(.semibold))
                .foregroundColor(.orange)
            }
        } else if installed {
            HStack(spacing: 8) {
                Image(systemName: kind == .image ? "checkmark.circle.fill" : "tray.and.arrow.down.fill")
                Text(kind == .image ? "Modèle local installé" : "Checkpoint local téléchargé")
            }
            .font(.footnote.weight(.semibold))
            .foregroundColor(.green)
        } else {
            Button {
                HapticService.shared.buttonTap()
                if kind == .image {
                    downloader.startImageModelDownload()
                } else {
                    downloader.startVideoModelDownload()
                }
            } label: {
                HStack {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(
                        kind == .image
                            ? "Télécharger le modèle local"
                            : (profile.identifier == "mobilei2v-027b"
                                ? "Télécharger MobileI2V"
                                : "Paquet vidéo non automatisé")
                    )
                    Spacer()
                }
                .font(.footnote.weight(.semibold))
                .foregroundColor(tint)
                .padding(.vertical, 4)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(kind == .video && profile.identifier != "mobilei2v-027b")
        }

        if !downloader.statusText.isEmpty,
           !downloader.isDownloading,
           downloader.activeKind == nil {
            Text(downloader.statusText)
                .font(.caption)
                .foregroundColor(LAMInterfaceColors.muted)
        }
    }

    private func capsule(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(Color.white.opacity(0.72))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(LAMInterfaceColors.surface))
    }

    private func statusBadge(_ state: SarahGenerativeRuntimeState) -> some View {
        let text: String
        let color: Color

        switch state {
        case .ready:
            text = "Prêt"
            color = .green
        case .requiresDownload:
            text = "À télécharger"
            color = .blue
        case .experimental:
            text = "Expérimental"
            color = .orange
        case .unsupported:
            text = "Indisponible"
            color = .gray
        }

        return Text(text)
            .font(.caption2.weight(.bold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.12)))
    }
}

/// Carte de la traduction en temps réel (100 % gratuite, avec ou sans Internet).
@available(iOS 15.0, *)
private struct TranslationEngineSettingsCard: View {
    @State private var packsRequested = false

    private var googleAvailable: Bool { TranslationEngine.shared.isGoogleOfflineAvailable }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Traduction en temps réel", systemImage: "character.bubble.fill")
                .font(.headline)
                .foregroundColor(.white)

            Text("Hébreu ⇄ français. Pour traduire hors ligne, installe le pack vocal de Sarah Engine et les langues de Google Traduction.")
                .font(.footnote)
                .foregroundColor(Color.white.opacity(0.54))

            if googleAvailable {
                Button(action: {
                    HapticService.shared.buttonTap()
                    TranslationEngine.shared.prepareOfflinePacks(for: ["he", "fr"])
                    packsRequested = true
                }) {
                    Text(packsRequested ? "Téléchargement lancé ✓" : "Télécharger les packs hébreu et français (~60 Mo)")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.cyan.opacity(0.22)))
                        .foregroundColor(.cyan)
                }
                .disabled(packsRequested)
            } else {
                Text("⚠️ Moteur Google non installé : lancer « pod install » sur le Mac puis ouvrir SarahIA.xcworkspace")
                    .font(.caption)
                    .foregroundColor(Color.orange.opacity(0.85))
            }

            Text("Les packs se téléchargent aussi tout seuls au premier lancement. Traductions affichées avec la mention « Traduit par Google ».")
                .font(.caption)
                .foregroundColor(Color.white.opacity(0.38))
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.075))
        )
    }
}

@available(iOS 15.0, *)
private struct SarahEngineSettingsView: View {
    @ObservedObject var viewModel: ChatViewModel
    let onTestVoice: () -> Void
    @StateObject private var engineInstaller = SarahEnginePackInstaller.shared
    @State private var showInstaller = false

    private let imageProfile = SarahGenerativeModelCatalog.imageProfile()
    private let videoProfile = SarahGenerativeModelCatalog.videoProfile()
    private let musicProfile = SarahGenerativeModelCatalog.musicProfile()
    private let vocalSongProfile = SarahGenerativeModelCatalog.vocalSongProfile()
    private let codingArchitect = SarahCodingModelCatalog.architect
    private let codingImplementer = SarahCodingModelCatalog.implementer

    var body: some View {
        ZStack {
            LAMInterfaceColors.background.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    LAMModuleControls()
                    Button {
                        showInstaller = true
                    } label: {
                        Label(engineInstaller.isInstalled ? "Sarah Engine installé" : "Installer le modèle", systemImage: "arrow.down.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.white)
                            .background(Color(red: 0.15, green: 0.31, blue: 0.71), in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                    .fullScreenCover(isPresented: $showInstaller) { SarahEngineInstallerView(engine: engineInstaller) }

                    engineCard(
                        icon: "cpu.fill",
                        tint: .cyan,
                        title: "Moteur texte",
                        value: SarahEnginePackInstaller.textModelStatus,
                        detail: String(
                            format: "%@ · %.1f Go de RAM",
                            SarahEnginePackInstaller.detectedDeviceName,
                            SarahGenerativeModelCatalog.physicalRAMGB
                        )
                    )

                    engineCard(
                        icon: "text.bubble.fill",
                        tint: .blue,
                        title: "Code · Architecte",
                        value: codingArchitect.displayName,
                        detail: codingArchitect.executionNote
                    )

                    engineCard(
                        icon: "hammer.fill",
                        tint: .indigo,
                        title: "Code · Code Worker",
                        value: codingImplementer.displayName,
                        detail: codingImplementer.executionNote
                    )

                    engineCard(
                        icon: "lock.shield.fill",
                        tint: .green,
                        title: "Traitement local",
                        value: "Sarah Engine",
                        detail: "Le moteur de code fonctionne sur cet appareil."
                    )

                    TranslationEngineSettingsCard()

                    engineCard(
                        icon: "photo.fill",
                        tint: .purple,
                        title: "Génération d’images",
                        value: imageProfile.displayName,
                        detail: imageProfile.note
                    )

                    engineCard(
                        icon: "video.fill",
                        tint: .orange,
                        title: "Génération vidéo",
                        value: videoProfile.displayName,
                        detail: videoProfile.note
                    )

                    engineCard(
                        icon: "music.note.list",
                        tint: .pink,
                        title: "Musique locale",
                        value: musicProfile.displayName,
                        detail: musicProfile.note
                    )

                    engineCard(
                        icon: "music.mic",
                        tint: .cyan,
                        title: "Chanson avec paroles",
                        value: vocalSongProfile.displayName,
                        detail: vocalSongProfile.note
                    )

                    Button {
                        HapticService.shared.buttonTap()
                        onTestVoice()
                    } label: {
                        HStack {
                            Image(systemName: "waveform.circle.fill")
                            Text("Tester le mode vocal")
                                .fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LAMInterfaceColors.muted)
                        }
                        .foregroundColor(LAMInterfaceColors.ink)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(LAMInterfaceColors.card)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(18)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("Sarah Engine")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func engineCard(
        icon: String,
        tint: Color,
        title: String,
        value: String,
        detail: String
    ) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(tint.opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LAMInterfaceColors.muted)

                Text(value)
                    .font(.headline)
                    .foregroundColor(LAMInterfaceColors.ink)

                Text(detail)
                    .font(.footnote)
                    .foregroundColor(LAMInterfaceColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LAMInterfaceColors.card)
        )
    }
}

@available(iOS 15.0, *)
private struct DataAndConversationsSettingsView: View {
    @ObservedObject var viewModel: ChatViewModel
    let onStartNewChat: () -> Void

    var body: some View {
        List {
            Section("Discussion actuelle") {
                Button(role: .destructive, action: onStartNewChat) {
                    Label("Réinitialiser la conversation", systemImage: "arrow.counterclockwise")
                }

                Text("Ouvre une nouvelle discussion vide. Les autres discussions restent accessibles depuis le menu principal.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section("Historique") {
                HStack {
                    Text("Discussions enregistrées")
                    Spacer()
                    Text("\(viewModel.conversations.count)")
                        .foregroundColor(.secondary)
                }
                Text("Vous pouvez sélectionner, archiver ou supprimer une discussion depuis le menu du chat.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section("Comportement de test") {
                Text("Après l’installation d’une nouvelle version, Sarah IA repart avec des données locales vierges. Après une fermeture complète, l’application ouvre aussi une nouvelle discussion vide. Une reprise après moins d’une heure conserve la discussion en cours.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("Données et discussions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@available(iOS 15.0, *)
struct AboutSettingsView: View {
    private var appVersion: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(shortVersion) (\(build))"
    }

    var body: some View {
        List {
            Section("Sarah IA") {
                HStack {
                    Text("Moteur")
                    Spacer()
                    Text("Sarah Engine")
                        .foregroundColor(.secondary)
                }

                HStack {
                    Text("Version")
                    Spacer()
                    Text(appVersion)
                        .foregroundColor(.secondary)
                }
            }

            Section("Développement agentique") {
                HStack {
                    Text("Architecte")
                    Spacer()
                    Text(SarahCodingModelCatalog.architect.displayName)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                HStack {
                    Text("Code Worker")
                    Spacer()
                    Text(SarahCodingModelCatalog.implementer.displayName)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                Text("Raphaël conserve la dernière révision du site, applique les nouvelles consignes sur ce même projet puis charge le HTML dans WebKit pour vérifier le DOM, le JavaScript et le responsive. Sarah reste l’orchestratrice des familles de modèles.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section("App Store") {
                if let reviewURL = URL(string: "https://apps.apple.com/app/id6836798813?action=write-review") {
                    Link(destination: reviewURL) {
                        Label("Écrire un avis sur l’App Store", systemImage: "star.bubble")
                    }
                    .accessibilityIdentifier("lam.store.write-review")
                }
            }

            Section("Traduction et voix locales") {
                Label("OpenAI Whisper · whisper.cpp", systemImage: "waveform")
                Text("La transcription vocale s’exécute sur l’iPhone avec le modèle Whisper d’OpenAI et le moteur libre whisper.cpp. Elle n’utilise pas d’API OpenAI en ligne.")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                #if canImport(Translation) && compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    Label("Traduction Apple", systemImage: "character.bubble")
                    Text("La traduction peut utiliser les packs Apple déjà installés, lorsque la paire de langues est prise en charge.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                #endif
                if TranslationEngine.shared.isGoogleOfflineAvailable {
                    Label("Google ML Kit · traduction sur l’appareil", systemImage: "character.bubble")
                    Text("Utilise les packs de langues Google déjà téléchargés. Une connexion peut être nécessaire la première fois pour installer ces packs.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Label("Voix de l’iPhone · Apple AVSpeechSynthesizer", systemImage: "speaker.wave.2")
                Text("La lecture utilise les voix de synthèse iOS disponibles sur cet iPhone. Ce service système Apple ne nécessite pas d’abonnement dans LAM et n’est pas open source.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .accessibilityIdentifier("lam.about.local-technologies")

            if #available(iOS 16.0, *) {
                Section("Studio vidéo · doublage hébreu → français") {
                    Text("Apple Vision peut lire les sous-titres visibles lorsque la reconnaissance de l’hébreu est disponible. Sinon, le Studio peut transcrire le son avec Whisper ou importer un fichier SRT.")
                    Text("Une voix française de l’iPhone lit le texte traduit. AVFoundation ajuste le niveau du son original et exporte le mixage en MP4. Le traitement ne transmet pas la vidéo à un serveur.")
                }
                .font(.footnote)
                .accessibilityIdentifier("lam.about.video-technologies")
            }

            Section("Informations légales") {
                NavigationLink(destination: LegalNoticesView()) {
                    SettingsHomeRow(
                        icon: "doc.text.magnifyingglass",
                        tint: .sarahCyan,
                        title: "Licences et notices",
                        detail: "Composants et attributions distribués"
                    )
                }
            }

            Section("Voix") {
                Text("Sarah IA utilise les voix de synthèse qu’iOS rend accessibles. Dans les réglages d’accessibilité de l’iPhone, téléchargez les voix françaises souhaitées, puis choisissez-les dans Voix et parole.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("À propos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func settingsDisplayName(for agent: AgentType) -> String {
    agent.displayName
}

private func settingsTestPhrase(for agent: AgentType) -> String {
    switch agent {
    case .sarah:
        return "Bonjour, je suis Sarah, votre agent pilote."
    case .nathan:
        return "Bonjour, je suis Nathan, spécialiste des réseaux et des automatisations."
    case .esther:
        return "Bonjour, je suis Raphaël, votre agent développeur."
    case .tom:
        return "Bonjour, je suis Tom, votre agent histoire et géopolitique."
    case .yohan:
        return "Shalom, je suis Yohan, votre agent de traduction."
    case .ethel:
        return "Bonjour, je suis Ethel, votre agent créatif."
    }
}

/// Notices affichées dans l'app pour les éléments effectivement distribués avec Sarah IA.
@available(iOS 15.0, *)
private struct LegalNoticesView: View {
    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.07).ignoresSafeArea()

            List {
                Section("Sarah IA") {
                    Text("© 2026 Sarah IA. Tous droits réservés pour le code et l'identité visuelle de l'application, sauf indication contraire dans les notices ci-dessous.")
                        .font(.footnote)
                }

                Section("Assistances de développement") {
                    Text("Sarah IA a été conçue et développée avec l'assistance des outils suivants :")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("• ChatGPT Web")
                        Text("• ChatGPT Cowork")
                        Text("• ChatGPT Business")
                        Text("• Google Gemini")
                        Text("• Google Antigravity")
                    }
                    .font(.footnote)
                    Text("Ces services ont assisté le processus de conception et de développement. Cette mention ne signifie ni partenariat, ni approbation, ni sponsoring de Sarah IA par leurs éditeurs.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section("Whisper Flow — OpenAI Whisper") {
                    Text("Reconnaissance vocale locale : modèle OpenAI Whisper Base multilingue, quantifié Q5_1 au format GGML, exécuté avec whisper.cpp. Inclus dans l’application, sans téléchargement ni API cloud.")
                    Text("OpenAI Whisper : licence MIT, copyright OpenAI. whisper.cpp : licence MIT, copyright Georgi Gerganov et contributeurs.")
                        .font(.footnote)
                    ForEach(["OpenAI-Whisper-MIT", "whisper.cpp-MIT"], id: \.self) { name in
                        if let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "WhisperModels"),
                           let license = try? String(contentsOf: url, encoding: .utf8) {
                            DisclosureGroup(name) {
                                Text(license).font(.caption).textSelection(.enabled)
                            }
                        }
                    }
                    Link("Licence officielle OpenAI Whisper", destination: URL(string: "https://github.com/openai/whisper/blob/main/LICENSE")!)
                    Link("Licence whisper.cpp", destination: URL(string: "https://github.com/ggml-org/whisper.cpp/blob/master/LICENSE")!)
                }

                Section("Sarah Engine — modèles locaux Qwen") {
                    Text("Les packs de conversation Sarah Engine utilisent Qwen2.5 0.5B et 1.5B Instruct GGUF, distribués sous licence Apache 2.0. Les profils iPhone 14 à 17 privilégient le modèle 1.5B.")
                    Text("La licence Apache-2.0 autorise l'utilisation, la modification et la distribution commerciale, sous réserve de conserver la licence et les notices applicables.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Link("Lire la licence Apache-2.0", destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!)
                    Link("Notice officielle Qwen2.5 1.5B", destination: URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF")!)
                }

                Section("Développement agentique — Qwen3-Coder") {
                    Text("Local Agent LLM référence Qwen3-Coder-Next pour le rôle d’architecte et Qwen3-Coder-30B-A3B-Instruct pour le rôle de Code Worker. Les deux modèles sont publiés sous licence Apache-2.0.")
                    Text("Leurs poids ne sont pas distribués dans l’IPA. La version cible utilise uniquement le moteur local.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Link("Qwen3-Coder-Next", destination: URL(string: "https://huggingface.co/Qwen/Qwen3-Coder-Next")!)
                    Link("Qwen3-Coder-30B-A3B-Instruct", destination: URL(string: "https://huggingface.co/Qwen/Qwen3-Coder-30B-A3B-Instruct")!)
                    Link("Licence Apache-2.0", destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!)
                }

                Section("Génération d’images — cible locale") {
                    Text("Sarah prévoit d’utiliser Stable Diffusion 2.1 converti en Core ML, notamment les poids 6-bit palettisés publiés pour les appareils Apple.")
                    Text("Le code de conversion et d’inférence Apple ml-stable-diffusion est distribué sous licence MIT. Les poids Stable Diffusion restent soumis à leur licence OpenRAIL++ et à ses restrictions d’usage.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Link("Apple ml-stable-diffusion", destination: URL(string: "https://github.com/apple/ml-stable-diffusion")!)
                    Link("Poids Core ML Stable Diffusion 2.1", destination: URL(string: "https://huggingface.co/apple/coreml-stable-diffusion-2-1-base-palettized")!)
                }

                Section("Génération vidéo — profils locaux") {
                    Text("Sur les appareils de classe iPhone 14, Sarah étudie MobileI2V 0.27B comme moteur image-vers-vidéo. Le code du projet est publié sous Apache-2.0 ; le checkpoint est traité séparément dans les notices du modèle.")
                    Text("Sous iOS 27, Sarah sélectionne le profil vidéo selon la mémoire disponible. Sur les appareils plus puissants, MOVD reste une cible Core ML ; le dépôt MOVD est publié sous licence MIT et fournit une application iOS de référence.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text("À ce stade, Sarah ne distribue pas encore les poids vidéo dans l’IPA. Avant une vente publique, les poids convertis, jeux de données, modèles amont et notices tierces devront être audités séparément de la licence du code.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Link("Projet MobileI2V", destination: URL(string: "https://github.com/hustvl/MobileI2V")!)
                    Link("Projet MOVD", destination: URL(string: "https://github.com/eai-lab/MOVD")!)
                    Link("Licence Apache-2.0", destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!)
                }

                Section("Génération musicale locale") {
                    Text("Sarah exécute Stable Audio Open Small avec Core ML directement sur l’iPhone. Les quatre modèles convertis (T5, durée, DiT INT8 et VAE) sont téléchargés à la demande afin de garder l’IPA légère.")
                    Text("Les poids Stable Audio Open Small restent soumis à la Stability AI Community License. Pour une distribution commerciale, Sarah doit continuer à respecter cette licence et toute condition applicable au modèle.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Link("Référence Core ML Stable Audio", destination: URL(string: "https://github.com/john-rocky/CoreML-Models/tree/main/sample_apps/StableAudioDemo")!)
                    Link("Licence Stability AI", destination: URL(string: "https://stability.ai/license")!)
                }

                Section("Chansons avec paroles — expérimental") {
                    Text("ACE-Step 1.5 est la cible retenue pour les chansons complètes avec paroles en français ou en anglais. Son dépôt est publié sous licence MIT.")
                    Text("Sarah IA ne distribue ni n’annonce actuellement ce moteur comme fonctionnel sur iPhone : l’intégration restera expérimentale jusqu’à validation d’un runtime iOS/Core AI réellement local.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Link("Projet ACE-Step 1.5", destination: URL(string: "https://github.com/ace-step/ACE-Step-1.5")!)
                }

                if TranslationEngine.shared.isGoogleOfflineAvailable {
                    Section("Google ML Kit · traduction sur l’appareil") {
                        Text("Google ML Kit traite la traduction sur l’iPhone avec des packs de langues téléchargeables. L’indication « Traduit par Google » accompagne les résultats de ce moteur.")
                            .font(.footnote)
                        if let url = URL(string: "https://developers.google.com/ml-kit/language/translation/translation-terms") {
                            Link("Conditions et attribution de la traduction ML Kit", destination: url)
                        }
                    }
                }

                Section("Composants Apple") {
                    Text("Sarah IA utilise les frameworks système Apple, notamment SwiftUI, UIKit, Foundation, AVFoundation, Speech, Vision, WebKit et Core ML. Ces composants sont fournis avec iOS et soumis aux conditions Apple applicables.")
                        .font(.footnote)
                }

                Section("Information importante") {
                    Text("Cette page recense les composants distribués avec la version actuelle de Sarah IA. Toute bibliothèque, police, image, musique ou modèle ajouté avant publication doit être ajouté ici avec sa licence et ses notices.")
                        .font(.footnote)
                }
            }
            .hideScrollContentBackground()
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Compatibility Extension
@available(iOS 13.0, *)
extension View {
    @ViewBuilder
    func hideScrollContentBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

// Les applications tierces ne peuvent pas modifier la page de réglages
// système des AirPods. On se base uniquement sur la route AUDIO déjà exposée
// par iOS, sans prétendre lire le capteur de présence dans l'oreille.
@available(iOS 15.0, *)
public enum AirPodsTranslationSupport {
    public static var connectedName: String? {
        let route = AVAudioSession.sharedInstance().currentRoute
        let ports = route.outputs + route.inputs
        return ports.first(where: {
            $0.portName.localizedCaseInsensitiveContains("AirPods")
        })?.portName
    }
}

@available(iOS 15.0, *)
struct AirPodsTranslationSettingsView: View {
    @AppStorage("sarah.airpods.offerTranslation") private var offerTranslation = false
    @AppStorage("sarah.airpods.heardLanguage") private var heardLanguage = "he"
    @State private var connectedName: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Form {
                Section(header: Text("AirPods · Sarah")) {
                    HStack {
                        Label("Sortie audio", systemImage: "airpodspro")
                        Spacer()
                        Text(connectedName ?? "Non détectés")
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Toggle("Proposer la traduction à la connexion", isOn: $offerTranslation)
                    Text("Quand des AirPods sont détectés pendant que Sarah est ouverte, l'application te demande avant de commencer à écouter.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Section(header: Text("Traduction entendue")) {
                    Picker("Langue à reconnaître", selection: $heardLanguage) {
                        Text("Hébreu").tag("he")
                        Text("Anglais").tag("en")
                    }
                    HStack {
                        Text("Langue prononcée")
                        Spacer()
                        Text("Français 🇫🇷")
                            .foregroundColor(.secondary)
                    }
                    Button("Préparer la traduction hors ligne") {
                        TranslationEngine.shared.prepareOfflinePacks(for: [heardLanguage, "fr"])
                    }
                }
                Section {
                    Text("Sarah ne peut ni ajouter un réglage au menu Bluetooth d'Apple, ni se lancer seule lorsque tu mets tes AirPods. La traduction démarre dans Sarah avec ton accord et la permission du microphone.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text("La reconnaissance suit la langue choisie. La détection universelle automatique des langues n'est pas encore disponible dans ce mode.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .background(Color.black)
        }
        .navigationTitle("AirPods et traduction")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { connectedName = AirPodsTranslationSupport.connectedName }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            DispatchQueue.main.async {
                connectedName = AirPodsTranslationSupport.connectedName
            }
        }
    }
}


private struct SarahIsraelAlertSettingsView: View {
    @AppStorage("sarahIsraelAlertsEnabled") private var enabled = false
    @State private var status = ""
    @ObservedObject private var relay = SarahPushRelayClient.shared
    @State private var relayURL = SarahPushRelayClient.shared.serverURL
    @State private var relaySecret = ""
    @AppStorage("yoanSelectedZone") private var zone = ""
    @State private var testStatus = ""
    var body: some View {
        Form {
            Section("Alertes complémentaires") {
                Toggle("Recevoir les informations Israël", isOn: $enabled)
                    .onChange(of: enabled) { on in
                        if on {
                            NotificationService.shared.requestPermission()
                            RedAlertService.shared.startMonitoring()
                        } else { RedAlertService.shared.stopMonitoring() }
                        relay.refreshRegistrationIfConfigured()
                    }
                Text(relay.registered ? "Relais inscrit. La réception réelle dépend du serveur, de la source et d’iOS." : "Surveillance pendant l’utilisation uniquement, tant que le relais distant n’est pas inscrit.")
                    .font(.footnote)
                Button("Vérifier le flux") {
                    status = "Vérification…"
                    RedAlertService.shared.getSecurityStatusSummary { status = $0 }
                }
                if !status.isEmpty { Text(status).font(.footnote) }
            }
            Section(YoanWords.pick("Test sécurité intérieure Israël", "Israel safety test", "בדיקת התרעות פיקוד העורף")) {
                Button(YoanWords.pick("Test sécurité intérieure Israël", "Test Israel safety notification", "בדיקת התרעות פיקוד העורף")) {
                    YoanAlertPresenter.scheduleTest { testStatus = $0 }
                }
                Button(YoanWords.pick("Annuler le test local", "Cancel local test", "בטל בדיקה מקומית")) {
                    YoanAlertPresenter.cancelLocalTest()
                    testStatus = YoanWords.pick("Test local annulé.", "Local test cancelled.", "הבדיקה המקומית בוטלה.")
                }
                if relay.registered {
                    Button(YoanWords.pick("Tester le push distant (60 s)", "Test remote push (60 s)", "בדיקת התראת שרת (60 שניות)")) {
                        relay.scheduleRemoteAlertTest { testStatus = $0 }
                    }
                }
                Text(YoanWords.pick("Simulation uniquement. Verrouille ton téléphone après avoir lancé le test. Touche la notification pour voir les écrans de Yoan.", "Simulation only. Lock your phone after starting the test. Tap the notification to see Yoan's screens.", "תרגיל בלבד. נעלו את הטלפון לאחר הפעלת הבדיקה. לחצו על ההתראה לצפייה במסכים.")).font(.footnote)
                if !testStatus.isEmpty { Text(testStatus).font(.footnote) }
            }
            Section(YoanWords.pick("Ma zone d’alerte", "My alert zone", "אזור ההתרעה שלי")) {
                TextField("Nom officiel de la zone (ex. נתניה)", text: $zone)
                    .autocorrectionDisabled()
                Text("Nom exact de la zone du Pikoud HaOref. Toutes les villes restent suivies. La localisation automatique n’est pas encore validée.").font(.footnote)
            }
            Section("Notifications push · configuration unique") {
                TextField("https://ton-relais.example", text: $relayURL)
                    .textInputAutocapitalization(.never).disableAutocorrection(true).keyboardType(.URL)
                SecureField("Clé d’inscription du relais", text: $relaySecret)
                Button("Connecter le relais") {
                    relay.configure(url: relayURL, secret: relaySecret)
                    relaySecret = ""
                }
                Text(relay.status).font(.footnote)
                Text("Nécessite un serveur personnel configuré et une application signée avec la capacité Push Notifications. Ne partage jamais la clé APNs.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Sans relais testé, le test local ne prouve pas la réception d’une alerte réelle quand l’app est fermée.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Sécurité") {
                Text("Sarah n’est pas un système officiel d’alerte. Les informations peuvent être retardées ou manquantes. Pour ta sécurité, utilise les alertes officielles et suis les instructions du Pikoud HaOref.")
                    .font(.footnote)
                Link("Site officiel du Pikoud HaOref", destination: URL(string: "https://www.oref.org.il/")!)
            }
        }
        .navigationTitle("Informations Israël")
    }
}


// Pairing is enabled; native conversation transfer fails closed until its
// transactional storage adapter has been implemented and verified.
private struct LAMPendingSyncAdapter: SarayaSyncAdapter {
    func exportPayload() async throws -> SyncPayload { throw SarayaBridgeError.server("Synchronisation des conversations indisponible dans cette version de test.") }
    func createBackup() async throws { throw SarayaBridgeError.server("Synchronisation non activée.") }
    func mergePayload(_ payload: SyncPayload) async throws -> MergeReport { throw SarayaBridgeError.server("Synchronisation non activée.") }
}

@available(iOS 16.0, *)
@MainActor
private struct LAMDesktopPairingScreen: View {
    @StateObject private var model = SarayaConnectionModel(adapter: LAMPendingSyncAdapter())
    var body: some View {
        SarayaConnectionSettingsView(model: model, openScannerOnArrival: true)
            .tint(.blue)
            .onDisappear { model.stop() }
    }
}

@available(iOS 15.0, *)
private struct LAMOptionalAccessibilityID: ViewModifier {
    let identifier: String?
    @ViewBuilder func body(content: Content) -> some View {
        if let identifier { content.accessibilityIdentifier(identifier) }
        else { content }
    }
}

@available(iOS 15.0, *)
struct LAMLanguageSettingsView: View {
    @AppStorage(LAMAppLanguage.storageKey) private var selection = LAMAppLanguage.system.rawValue

    var body: some View {
        List {
            Section {
                ForEach(LAMAppLanguage.allCases, id: \.rawValue) { language in
                    Button { selection = language.rawValue } label: {
                        HStack {
                            if language == .system { Text("Langue de l’iPhone") }
                            else { Text(verbatim: language.languageName) }
                            Spacer()
                            if selection == language.rawValue {
                                Image(systemName: "checkmark").accessibilityHidden(true)
                            }
                        }
                    }
                    .accessibilityAddTraits(selection == language.rawValue ? .isSelected : [])
                    .accessibilityIdentifier("lam.settings.language." + language.rawValue)
                }
            } footer: {
                Text("La langue de l’interface est indépendante de la dictée et de Translate Live.")
            }
        }
        .navigationTitle("Langue")
    }
}

private struct PianoBluetoothPicker: View {
    @State private var showsBluetooth = false
    @State private var importing = false
    @State private var preview: LAMPianoScore.Selection?
    @State private var selected = LAMPianoScore.saved
    @State private var importError: String?

    var body: some View {
        List {
            Section("Piano Live") {
                Button("Choisir un clavier Bluetooth MIDI") { showsBluetooth = true }
                Text("Allume le mode Bluetooth MIDI de ton clavier, connecte-le ici, puis ouvre Piano Live sur ta montre.")
                    .foregroundStyle(.secondary)
                Text("Les notes restent sur tes appareils. Le microphone ne s’active pas.")
                    .foregroundStyle(.secondary)
            }
            Section("Partition de l’exercice") {
                Text(selected?.title ?? "Exercice Do, Ré, Mi")
                Button("Importer une partition MusicXML") { importing = true }
                    .accessibilityIdentifier("lam.piano.musicxml.import")
                if selected != nil {
                    Button("Revenir à Do, Ré, Mi") {
                        LAMPianoScore.save(nil)
                        selected = nil
                    }
                }
                Text("Une mélodie à la fois. Seules les hauteurs sont vérifiées : ni rythme, ni accords. Photos, PDF et fichiers .mxl non pris en charge.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Clavier MIDI")
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "musicxml") ?? .xml, .xml]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard ["musicxml", "xml"].contains(url.pathExtension.lowercased()) else { throw LAMPianoScore.Invalid.format }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= LAMPianoScore.maxBytes else { throw LAMPianoScore.Invalid.limits }
                preview = try LAMPianoScore.parse(Data(contentsOf: url, options: .mappedIfSafe),
                                                    title: url.deletingPathExtension().lastPathComponent)
            } catch {
                if (error as? CocoaError)?.code == .userCancelled { return }
                importError = error.localizedDescription
            }
        }
        .alert("Partition MusicXML", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") { importError = nil }
        } message: { Text(importError ?? "") }
        .confirmationDialog("Utiliser cette partition ?", isPresented: Binding(
            get: { preview != nil }, set: { if !$0 { preview = nil } }
        ), titleVisibility: .visible, presenting: preview) { score in
            Button("Utiliser sur la montre") {
                LAMPianoScore.save(score)
                selected = score
                preview = nil
            }
            Button("Annuler", role: .cancel) { preview = nil }
        } message: { score in
            Text(scorePreviewText(score))
        }
        .sheet(isPresented: $showsBluetooth) {
            NavigationView {
                PianoSystemBluetoothController()
                    .navigationTitle("Claviers Bluetooth MIDI")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Terminé") { showsBluetooth = false }
                        }
                    }
            }
            .navigationViewStyle(.stack)
        }
    }

    private func scorePreviewText(_ score: LAMPianoScore.Selection) -> String {
        let header = "\(score.title) · \(score.pitches.count) notes"
        let pitches: [String] = score.pitches.prefix(10).map { pitchName($0) }
        let notes = pitches.joined(separator: " · ")
        return [header, notes, "La partition sera chargée au prochain démarrage de Piano Live."].joined(separator: "\n")
    }

    private func pitchName(_ note: Int) -> String {
        let names = ["Do", "Do♯", "Ré", "Ré♯", "Mi", "Fa", "Fa♯", "Sol", "Sol♯", "La", "La♯", "Si"]
        return names[note % 12] + String(note / 12 - 1)
    }
}

private struct PianoSystemBluetoothController: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CABTMIDICentralViewController {
        CABTMIDICentralViewController()
    }

    func updateUIViewController(_ controller: CABTMIDICentralViewController, context: Context) {}
}

