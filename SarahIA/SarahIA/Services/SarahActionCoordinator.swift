import Foundation
import UIKit

// ============================================================================
// EXTENSIONS NOTIFICATION.NAME TYPÉES (Zéro Chaînes Magiques)
// ============================================================================

public extension Notification.Name {
    static let sarahToggleSidebar            = Notification.Name("SarahToggleSidebar")
    static let sarahOpenSettings             = Notification.Name("SarahOpenSettings")
    static let sarahClearCurrentChat         = Notification.Name("SarahClearCurrentChat")
    static let sarahStartNewChat             = Notification.Name("SarahStartNewChat")
    static let sarahAgentSelected            = Notification.Name("SarahAgentSelected")
    static let sarahPresentLiveTranslation   = Notification.Name("SarahPresentLiveTranslation")
    static let sarahSendTextMessage          = Notification.Name("SarahSendTextMessage")
    static let sarahToggleVoiceRecording     = Notification.Name("SarahToggleVoiceRecording")
}

/// Reconnaît les commandes de traduction avant tout routage vers un modèle ou un dictionnaire.
/// Les caractères de ponctuation sont traités comme des séparateurs : "Translate. Live."
/// et "Translate Live" déclenchent exactement la même action.
public enum LiveTranslationCommand {
    public static func normalize(_ text: String) -> String {
        let folded = text.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        let words = folded.unicodeScalars.map { scalar -> String in
            CharacterSet.alphanumerics.contains(scalar) ? String(scalar) : " "
        }
        return words.joined().split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Invocations naturelles prononcées dans une session vocale déjà ouverte.
    /// Ne pas chercher ces expressions au milieu d’une phrase : on pourrait
    /// capturer un exemple, une citation ou une demande de traduire un texte.
    public static func isSpokenFrenchActivationRequest(_ text: String) -> Bool {
        var request = normalize(text)
        if request.hasPrefix("sarah ") {
            request = String(request.dropFirst("sarah ".count))
        }
        let courtesy = [" s il te plait", " s il vous plait", " stp", " merci"]
        if let suffix = courtesy.first(where: { request.hasSuffix($0) }) {
            request = String(request.dropLast(suffix.count))
        }

        let requests = [
            "traduis en francais", "traduit en francais", "traduire en francais",
            "je veux traduire en francais", "je voudrais traduire en francais",
            "j aimerais traduire en francais", "peux tu traduire en francais",
            "tu peux traduire en francais", "est ce que tu peux traduire en francais",
            "je veux que tu traduises en francais",
            "je veux traduire l hebreu en francais", "je veux traduire de l hebreu en francais"
        ]
        return requests.contains(request)
    }

    public static func isActivationRequest(_ text: String) -> Bool {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return false }

        // Ces deux variantes ont déjà été produites par la dictée multilingue.
        // Elles ne doivent pas partir vers le dictionnaire français-hébreu.
        if normalized == "トランスレートライブ" || normalized == "トンスライトルライト" {
            return true
        }

        let commands = [
            "translate live", "live translate", "traduction en direct",
            "traduction directe", "traduis en direct", "traduit en direct",
            "traduire en direct", "traduction en temps reel",
            "traduction live", "traduis la tele", "traduis l hebreu"
        ]
        return commands.contains {
            normalized == $0 || normalized.hasPrefix($0 + " ") ||
            normalized.hasSuffix(" " + $0) || normalized.contains(" " + $0 + " ")
        }
    }
}

// ============================================================================
// SARAH ACTION COORDINATOR — GESTIONNAIRE D'ÉTAT & D'ACTIONS THREAD-SAFE
// ============================================================================

public enum SarahAppAction {
    case toggleSidebar
    case openSettings
    case selectAgent(AgentType)
    case startNewChat
    case clearCurrentChat
    case sendTextMessage(String)
    case toggleVoiceRecording
    case openLiveTranslation
    case showNotification(title: String, message: String)
}

public final class SarahActionCoordinator {
    
    public static let shared = SarahActionCoordinator()
    
    private init() {}
    
    // MARK: - Point d'Entrée Unique de Dispatch (100% Thread-Safe sur Main Thread)
    
    public func dispatch(_ action: SarahAppAction) {
        if Thread.isMainThread {
            self.handleAction(action)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.handleAction(action)
            }
        }
    }
    
    private func handleAction(_ action: SarahAppAction) {
        switch action {
        case .toggleSidebar:
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahToggleSidebar, object: nil)
            
        case .openSettings:
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahOpenSettings, object: nil)
            
        case .selectAgent(let agent):
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahAgentSelected, object: agent)
            
        case .startNewChat:
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahStartNewChat, object: nil)
            
        case .clearCurrentChat:
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahClearCurrentChat, object: nil)
            
        case .sendTextMessage(let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            NotificationCenter.default.post(name: .sarahSendTextMessage, object: text)
            
        case .toggleVoiceRecording:
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahToggleVoiceRecording, object: nil)
            
        case .openLiveTranslation:
            HapticService.shared.buttonTap()
            NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
            
        case .showNotification(let title, let message):
            NotificationService.shared.showInAppNotification(title: title, message: message)
        }
    }
}
