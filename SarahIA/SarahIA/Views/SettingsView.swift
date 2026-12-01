import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import MessageUI
import MediaPlayer

/// Vue Réglages de Sarah AI Multi-Agents : moteurs locaux, voix et runtime de code agentique optionnel :
/// - Section Mode : Bouton et sélecteur interactif des Modes (Sarah, Nathan, Esther, Tom, Yohan, Ethel)
/// - Section Connexions : Instagram, TikTok, YouTube, Twitter/X, GitHub, Google
/// - Écosystème des 6 Agents & Voix Siri dédiées
/// - Contrôles de vitesse, tonalité et détection vocale VAD
@available(iOS 15.0, *)
public struct SettingsView: View {
    @Environment(\.presentationMode) var presentationMode
    @ObservedObject var viewModel: ChatViewModel
    
    @State private var speechRate: Double = 0.52
    @State private var speechPitch: Double = 1.05
    @State private var vadSensitivity: Double = 0.65
    
    // Connexions Réseaux Sociaux
    @State private var isInstagramConnected: Bool = false
    @State private var isTikTokConnected: Bool = false
    @State private var isYouTubeConnected: Bool = false
    @State private var isTwitterConnected: Bool = false
    @State private var isGitHubConnected: Bool = false
    @State private var isGoogleConnected: Bool = false
    
    public init(viewModel: ChatViewModel) {
        self.viewModel = viewModel
    }

    /// Accueil des réglages : sombre, compact et cohérent avec le menu latéral.
    public var body: some View {
        NavigationView {
            ZStack {
                Color.black
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        engineHeader

                        Text("RÉGLAGES")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color.white.opacity(0.42))
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            settingsLink(
                                destination: AgentsSettingsView(viewModel: viewModel),
                                icon: "person.2.fill",
                                tint: .sarahIndigo,
                                title: "Agents",
                                detail: "Les assistants et leurs rôles"
                            )

                            settingsDivider

                            settingsLink(
                                destination: ConnectionsSettingsView(),
                                icon: "link",
                                tint: .sarahCyan,
                                title: "Connexions",
                                detail: "Services disponibles et leur état"
                            )

                            settingsDivider

                            settingsLink(
                                destination: VoiceAndSpeechSettingsView(
                                    viewModel: viewModel,
                                    speechRate: $speechRate,
                                    speechPitch: $speechPitch,
                                    vadSensitivity: $vadSensitivity
                                ),
                                icon: "waveform",
                                tint: .purple,
                                title: "Voix et parole",
                                detail: "Voix, vitesse et microphone"
                            )

                            settingsDivider

                            settingsLink(
                                destination: AirPodsTranslationSettingsView(),
                                icon: "airpodspro",
                                tint: .cyan,
                                title: "Écouteurs et traduction",
                                detail: "AirPods, français et hébreu"
                            )

                            settingsDivider

                            settingsLink(
                                destination: SarahEngineSettingsView(viewModel: viewModel),
                                icon: "sparkles",
                                tint: .pink,
                                title: "Sarah Engine",
                                detail: "Activation et mode vocal"
                            )

                            settingsDivider

                            settingsLink(
                                destination: SarahIsraelAlertSettingsView(),
                                icon: "bell.badge",
                                tint: .orange,
                                title: "Sécurité intérieure · Israël",
                                detail: "Flux Pikoud HaOref, notifications complémentaires"
                            )

                            settingsDivider

                            settingsLink(
                                destination: SarahConnectionsView(),
                                icon: "point.3.connected.trianglepath.dotted",
                                tint: .cyan,
                                title: "Connexions MCP",
                                detail: "Mail, messages, musique et outils externes"
                            )

                            settingsDivider

                            settingsLink(
                                destination: LocalGenerationSettingsView(),
                                icon: "wand.and.stars",
                                tint: .purple,
                                title: "Création locale",
                                detail: "Images et vidéo adaptées à l’iPhone"
                            )

                            settingsDivider

                            settingsLink(
                                destination: DataAndConversationsSettingsView(
                                    viewModel: viewModel,
                                    onStartNewChat: startNewChatAndDismiss
                                ),
                                icon: "bubble.left.and.bubble.right.fill",
                                tint: .orange,
                                title: "Données et discussions",
                                detail: "Historique et nouvelle conversation"
                            )

                            settingsDivider

                            settingsLink(
                                destination: AboutSettingsView(),
                                icon: "info.circle.fill",
                                tint: .gray,
                                title: "À propos",
                                detail: "Version, licences et notices"
                            )
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color.white.opacity(0.085))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(Color.white.opacity(0.06), lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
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
        .preferredColorScheme(.dark)
        .onAppear(perform: loadVoiceSettings)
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
                    .foregroundColor(.white)

                Text("Agents, voix et modèles locaux")
                    .font(.system(size: 14))
                    .foregroundColor(Color.white.opacity(0.52))
            }

            Spacer(minLength: 8)

            Text(HardwareDetector.detectTier() == .highEnd ? "Optimisé" : "Adapté")
                .font(.caption.weight(.semibold))
                .foregroundColor(.green)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.085))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private var settingsDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.065))
            .frame(height: 1)
            .padding(.leading, 62)
    }

    private func settingsLink<Destination: View>(
        destination: Destination,
        icon: String,
        tint: Color,
        title: String,
        detail: String
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(tint.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .regular))
                        .foregroundColor(.white)

                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundColor(Color.white.opacity(0.46))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.30))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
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
private struct ConnectionsSettingsView: View {
    private struct Connection: Identifiable {
        let id: String
        let icon: String
        let tint: Color
        let title: String
        let detail: String
        let signInURL: URL
    }

    private let connections: [Connection] = [
        Connection(
            id: "instagram",
            icon: "camera.fill",
            tint: Color(red: 0.85, green: 0.15, blue: 0.55),
            title: "Instagram",
            detail: "Photos et publications",
            signInURL: URL(string: "https://www.instagram.com/accounts/login/")!
        ),
        Connection(
            id: "tiktok",
            icon: "music.note",
            tint: Color(red: 0.95, green: 0.15, blue: 0.35),
            title: "TikTok",
            detail: "Vidéos et publications",
            signInURL: URL(string: "https://www.tiktok.com/login")!
        ),
        Connection(
            id: "youtube",
            icon: "play.rectangle.fill",
            tint: .red,
            title: "YouTube",
            detail: "Chaîne et vidéos",
            signInURL: URL(string: "https://youtube.com")!
        ),
        Connection(
            id: "x",
            icon: "xmark.circle.fill",
            tint: .secondary,
            title: "Twitter / X",
            detail: "Publications et interactions",
            signInURL: URL(string: "https://twitter.com/login")!
        ),
        Connection(
            id: "github",
            icon: "chevron.left.forwardslash.chevron.right",
            tint: .secondary,
            title: "GitHub",
            detail: "Dépôts et code",
            signInURL: URL(string: "https://github.com/login")!
        ),
        Connection(
            id: "google",
            icon: "g.circle.fill",
            tint: Color(red: 0.98, green: 0.45, blue: 0.15),
            title: "Google / Firebase",
            detail: "Services et synchronisation",
            signInURL: URL(string: "https://accounts.google.com")!
        )
    ]

    var body: some View {
        List {
            Section {
                Text("Aucun service n’est actuellement authentifié dans Sarah IA. Ouvrir un service affiche sa page de connexion sans le marquer comme connecté dans l’application.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section("Services") {
                ForEach(connections) { connection in
                    Button {
                        HapticService.shared.buttonTap()
                        UIApplication.shared.open(connection.signInURL)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: connection.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(connection.tint)
                                .frame(width: 34, height: 34)
                                .background(connection.tint.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.title)
                                    .foregroundColor(.primary)
                                Text(connection.detail)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Non configuré")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.sarahCyan)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityHint("Ouvre la page de connexion de \(connection.title)")
                }
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("Connexions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@available(iOS 15.0, *)
private struct VoiceAndSpeechSettingsView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Binding var speechRate: Double
    @Binding var speechPitch: Double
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

            Section("Parole") {
                settingSlider(
                    title: "Vitesse de parole",
                    value: String(format: "%.2fx", speechRate * 2.0),
                    binding: $speechRate,
                    range: 0.35...0.65,
                    step: 0.01
                )

                settingSlider(
                    title: "Hauteur de la voix",
                    value: String(format: "%.2f", speechPitch),
                    binding: $speechPitch,
                    range: 0.80...1.20,
                    step: 0.01
                )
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

@available(iOS 15.0, *)
private struct LocalGenerationSettingsView: View {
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
            Color.black.ignoresSafeArea()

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
                            .foregroundColor(.white)

                        Text("Sarah choisit le profil selon la RAM et la version d’iOS. Un futur iPhone plus puissant basculera automatiquement vers un profil plus lourd sans modifier l’interface.")
                            .font(.footnote)
                            .foregroundColor(Color.white.opacity(0.54))

                        Text(String(format: "RAM détectée : %.1f Go • iOS %d", SarahGenerativeModelCatalog.physicalRAMGB, SarahGenerativeModelCatalog.iosMajor))
                            .font(.caption.monospaced())
                            .foregroundColor(Color.white.opacity(0.38))
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.white.opacity(0.075))
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $allowCloudGeneration) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Fallback réseau")
                                    .font(.headline)
                                    .foregroundColor(.white)

                                Text("Utiliser un service distant seulement si le modèle local est indisponible.")
                                    .font(.footnote)
                                    .foregroundColor(Color.white.opacity(0.54))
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
                            .fill(Color.white.opacity(0.075))
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Règle de confidentialité", systemImage: "checkmark.shield.fill")
                            .font(.headline)
                            .foregroundColor(.green)

                        Text("Sarah n’affiche « local » que si les poids et l’inférence s’exécutent réellement sur l’iPhone. Un service distant doit être annoncé comme tel et reste désactivé par défaut pour les fonctions génératives.")
                            .font(.footnote)
                            .foregroundColor(Color.white.opacity(0.54))
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.white.opacity(0.075))
                    )
                }
                .padding(18)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("Création locale")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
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
                        .foregroundColor(Color.white.opacity(0.46))

                    Text(musicProfile.displayName)
                        .font(.headline)
                        .foregroundColor(.white)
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
                .foregroundColor(Color.white.opacity(0.54))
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
                        musicStatus.contains("prêt") ? .green : Color.white.opacity(0.48)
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
                .fill(Color.white.opacity(0.085))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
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
                        .foregroundColor(Color.white.opacity(0.46))

                    Text(vocalSongProfile.displayName)
                        .font(.headline)
                        .foregroundColor(.white)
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
                .foregroundColor(Color.white.opacity(0.54))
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
                .fill(Color.white.opacity(0.085))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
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
                        .foregroundColor(Color.white.opacity(0.46))

                    Text(profile.displayName)
                        .font(.headline)
                        .foregroundColor(.white)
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
                .foregroundColor(Color.white.opacity(0.54))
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
                .fill(Color.white.opacity(0.085))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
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
                .foregroundColor(Color.white.opacity(0.48))
        }
    }

    private func capsule(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(Color.white.opacity(0.72))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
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

            Text("Hébreu ⇄ français, gratuit, avec ou sans Internet. La voix utilise le Whisper déjà intégré à Sarah ; la traduction utilise le pack hors ligne de Google Traduction.")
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
    @StateObject private var engineInstaller = SarahEnginePackInstaller.shared
    @State private var showInstaller = false
    @AppStorage("sarahCodingEndpoint") private var codingEndpoint: String = ""

    private let imageProfile = SarahGenerativeModelCatalog.imageProfile()
    private let videoProfile = SarahGenerativeModelCatalog.videoProfile()
    private let musicProfile = SarahGenerativeModelCatalog.musicProfile()
    private let vocalSongProfile = SarahGenerativeModelCatalog.vocalSongProfile()
    private let codingArchitect = SarahCodingModelCatalog.architect
    private let codingImplementer = SarahCodingModelCatalog.implementer

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    Button {
                        showInstaller = true
                    } label: {
                        Label(engineInstaller.isInstalled ? "Sarah Engine installé" : "Installer le modèle", systemImage: "arrow.down.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                    .sheet(isPresented: $showInstaller) { SarahEngineInstallerView(engine: engineInstaller) }

                    engineCard(
                        icon: "cpu.fill",
                        tint: .cyan,
                        title: "Moteur texte",
                        value: HardwareDetector.recommendModel(),
                        detail: String(
                            format: "%.1f Go de RAM détectés",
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

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Runtime de code agentique", systemImage: "network")
                            .font(.headline)
                            .foregroundColor(.white)

                        TextField("https://serveur-local:8000", text: $codingEndpoint)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                            .padding(12)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Text(codingEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "Aucun serveur configuré : Raphaël utilise son générateur local de secours. Ajoute un endpoint OpenAI-compatible pour activer l’Architecte puis le Code Worker."
                             : "Endpoint configuré. Raphaël tentera d’abord les deux modèles de code puis reviendra au moteur local si le serveur est indisponible.")
                            .font(.footnote)
                            .foregroundColor(Color.white.opacity(0.54))

                        Text("Aucune clé API n’est enregistrée ici. Ce réglage est prévu d’abord pour un serveur local ou auto-hébergé que tu contrôles.")
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.38))
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.white.opacity(0.075))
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
                        viewModel.isShowingVoiceOrbModal = true
                    } label: {
                        HStack {
                            Image(systemName: "waveform.circle.fill")
                            Text("Tester le mode vocal")
                                .fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Color.white.opacity(0.36))
                        }
                        .foregroundColor(.white)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.white.opacity(0.085))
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
        .preferredColorScheme(.dark)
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
                    .foregroundColor(Color.white.opacity(0.48))

                Text(value)
                    .font(.headline)
                    .foregroundColor(.white)

                Text(detail)
                    .font(.footnote)
                    .foregroundColor(Color.white.opacity(0.52))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.075))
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
private struct AboutSettingsView: View {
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
                Text("Sarah IA utilise les voix Apple disponibles sur cet iPhone. Pour bénéficier de la voix choisie, ouvrez Réglages iPhone > Siri > Voix, choisissez la variation voulue, puis laissez le téléchargement se terminer avant de revenir dans Sarah IA.")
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

                Section("Vision locale — Google EfficientNet-Lite0") {
                    Text("Classificateur d’images INT8, 224 × 224, exécuté localement avec MediaPipe. Modèle original publié sous Apache 2.0. Les résultats restent des hypothèses et dépendent des catégories apprises.")
                    Link("Modèle original et licence", destination: URL(string: "https://www.kaggle.com/models/tensorflow/efficientnet/tfLite/lite0-int8/1")!)
                    Link("Licence MediaPipe", destination: URL(string: "https://github.com/google-ai-edge/mediapipe/blob/master/LICENSE")!)
                    if let url = Bundle.main.url(forResource: "Apache-2.0", withExtension: "txt", subdirectory: "VisionModels"),
                       let license = try? String(contentsOf: url, encoding: .utf8) {
                        DisclosureGroup("Apache 2.0") { Text(license).font(.caption).textSelection(.enabled) }
                    }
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
                    Text("Sarah IA référence Qwen3-Coder-Next pour le rôle d’architecte et Qwen3-Coder-30B-A3B-Instruct pour le rôle de Code Worker. Les deux modèles sont publiés sous licence Apache-2.0.")
                    Text("Leurs poids ne sont pas distribués dans l’IPA. L’application sait appeler un endpoint OpenAI-compatible configuré par l’utilisateur ; sans endpoint, Raphaël utilise le moteur local de secours et l’indique explicitement.")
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
private struct AirPodsTranslationSettingsView: View {
    @AppStorage("sarah.airpods.offerTranslation") private var offerTranslation = false
    @AppStorage("sarah.airpods.heardLanguage") private var heardLanguage = "he"
    @State private var connectedName: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Form {
                Section(header: Text("Apple Watch · Translate Live")) {
                    Label("Notification urgente", systemImage: "bell.badge")
                    Text("Quand la montre demande Translate Live et que l’iPhone n’est pas actif, Sarah demande une notification urgente. Autorisez les notifications urgentes pour Local Agent LLM dans les réglages iOS et dans vos modes de concentration. iOS garde le contrôle de la réception.")
                        .font(.footnote).foregroundColor(.secondary)
                    Button("Ouvrir les réglages iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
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


// Location is requested only after an explicit user action. A city suggestion is
// never silently equated with an official shelter/alert zone.
private final class YoanZoneLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    @Published var status = ""
    @Published var suggestedCity: String?
    private var requested = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }
    func request() {
        requested = true
        suggestedCity = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .restricted, .denied:
            requested = false
            status = "Localisation refusée. Vous pouvez choisir votre zone manuellement."
        @unknown default:
            requested = false
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard requested else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .restricted, .denied:
            requested = false
            status = "Localisation refusée. Sélection manuelle disponible."
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requested, let location = locations.last else { return }
        requested = false
        geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "he_IL")) { [weak self] marks, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let mark = marks?.first, error == nil, mark.isoCountryCode == "IL",
                      let city = mark.locality, !city.isEmpty else {
                    self.status = "Zone israélienne non identifiée. Vérifiez la zone officielle manuellement."
                    return
                }
                self.suggestedCity = city
                self.status = "Ville suggérée : " + city + ". Vérifiez le nom exact de votre zone Pikud Haoref."
            }
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requested = false
        status = "Position indisponible. Vous pouvez choisir votre zone manuellement."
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
    @StateObject private var zoneLocation = YoanZoneLocation()
    @State private var showAlertConsent = false
    @State private var alertPermissionStatus = ""
    var body: some View {
        Form {
            Section("Alertes complémentaires") {
                Toggle("Recevoir les informations Israël", isOn: $enabled)
                    .onChange(of: enabled) { on in
                        if on {
                            showAlertConsent = true
                            RedAlertService.shared.startMonitoring()
                        } else { RedAlertService.shared.stopMonitoring() }
                        relay.refreshRegistrationIfConfigured()
                    }
                Text(relay.registered ? "Relais inscrit. La réception réelle dépend du serveur, de la source et d’iOS." : "Surveillance pendant l’utilisation uniquement, tant que le relais distant n’est pas inscrit.")
                    .font(.footnote)
                Button("Autoriser les notifications de sécurité") {
                    showAlertConsent = true
                }
                if !alertPermissionStatus.isEmpty {
                    Text(alertPermissionStatus).font(.footnote)
                }
                Text("Pour garder l’alerte visible plus longtemps, choisissez le style de bannière Persistant dans Réglages iOS > Notifications > Local Agent. Maintenez la notification pour afficher ses actions, puis touchez Afficher l’alerte.").font(.footnote)
                Button("Ouvrir les réglages iOS") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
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
                Button("Utiliser ma localisation") { zoneLocation.request() }
                Button("Modifier l’autorisation de localisation iOS") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                if !zoneLocation.status.isEmpty { Text(zoneLocation.status).font(.footnote) }
                if let city = zoneLocation.suggestedCity {
                    Button("Utiliser cette ville comme point de départ") { zone = city }
                }
                TextField("Nom officiel de la zone (ex. נתניה)", text: $zone)
                    .autocorrectionDisabled()
                Button("Enregistrer la zone choisie") {
                    relay.refreshRegistrationIfConfigured()
                }
                Text("Nom exact de la zone du Pikoud HaOref. Toutes les villes restent suivies. La localisation propose une ville ; vérifiez toujours la zone officielle exacte. Aucun suivi permanent n’est activé.").font(.footnote)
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
            }
            Section("Sécurité") {
                Text("Sarah n’est pas un système officiel d’alerte. Les informations peuvent être retardées ou manquantes. Pour ta sécurité, utilise les alertes officielles et suis les instructions du Pikoud HaOref.")
                    .font(.footnote)
                Link("Site officiel du Pikoud HaOref", destination: URL(string: "https://www.oref.org.il/")!)
            }
        }
        .navigationTitle("Sécurité intérieure Israël")
        .alert("Activer les notifications de sécurité ?", isPresented: $showAlertConsent) {
            Button("Continuer") {
                YoanNotificationAuthorization.request { message in
                    alertPermissionStatus = message
                    relay.refreshRegistrationIfConfigured()
                }
            }
            Button("Plus tard", role: .cancel) {}
        } message: {
            Text("Yoan peut afficher un écran d’alerte lorsque Local Agent est ouvert. Sur l’écran verrouillé ou dans une autre application, iOS présente une notification. Si Apple autorise les alertes critiques et que vous les acceptez, les alertes urgentes éligibles peuvent émettre un son même en mode silencieux. Yoan est complémentaire aux alertes officielles.")
        }
    }
}


// MARK: - Connections: explicit, user-approved tool calls.
// The phone is a client of an existing trusted MCP server, not a background daemon.
// This initial transport supports MCP 2025-11-25 Streamable HTTP with finite responses.
private final class SarahMCPNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
@MainActor final class SarahMCPClient: ObservableObject {
    static let shared = SarahMCPClient()
    @Published private(set) var trashedIDs: Set<String> = []
    @Published private(set) var connectionID = UUID()
    struct Tool: Identifiable {
        let id: String
        let description: String
        let schema: String
    }
    @Published private(set) var tools: [Tool] = []
    @Published private(set) var result = ""
    struct MailItem: Identifiable {
        let id: String
        let subject: String
        let sender: String
        let date: String
        let preview: String
        let body: String
    }
    @Published private(set) var mailItems: [MailItem] = []
    @Published private(set) var openedMail: MailItem?
    @Published private(set) var nextMailPage: String?
    @Published private(set) var links: [URL] = []
    @Published private(set) var busy = false
    @Published private(set) var connected = false
    @Published private(set) var status = "Non connecté"
    private var endpoint: URL?
    private var bearer = ""
    private var sessionID: String?
    private var version = "2025-11-25"
    private var epoch = UUID()
    private lazy var network = URLSession(configuration: .ephemeral, delegate: SarahMCPNoRedirect(), delegateQueue: nil)
    private func failure(_ text: String) -> NSError {
        NSError(domain: "SarahMCP", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
    func disconnect() {
        epoch = UUID()
        connectionID = UUID()
        trashedIDs = []
        endpoint = nil
        bearer = ""
        sessionID = nil
        tools = []
        result = ""
        links = []
        mailItems = []
        openedMail = nil
        nextMailPage = nil
        connected = false
        busy = false
        status = "Non connecté"
        network.invalidateAndCancel()
        network = URLSession(configuration: .ephemeral, delegate: SarahMCPNoRedirect(), delegateQueue: nil)
    }
    private func rpc(_ method: String, params: [String: Any], notification: Bool = false) async throws -> [String: Any] {
        guard let endpoint else { throw failure("Aucun serveur.") }
        let current = epoch
        let id = UUID().uuidString
        var actualParams = params
        if isGmail && (method == "tools/list" || method == "tools/call") {
            actualParams["_meta"] = [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientInfo": ["name": "Local Agent LLM", "version": "1.0"],
                "io.modelcontextprotocol/clientCapabilities": ["elicitation": ["form": [String: Any]()]]
            ]
        }
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": actualParams]
        if !notification { body["id"] = id }
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if isGmail {
            request.setValue("2026-07-28", forHTTPHeaderField: "MCP-Protocol-Version")
            request.setValue(Locale.preferredLanguages.first ?? "fr-FR", forHTTPHeaderField: "Accept-Language")
        } else if method != "initialize" { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if !bearer.isEmpty { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await network.data(for: request)
        guard current == epoch else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw failure("Connexion refusée ou erreur HTTP. Vérifiez le serveur et son autorisation.")
        }
        guard data.count <= 2_000_000 else { throw failure("Réponse trop volumineuse.") }
        if let newSession = http.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = newSession }
        if notification { return [:] }
        var candidates: [[String: Any]] = []
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { candidates.append(object) }
        else if let stream = String(data: data, encoding: .utf8) {
            for event in stream.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
                let payload = event.components(separatedBy: "\n").filter { $0.hasPrefix("data:") }
                    .map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                if let bytes = payload.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] { candidates.append(object) }
            }
        }
        guard let message = candidates.first(where: { $0["id"] as? String == id }) else {
            throw failure("Réponse MCP non reconnue. Un flux permanent n’est pas encore pris en charge.")
        }
        if let error = message["error"] as? [String: Any] { throw failure(String((error["message"] as? String ?? "Erreur MCP").prefix(300))) }
        guard let result = message["result"] as? [String: Any] else { throw failure("Résultat MCP absent.") }
        return result
    }
    func connect(address: String, token: String) async {
        guard !busy else { return }
        disconnect()
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, url.fragment == nil, url.query == nil else {
            status = "Saisissez une adresse HTTPS MCP de confiance, sans identifiant dans l’URL."
            return
        }
        endpoint = url
        bearer = token.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        let current = epoch
        defer { if current == epoch { busy = false } }
        do {
            if isGmail {
                _ = try await rpc("server/discover", params: [:])
            } else {
            let initResult = try await rpc("initialize", params: [
                "protocolVersion": "2025-11-25", "capabilities": [:],
                "clientInfo": ["name": "Local Agent LLM", "version": "1.0"]
            ])
            guard let accepted = initResult["protocolVersion"] as? String, ["2025-11-25", "2025-06-18", "2025-03-26"].contains(accepted) else {
                throw failure("Version MCP non prise en charge par ce client.")
            }
            version = accepted
            _ = try await rpc("notifications/initialized", params: [:], notification: true)
            }
            var found: [Tool] = []
            var cursor: String?
            for _ in 0..<5 {
                let page = try await rpc("tools/list", params: cursor.map { ["cursor": $0] } ?? [:])
                for item in page["tools"] as? [[String: Any]] ?? [] {
                    guard let name = item["name"] as? String, !name.isEmpty else { continue }
                    let schema = item["inputSchema"] as? [String: Any] ?? [:]
                    let bytes = try JSONSerialization.data(withJSONObject: schema, options: [.prettyPrinted, .sortedKeys])
                    if !found.contains(where: { $0.id == name }) {
                        found.append(Tool(id: name, description: String((item["description"] as? String ?? "").prefix(500)), schema: String(data: bytes, encoding: .utf8) ?? "{}"))
                    }
                }
                cursor = page["nextCursor"] as? String
                if cursor == nil { break }
            }
            guard current == epoch else { return }
            tools = found
            connected = true
            status = "\(found.count) outil(s) disponible(s)" + (cursor == nil ? "" : " · liste partielle")
        } catch {
            guard current == epoch else { return }
            disconnect()
            status = error.localizedDescription
        }
    }
    var isGmail: Bool {
        endpoint?.host?.lowercased() == "gmailmcp.googleapis.com" && endpoint?.path == "/mcp/v1"
    }
    // Google 2026 stateless form elicitation. Only explicit, single-use approvals.
    private func approveGmail(message: String, question: String, allow: String, deny: String) async -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              var top = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return false }
        while let presented = top.presentedViewController { top = presented }
        guard !(top is UIAlertController) else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: "Gmail · " + question, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: deny, style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: allow, style: .default) { _ in continuation.resume(returning: true) })
            top.present(alert, animated: true)
        }
    }

    private func toolCall(_ name: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        let current = epoch
        var params: [String: Any] = ["name": name, "arguments": arguments]
        for _ in 0..<4 {
            let result = try await rpc("tools/call", params: params)
            guard current == epoch else { throw CancellationError() }
            if result["resultType"] as? String == "input_required" {
                guard isGmail, let state = result["requestState"] as? String,
                      let requests = result["inputRequests"] as? [String: Any], requests.count == 1,
                      let request = requests["approval_choice"] as? [String: Any], request["method"] as? String == "elicitation/create",
                      let form = request["params"] as? [String: Any], form["mode"] as? String == "form",
                      let schema = form["requestedSchema"] as? [String: Any],
                      let fields = schema["properties"] as? [String: Any], fields.count == 1,
                      let choice = fields["approval_choice"] as? [String: Any],
                      let values = choice["enum"] as? [String], let labels = choice["enumNames"] as? [String],
                      values.count == labels.count, let yes = values.firstIndex(of: "ALLOW_ONCE"),
                      let no = values.firstIndex(of: "DENY_ONCE") else {
                    throw failure("Validation externe non prise en charge. Action interrompue.")
                }
                let allowed = await approveGmail(message: form["message"] as? String ?? name,
                    question: choice["title"] as? String ?? name, allow: labels[yes], deny: labels[no])
                guard current == epoch else { throw CancellationError() }
                params["requestState"] = state
                params["inputResponses"] = ["approval_choice": ["action": "accept", "content": ["approval_choice": allowed ? "ALLOW_ONCE" : "DENY_ONCE"]]]
                if !allowed {
                    _ = try? await rpc("tools/call", params: params)
                    throw failure("Action annulée.")
                }
                continue
            }
            if isGmail && result["resultType"] as? String != "complete" { throw failure("Résultat Gmail non confirmé.") }
            if result["isError"] as? Bool == true { throw failure("Action refusée ou erreur renvoyée par le serveur.") }
            return result
        }
        throw failure("Trop de validations demandées. Action interrompue.")
    }

    private func mailPayload(_ output: [String: Any]) throws -> [String: Any] {
        guard output["isError"] as? Bool != true else { throw failure("Gmail a signalé une erreur. Vérifiez vos autorisations.") }
        if let structured = output["structuredContent"] as? [String: Any] {
            return structured["result"] as? [String: Any] ?? structured
        }
        for item in output["content"] as? [[String: Any]] ?? [] {
            if item["type"] as? String == "text", let text = item["text"] as? String,
               let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return object["result"] as? [String: Any] ?? object
            }
        }
        throw failure("Format Gmail non reconnu. Utilisez l’affichage générique des outils.")
    }
    private func mailItem(_ object: [String: Any]) -> MailItem? {
        guard let id = object["id"] as? String, !id.isEmpty else { return nil }
        return MailItem(id: id, subject: object["subject"] as? String ?? "(Sans objet)",
                        sender: object["sender"] as? String ?? "Expéditeur inconnu",
                        date: object["date"] as? String ?? "",
                        preview: object["snippet"] as? String ?? "",
                        body: object["plaintextBody"] as? String ?? "")
    }
    @discardableResult func searchMail(_ query: String, next: Bool = false) async -> Bool {
        guard connected, isGmail, !busy, tools.contains(where: { $0.id == "search_threads" }) else { status = "Connectez Gmail ou attendez la fin de l’action."; return false }
        busy = true
        let current = epoch
        defer { if current == epoch { busy = false } }
        if !next { mailItems = []; nextMailPage = nil; openedMail = nil }
        var arguments: [String: Any] = ["query": query, "pageSize": 20, "view": "THREAD_VIEW_SUMMARY"]
        if next, let page = nextMailPage { arguments["pageToken"] = page }
        do {
            let output = try await toolCall("search_threads", arguments)
            guard current == epoch else { return false }
            let payload = try mailPayload(output)
            let threads = payload["threads"] as? [[String: Any]] ?? []
            let messages = threads.flatMap { $0["messages"] as? [[String: Any]] ?? [] }.compactMap { mailItem($0) }
            for message in messages where !mailItems.contains(where: { $0.id == message.id }) { mailItems.append(message) }
            nextMailPage = payload["nextPageToken"] as? String
            status = "\(mailItems.count) email(s) affiché(s)" + (payload["omittedContent"] != nil ? " · certains résultats sont masqués par Google" : "")
            return true
        } catch { if current == epoch { status = error.localizedDescription }; return false }
    }
    @discardableResult func readMail(_ id: String) async -> MailItem? {
        guard connected, isGmail, !busy, !trashedIDs.contains(id), tools.contains(where: { $0.id == "get_message" }) else { status = "Lecture indisponible."; return nil }
        busy = true
        let current = epoch
        defer { if current == epoch { busy = false } }
        do {
            let output = try await toolCall("get_message", ["messageId": id, "messageFormat": "PLAIN_TEXT"])
            guard current == epoch else { return nil }
            let payload = try mailPayload(output)
            guard let item = mailItem(payload["message"] as? [String: Any] ?? payload), item.id == id else { throw failure("Email absent de la réponse.") }
            openedMail = item
            status = "Email reçu"
            return item
        } catch { if current == epoch { status = error.localizedDescription }; return nil }
    }
    func supports(_ name: String) -> Bool { connected && isGmail && tools.contains(where: { $0.id == name }) }
    func trashMail(_ id: String) async -> Bool {
        guard supports("trash_message"), !busy, !trashedIDs.contains(id) else { status = "Suppression non autorisée ou indisponible."; return false }
        busy = true
        let current = epoch
        defer { if current == epoch { busy = false } }
        do {
            _ = try await toolCall("trash_message", ["messageId": id])
            guard current == epoch else { return false }
            trashedIDs.insert(id)
            mailItems.removeAll { $0.id == id }
            if openedMail?.id == id { openedMail = nil }
            status = "Email placé dans la corbeille Gmail."
            return true
        } catch { if current == epoch { status = error.localizedDescription }; return false }
    }
    func replyMail(_ id: String, body: String) async -> Bool {
        guard supports("reply"), !busy, !trashedIDs.contains(id), !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "Envoi indisponible ou texte vide."; return false
        }
        busy = true
        let current = epoch
        defer { if current == epoch { busy = false } }
        do {
            let output = try await toolCall("reply", ["messageId": id, "body": body, "replyAll": false])
            guard current == epoch else { return false }
            let payload = try mailPayload(output)
            let message = payload["message"] as? [String: Any] ?? payload
            guard let sent = message["id"] as? String, !sent.isEmpty else { throw failure("Envoi non confirmé. Vérifiez Gmail avant de réessayer.") }
            status = "Réponse envoyée par Gmail."
            return true
        } catch { if current == epoch { status = error.localizedDescription }; return false }
    }
    func closeMail() { openedMail = nil }

    func run(tool: String, arguments: String) async {
        guard connected, !busy, tools.contains(where: { $0.id == tool }) else { return }
        guard let bytes = arguments.data(using: .utf8), bytes.count <= 64_000,
              let args = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            status = "Les paramètres doivent être un objet JSON valide."
            return
        }
        busy = true
        let current = epoch
        result = ""
        links = []
        defer { if current == epoch { busy = false } }
        do {
            let output = try await toolCall(tool, args)
            guard current == epoch else { return }
            let bytes = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
            result = String((String(data: bytes, encoding: .utf8) ?? "").prefix(24_000))
            status = output["isError"] as? Bool == true ? "Erreur renvoyée par l’outil" : "Réponse reçue"
            var urls: [URL] = []
            func collect(_ value: Any) {
                guard urls.count < 12 else { return }
                if let text = value as? String, let url = URL(string: text), url.scheme == "https",
                   url.host != nil, url.user == nil, url.password == nil, !urls.contains(url) {
                    urls.append(url)
                } else if let values = value as? [Any] { values.forEach(collect) }
                else if let object = value as? [String: Any] { object.values.forEach(collect) }
            }
            collect(output)
            links = urls
        } catch {
            if current == epoch { status = error.localizedDescription }
        }
    }
}

private struct SarahConnectorEntry: Identifiable {
    let name: String
    let group: String
    let icon: String
    let endpoint: String
    let auth: String
    var id: String { name }
    static let all: [Self] = [
        .init(name: "Gmail", group: "Messagerie", icon: "envelope.fill", endpoint: "https://gmailmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Drive", group: "Documents", icon: "externaldrive.fill", endpoint: "https://drivemcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Docs", group: "Documents", icon: "doc.text.fill", endpoint: "https://docsmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Sheets", group: "Documents", icon: "tablecells.fill", endpoint: "https://sheetsmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Slides", group: "Documents", icon: "rectangle.on.rectangle", endpoint: "https://slidesmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Agenda", group: "Organisation", icon: "calendar", endpoint: "https://calendarmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Chat", group: "Messagerie", icon: "bubble.left.and.bubble.right.fill", endpoint: "https://chatmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Tasks", group: "Organisation", icon: "checklist", endpoint: "https://tasksmcp.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "Google Contacts", group: "Organisation", icon: "person.crop.rectangle", endpoint: "https://people.googleapis.com/mcp/v1", auth: "OAuth Google"),
        .init(name: "GitHub", group: "Développement", icon: "chevron.left.forwardslash.chevron.right", endpoint: "https://api.githubcopilot.com/mcp/readonly", auth: "Jeton GitHub, lecture seule"),
        .init(name: "Linear", group: "Organisation", icon: "checkmark.circle", endpoint: "https://mcp.linear.app/mcp", auth: "OAuth ou jeton"),
        .init(name: "Slack", group: "Messagerie", icon: "number", endpoint: "https://mcp.slack.com/mcp", auth: "OAuth / application autorisée"),
        .init(name: "Figma", group: "Création", icon: "square.on.square", endpoint: "https://mcp.figma.com/mcp", auth: "Client approuvé requis"),
        .init(name: "Notion", group: "Documents", icon: "note.text", endpoint: "https://mcp.notion.com/mcp", auth: "OAuth requis"),
        .init(name: "Canva", group: "Création", icon: "paintbrush.pointed", endpoint: "https://mcp.canva.com/mcp", auth: "Application approuvée requise"),
        .init(name: "Jira / Confluence", group: "Organisation", icon: "list.bullet.rectangle", endpoint: "https://mcp.atlassian.com/v2/mcp", auth: "OAuth requis"),
        .init(name: "Outlook / Microsoft 365", group: "Messagerie", icon: "envelope.badge", endpoint: "", auth: "Serveur Microsoft autorisé à configurer"),
        .init(name: "WhatsApp", group: "Messagerie", icon: "message.fill", endpoint: "", auth: "API professionnelle autorisée à configurer"),
        .init(name: "Discord", group: "Messagerie", icon: "bubble.left.fill", endpoint: "", auth: "Serveur / bot autorisé à configurer"),
        .init(name: "Telegram", group: "Messagerie", icon: "paperplane.fill", endpoint: "", auth: "Serveur / bot autorisé à configurer"),
        .init(name: "Suno", group: "Création", icon: "music.mic", endpoint: "", auth: "API musicale autorisée à configurer"),
        .init(name: "Spotify", group: "Création", icon: "music.note", endpoint: "", auth: "Serveur Spotify autorisé à configurer"),
        .init(name: "YouTube", group: "Création", icon: "play.rectangle.fill", endpoint: "", auth: "Serveur YouTube autorisé à configurer"),
        .init(name: "Dropbox", group: "Documents", icon: "folder.fill", endpoint: "", auth: "Serveur Dropbox autorisé à configurer"),
        .init(name: "OneDrive", group: "Documents", icon: "cloud.fill", endpoint: "", auth: "Serveur Microsoft autorisé à configurer"),
        .init(name: "Trello", group: "Organisation", icon: "rectangle.split.3x1", endpoint: "", auth: "Serveur autorisé à configurer"),
        .init(name: "Home Assistant", group: "Maison", icon: "house.fill", endpoint: "", auth: "Serveur personnel à configurer"),
        .init(name: "Serveur local personnalisé", group: "Développement", icon: "server.rack", endpoint: "", auth: "Adresse HTTPS à renseigner")
    ]
}

@MainActor struct SarahConnectionsView: View {
    @ObservedObject private var client = SarahMCPClient.shared
    @AppStorage("sarah.mcp.endpoint") private var address = ""
    @State private var token = ""
    @State private var catalogSearch = ""
    @State private var catalogExpanded = true
    @State private var selectedService = ""
    @State private var mailQuery = "in:inbox"
    @State private var lastMailQuery = "in:inbox"
    @State private var tool = ""
    @State private var arguments = "{}"
    @State private var approval = false
    @State private var draft = ""
    @State private var recipient = ""
    @State private var subject = ""
    @State private var composer: SarahNativeComposer.Kind?
    @State private var nativeStatus = ""
    @State private var songs: [String] = []
    @State private var isLoadingMusic = false
    @State private var musicPlayer: AVPlayer?
    @State private var playingURL: URL?
    var initialDraft: String = ""
    var onResult: ((String) -> Void)? = nil

    init(initialDraft: String = "", onResult: ((String) -> Void)? = nil) {
        self.initialDraft = initialDraft
        self.onResult = onResult
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.cyan)
                        .frame(width: 56, height: 56)
                        .background(.cyan.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Connecter Sarah").font(.title2.bold())
                        Text("Vos outils, votre contrôle").font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 8)
            }
            Section("Catalogue des connexions") {
                TextField("Rechercher un service", text: $catalogSearch)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                let entries = SarahConnectorEntry.all.filter {
                    catalogSearch.isEmpty || ($0.name + " " + $0.group).localizedCaseInsensitiveContains(catalogSearch)
                }
                DisclosureGroup(isExpanded: $catalogExpanded) {
                ForEach(entries) { item in
                    Button {
                        client.disconnect()
                        token = ""; tool = ""; arguments = "{}"
                        selectedService = item.name
                        address = item.endpoint
                        catalogExpanded = false
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.system(size: 19, weight: .semibold)).foregroundStyle(.cyan)
                                .frame(width: 38, height: 38)
                                .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).foregroundStyle(.primary).font(.body.weight(.medium))
                                Text(item.group + " · " + item.auth).font(.caption).foregroundStyle(.secondary)
                                Text(item.endpoint.isEmpty ? "Adresse à configurer" : client.connected && selectedService == item.name && address == item.endpoint ? "Connecté" : "Adresse préconfigurée · non connecté")
                                    .font(.caption2).foregroundStyle(client.connected && selectedService == item.name && address == item.endpoint ? Color.green : Color.secondary)
                            }
                            Spacer()
                            Image(systemName: selectedService == item.name ? "checkmark.circle.fill" : "chevron.right")
                                .font(.caption).foregroundStyle(.cyan)
                        }.padding(.vertical, 3)
                    }.buttonStyle(.plain)
                }
                } label: { Text(selectedService.isEmpty ? "\(entries.count) services disponibles au catalogue" : "Service choisi : " + selectedService) }
                Link(destination: URL(string: "https://registry.modelcontextprotocol.io/")!) {
                    Label("Découvrir tous les serveurs du registre MCP", systemImage: "globe")
                }
                Text("Le registre évolue constamment. Choisissez un fournisseur de confiance et copiez son adresse HTTPS dans le champ serveur. Une adresse préconfigurée n’est pas une autorisation de compte.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Outils du téléphone") {
                TextField("Destinataire (email ou numéro)", text: $recipient)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Objet (mail)", text: $subject)
                TextEditor(text: $draft).frame(minHeight: 76)
                Button { openComposer(.mail) } label: { Label("Préparer un email", systemImage: "envelope") }
                Button { openComposer(.message) } label: { Label("Préparer un message", systemImage: "message") }
                Button { readMusic() } label: { Label("Afficher ma bibliothèque musicale", systemImage: "music.note.list") }.disabled(isLoadingMusic)
                if !nativeStatus.isEmpty { Text(nativeStatus).font(.footnote) }
                ForEach(Array(songs.enumerated()), id: \.offset) { _, song in Text(song).font(.subheadline) }
                Text("Mail et Messages s’ouvrent avec le texte préparé. L’envoi est validé par vous. Aucun accès à votre boîte de réception ni à l’historique des SMS.").font(.footnote).foregroundStyle(.secondary)
            }
            Section(selectedService.isEmpty ? "Serveur MCP · Streamable HTTP" : "Configurer " + selectedService) {
                TextField("https://serveur.example/mcp", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .disabled(client.connected || client.busy)
                if selectedService == "Gmail" || selectedService.hasPrefix("Google") {
                    Link(destination: URL(string: "https://developers.google.com/workspace/guides/configure-mcp-servers")!) {
                        Label("Configuration OAuth officielle Google", systemImage: "lock.shield")
                    }
                    Text("Le projet Google Cloud doit autoriser le serveur et l’accès à votre compte. Cette version accepte un jeton OAuth valide, mais ne réalise pas encore la connexion Google interactive.").font(.footnote)
                }
                SecureField("Jeton d’accès (facultatif, session uniquement)", text: $token)
                    .textInputAutocapitalization(.never).disabled(client.connected || client.busy)
                if client.connected {
                    Button("Déconnecter", role: .destructive) { client.disconnect(); token = ""; tool = ""; arguments = "{}" }
                } else {
                    Button("Connecter et découvrir les outils") {
                        let credential = token
                        token = ""
                        Task { await client.connect(address: address, token: credential) }
                    }.disabled(client.busy || address.isEmpty)
                }
                HStack {
                    if client.busy { ProgressView() }
                    Text(client.status).font(.footnote)
                }
                Text("Utilisez un serveur HTTPS de confiance, par exemple sur votre ordinateur avec un certificat reconnu. Rien n’est envoyé automatiquement depuis une conversation.").font(.footnote).foregroundStyle(.secondary)
            }
            if client.connected && client.isGmail {
                Section("Gmail · Boîte de réception") {
                    TextField("Rechercher (ex. in:inbox is:unread)", text: $mailQuery)
                        .autocorrectionDisabled()
                    Button {
                        lastMailQuery = mailQuery
                        Task { await client.searchMail(lastMailQuery) }
                    } label: { Label("Consulter mes emails", systemImage: "tray.and.arrow.down") }
                    .disabled(client.busy)
                    ForEach(client.mailItems) { item in
                        Button {
                            Task { await client.readMail(item.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.subject).font(.headline).foregroundStyle(.primary)
                                Text(item.sender).font(.subheadline).foregroundStyle(.secondary)
                                Text(item.preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                Text(item.date).font(.caption2).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).disabled(client.busy)
                    }
                    if client.nextMailPage != nil {
                        Button("Afficher plus") { Task { await client.searchMail(lastMailQuery, next: true) } }.disabled(client.busy)
                    }
                    if let item = client.openedMail {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(item.subject).font(.title3.bold())
                            Text(item.sender).font(.subheadline)
                            Text(item.date).font(.caption)
                            Divider()
                            Text(verbatim: item.body.isEmpty ? item.preview : item.body).textSelection(.enabled)
                            Button("Fermer cet email") { client.closeMail() }
                        }
                    }
                    Text("Lecture à la demande uniquement. Les messages ne sont pas envoyés automatiquement au modèle IA.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if client.connected {
                Section("Outils disponibles") {
                    Picker("Outil", selection: $tool) {
                        Text("Sélectionner").tag("")
                        ForEach(client.tools) { item in Text(item.id).tag(item.id) }
                    }
                    if let selected = client.tools.first(where: { $0.id == tool }) {
                        Text(selected.description).font(.footnote)
                        DisclosureGroup("Schéma des paramètres") {
                            Text(selected.schema).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                        TextEditor(text: $arguments).font(.system(.body, design: .monospaced)).frame(minHeight: 100)
                        Button("Vérifier et exécuter") { approval = true }.disabled(client.busy)
                    }
                }
            }
            if !client.result.isEmpty {
                Section("Résultat de l’outil") {
                    Text(client.result).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    ForEach(Array(client.links.enumerated()), id: \.offset) { index, url in
                        if ["mp3", "m4a", "aac", "wav", "flac"].contains(url.pathExtension.lowercased()) {
                            Button {
                                if playingURL == url {
                                    musicPlayer?.pause(); musicPlayer = nil; playingURL = nil
                                } else {
                                    musicPlayer?.pause()
                                    let player = AVPlayer(url: url)
                                    musicPlayer = player
                                    playingURL = url
                                    player.play()
                                }
                            } label: {
                                Label(playingURL == url ? "Arrêter la piste \(index + 1)" : "Écouter la piste \(index + 1)", systemImage: playingURL == url ? "stop.circle.fill" : "play.circle.fill")
                            }
                            Text(url.host ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                        Link(destination: url) { Label("Ouvrir le lien \(index + 1) · " + (url.host ?? ""), systemImage: "arrow.up.right.square") }
                    }
                    if let onResult { Button("Ajouter le résultat à la discussion") { onResult(client.result) } }
                }
            }
            Section("Studio musique · Suno") {
                Button { UIPasteboard.general.string = draft; nativeStatus = "Paroles copiées." } label: {
                    Label("Copier les paroles préparées", systemImage: "doc.on.doc")
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Link(destination: URL(string: "https://suno.com/create")!) {
                    Label("Ouvrir Suno", systemImage: "music.mic")
                }
                Text("Préparez vos paroles dans Sarah, puis ouvrez Suno. Pour générer et récupérer automatiquement des morceaux, connectez un serveur MCP disposant d’une API musicale autorisée. Aucun cookie ni mot de passe Suno n’est demandé.").font(.footnote)
            }
        }
        .navigationTitle("Connexions")
        .onAppear { if draft.isEmpty { draft = initialDraft } }
        .onDisappear { token = ""; musicPlayer?.pause(); musicPlayer = nil; playingURL = nil }
        .onChange(of: tool) { _ in arguments = "{}" }
        .onChange(of: address) { _ in token = "" }
        .alert("Autoriser cet outil externe ?", isPresented: $approval) {
            Button("Exécuter") {
                let name = tool, params = arguments
                Task { await client.run(tool: name, arguments: params) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Les paramètres saisis seront transmis au serveur choisi. L’action peut modifier des données ou utiliser des crédits. Vérifiez le nom de l’outil et le contenu avant de continuer.") }
        .sheet(item: $composer) { kind in
            SarahNativeComposer(kind: kind, recipient: recipient, subject: subject, bodyText: draft) { status in
                nativeStatus = status
                composer = nil
            }
        }
    }
    private func openComposer(_ kind: SarahNativeComposer.Kind) {
        if kind == .mail ? MFMailComposeViewController.canSendMail() : MFMessageComposeViewController.canSendText() {
            composer = kind
        } else { nativeStatus = "Ce service n’est pas configuré sur cet iPhone." }
    }
    private func readMusic() {
        isLoadingMusic = true
        MPMediaLibrary.requestAuthorization { status in
            DispatchQueue.main.async {
                isLoadingMusic = false
                guard status == .authorized else {
                    nativeStatus = "Accès à la musique refusé ou indisponible."
                    return
                }
                songs = Array((MPMediaQuery.songs().items ?? []).prefix(40)).map {
                    ($0.title ?? "Titre inconnu") + " · " + ($0.artist ?? "Artiste inconnu")
                }
                nativeStatus = songs.isEmpty ? "Aucune piste disponible." : "\(songs.count) titres affichés (40 maximum)."
            }
        }
    }
}

private struct SarahNativeComposer: UIViewControllerRepresentable {
    enum Kind: String, Identifiable { case mail, message; var id: String { rawValue } }
    let kind: Kind
    let recipient: String
    let subject: String
    let bodyText: String
    let completion: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIViewController {
        if kind == .mail {
            let controller = MFMailComposeViewController()
            controller.mailComposeDelegate = context.coordinator
            if !recipient.isEmpty { controller.setToRecipients([recipient]) }
            controller.setSubject(subject)
            controller.setMessageBody(bodyText, isHTML: false)
            return controller
        }
        let controller = MFMessageComposeViewController()
        controller.messageComposeDelegate = context.coordinator
        if !recipient.isEmpty { controller.recipients = [recipient] }
        controller.body = bodyText
        return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate, MFMessageComposeViewControllerDelegate {
        let completion: (String) -> Void
        init(_ completion: @escaping (String) -> Void) { self.completion = completion }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            completion(result == .sent ? "Email confié au système d’envoi." : result == .saved ? "Brouillon enregistré." : result == .failed ? "Échec de l’envoi." : "Envoi annulé.")
        }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            completion(result == .sent ? "Message confié au système d’envoi." : result == .failed ? "Échec de l’envoi." : "Envoi annulé.")
        }
    }
}
