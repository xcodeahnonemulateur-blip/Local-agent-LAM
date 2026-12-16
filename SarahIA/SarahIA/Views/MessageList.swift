import Security
import SwiftUI

/// Vue de liste de messages 100% native SwiftUI (MessageList) assurant un affichage fluide et performant du fil de discussion.
@available(iOS 16.0, *)
public struct MessageList: View {
    public let messages: [Message]
    public let isTyping: Bool
    public var isKeyboardVisible: Bool = false
    var pendingWebActivity: SarahWebActivity?
    var liveWebActivityID: UUID?
    public var onToggleSpeech: ((Message) -> Void)?
    public var onSelectSuggestion: ((String) -> Void)?
    public var onIntroduceSarah: (() -> Void)?
    public var onDismissKeyboard: (() -> Void)?
    public var onRegenerate: ((Message) -> Void)?
    public var onOpenStudio: (() -> Void)?

    public init(
        messages: [Message],
        isTyping: Bool,
        isKeyboardVisible: Bool = false,
        pendingWebActivity: SarahWebActivity? = nil,
        liveWebActivityID: UUID? = nil,
        onToggleSpeech: ((Message) -> Void)? = nil,
        onSelectSuggestion: ((String) -> Void)? = nil,
        onIntroduceSarah: (() -> Void)? = nil,
        onDismissKeyboard: (() -> Void)? = nil,
        onRegenerate: ((Message) -> Void)? = nil,
        onOpenStudio: (() -> Void)? = nil
    ) {
        self.messages = messages
        self.isTyping = isTyping
        self.isKeyboardVisible = isKeyboardVisible
        self.pendingWebActivity = pendingWebActivity
        self.liveWebActivityID = liveWebActivityID
        self.onToggleSpeech = onToggleSpeech
        self.onSelectSuggestion = onSelectSuggestion
        self.onIntroduceSarah = onIntroduceSarah
        self.onDismissKeyboard = onDismissKeyboard
        self.onRegenerate = onRegenerate
        self.onOpenStudio = onOpenStudio
    }

    private var displayedMessages: [Message] {
        guard let activity = pendingWebActivity, let id = liveWebActivityID,
              !messages.contains(where: { $0.id == id }) else { return messages }
        return messages + [Message(id: id, content: "", isFromUser: false, webActivity: activity, agentID: AgentType.sarah.rawValue)]
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 12) {
                    if messages.isEmpty {
                        if let onSelectSuggestion {
                            LAMChatWelcomeView(onAskAboutAgents: {
                                onSelectSuggestion(LAMChatQuickStart.question)
                            }, isKeyboardVisible: isKeyboardVisible)
                            .padding(.top, isKeyboardVisible ? 0 : 28)
                        } else {
                            Spacer().frame(height: 40)
                        }
                    } else {
                        ForEach(displayedMessages) { message in
                            ChatBubbleView(
                                message: message,
                                isPlayingAudio: SpeechManager.shared.isSpeaking && SpeechManager.shared.currentSpokenText == message.content,
                                onPlayTapped: {
                                    onToggleSpeech?(message)
                                },
                                onRegenerate: {
                                    onRegenerate?(message)
                                },
                                showsLiveBrowser: liveWebActivityID == message.id,
                                onOpenStudio: onOpenStudio
                            )
                            .id(message.id)
                        }

                        if isTyping && pendingWebActivity == nil {
                            HStack {
                                TypingIndicatorView()
                                    .padding(.leading, 8)
                                Spacer()
                            }
                            .id("typing_indicator")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: displayedMessages.count) { _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: isTyping) { typing in
                if typing {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("typing_indicator", anchor: .bottom)
                    }
                }
            }
            .onChange(of: isKeyboardVisible) { visible in
                if visible {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        scrollToBottom(proxy: proxy)
                    }
                }
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        if let last = displayedMessages.last {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

@available(iOS 15.0, *)
struct LAMChatWelcomeView: View {
    @AppStorage(LAMShakeReportPreference.key) private var shakeEnabled = true
    @AppStorage(LAMChatQuickStart.pickerResolvedKey) private var guideResolved = false
    @ObservedObject private var nickname = LAMLocalNicknameStore.shared
    @State private var nicknameOfferedHere = false
    @State private var editingNickname = false
    let onAskAboutAgents: () -> Void
    var isKeyboardVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if editingNickname || (!isKeyboardVisible && (nicknameOfferedHere || nickname.value != nil)) {
                nicknameCard
            }
            if !isKeyboardVisible {
                quickStart
            } else if !editingNickname {
                Spacer().frame(height: 40)
            }
        }
        .onAppear {
            if !nicknameOfferedHere { nicknameOfferedHere = nickname.offerOnce() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nicknameCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Sarah", systemImage: "sparkle")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LAMInterfaceColors.accent)

            if let value = nickname.value {
                Text(verbatim: String(format: NSLocalizedString("Bonjour, %@ !", comment: "Local nickname greeting"), value))
                    .accessibilityIdentifier("lam.nickname.greeting")
            } else if editingNickname {
                LAMNicknameEditor(
                    onSave: {
                        editingNickname = false
                        nicknameOfferedHere = false
                    },
                    onCancel: { editingNickname = false; nicknameOfferedHere = false }
                )
            } else {
                Text("Tu veux que je t’appelle par un prénom ou un pseudo ?")
                    .accessibilityIdentifier("lam.nickname.question")
                Button { editingNickname = true } label: { choice("Oui", accent: true) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lam.nickname.yes")
                Button { nicknameOfferedHere = false } label: { choice("Non, merci", accent: false) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lam.nickname.skip")
            }
        }
        .font(.subheadline)
        .foregroundColor(LAMInterfaceColors.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 19))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var quickStart: some View {
        if shakeEnabled || !guideResolved {
            VStack(alignment: .leading, spacing: 10) {
                welcomeBubble

                if !guideResolved {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            guideResolved = true
                            onAskAboutAgents()
                        } label: {
                            choice(shakeEnabled ? "Oui, je veux découvrir Sarah" : "Oui, montre-moi ce que je peux faire",
                                   accent: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lam.chat.agent-help")

                        Button {
                            guideResolved = true
                        } label: {
                            choice(shakeEnabled ? "Non merci, je connais déjà" : "Pas maintenant",
                                   accent: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lam.chat.agent-help.skip")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var welcomeBubble: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Sarah", systemImage: "sparkle")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LAMInterfaceColors.accent)

            if shakeEnabled {
                Text("Vous pouvez secouer votre iPhone pour me signaler un bug et m’expliquer ce qui se passe.")
                    .accessibilityIdentifier("lam.chat.shake-help")
            }

            if !guideResolved {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pour découvrir tout ce que tu peux faire dans LAM, demande-moi :")
                    Text("« \(LAMChatQuickStart.question) »")
                        .fontWeight(.semibold)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("lam.chat.agent-help-intro")
            }
        }
        .font(.subheadline)
        .foregroundColor(LAMInterfaceColors.ink)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 19))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(_ title: LocalizedStringKey, accent: Bool) -> some View {
        Text(title)
            .font(.body.weight(.semibold))
            .foregroundColor(accent ? LAMInterfaceColors.accent : LAMInterfaceColors.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(accent ? LAMInterfaceColors.rose : LAMInterfaceColors.surface,
                        in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}


/// A local preference, never passed to the language model or account services.
/// The report flow may explicitly include the displayed name when the user sends.
enum LAMLocalNickname {
    private static let service = "lam.local.nickname.v1"
    private static let account = "preferred-name"
    private static let maxCharacters = 32
    private static let maxBytes = 128

    static func sanitize(_ candidate: String) -> String? {
        let lettersAndDigits = CharacterSet.letters.union(.decimalDigits)
        let allowedMarks = CharacterSet.nonBaseCharacters
        let punctuation = "-'’._"
        var value = ""
        var byteCount = 0
        var characters = 0
        var hasName = false
        var needsSpace = false
        // Bound both the input scan and output. Never preserve control/bidi formatting.
        var bounded = ""
        bounded.unicodeScalars.append(contentsOf: candidate.unicodeScalars.prefix(512))
        for character in bounded {
            if character.isWhitespace {
                needsSpace = !value.isEmpty
                continue
            }
            let scalars = character.unicodeScalars
            let isLetterOrDigit = scalars.contains { lettersAndDigits.contains($0) } &&
                scalars.allSatisfy { lettersAndDigits.contains($0) || allowedMarks.contains($0) }
            guard isLetterOrDigit || punctuation.contains(character) else { continue }
            let addition = (needsSpace ? " " : "") + String(character)
            guard characters + addition.count <= maxCharacters,
                  byteCount + addition.utf8.count <= maxBytes else { break }
            value.append(addition)
            characters += addition.count
            byteCount += addition.utf8.count
            hasName = hasName || isLetterOrDigit
            needsSpace = false
        }
        return hasName ? value : nil
    }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    static var current: String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count <= maxBytes,
              let decoded = String(data: data, encoding: .utf8) else { return nil }
        return sanitize(decoded)
    }

    static func store(_ value: String?) -> Bool {
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let value = sanitize(value) else { return false }
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var entry = query
        entry[kSecValueData as String] = data
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(entry as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
private final class LAMLocalNicknameStore: ObservableObject {
    static let shared = LAMLocalNicknameStore()
    private static let offeredKey = "lam.nickname.offered.v1"
    @Published private(set) var value = LAMLocalNickname.current

    private init() {}

    func offerOnce() -> Bool {
        guard value == nil, !UserDefaults.standard.bool(forKey: Self.offeredKey) else { return false }
        UserDefaults.standard.set(true, forKey: Self.offeredKey)
        return true
    }

    func update(_ value: String?) -> Bool {
        guard LAMLocalNickname.store(value) else { return false }
        UserDefaults.standard.set(true, forKey: Self.offeredKey)
        self.value = value
        return true
    }
}

@available(iOS 15.0, *)
private struct LAMNicknameEditor: View {
    @ObservedObject private var nickname = LAMLocalNicknameStore.shared
    @State private var draft = ""
    @State private var failed = false
    let onSave: () -> Void
    let onCancel: () -> Void

    private var validated: String? { LAMLocalNickname.sanitize(draft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Prénom ou pseudo", text: $draft)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled(true)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("lam.nickname.input")
                .onChange(of: draft) { value in
                    if value.count > 256 { draft = String(value.prefix(256)) }
                }

            Text("Enregistré sur cet iPhone. Si tu envoies un signalement, ce nom peut être joint au rapport.")
                .font(.footnote)
                .foregroundColor(.secondary)

            if failed {
                Text("Impossible d’enregistrer ce nom sur cet iPhone. Réessaie.")
                    .font(.footnote)
                    .foregroundColor(.red)
                    .accessibilityIdentifier("lam.nickname.error")
            }

            Button("Enregistrer") {
                guard let validated else { return }
                if nickname.update(validated) { onSave() } else { failed = true }
            }
            .buttonStyle(.borderedProminent)
            .disabled(validated == nil)
            .accessibilityIdentifier("lam.nickname.save")

            Button("Annuler", action: onCancel)
                .accessibilityIdentifier("lam.nickname.cancel")
        }
        .onAppear { draft = nickname.value ?? "" }
    }
}

@available(iOS 15.0, *)
struct LAMNicknameSettingsView: View {
    @ObservedObject private var nickname = LAMLocalNicknameStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showRemove = false
    @State private var removeFailed = false

    var body: some View {
        Form {
            Section {
                LAMNicknameEditor(onSave: { dismiss() }, onCancel: { dismiss() })
            }
            if nickname.value != nil {
                Section {
                    Button("Supprimer le prénom ou pseudo", role: .destructive) { showRemove = true }
                        .accessibilityIdentifier("lam.nickname.remove")
                }
            }
            if removeFailed {
                Text("Impossible de supprimer ce nom. Réessaie.")
                    .foregroundColor(.red)
            }
        }
        .navigationTitle("Prénom ou pseudo")
        .confirmationDialog("Supprimer le prénom ou pseudo ?", isPresented: $showRemove, titleVisibility: .visible) {
            Button("Supprimer le prénom ou pseudo", role: .destructive) {
                if nickname.update(nil) { dismiss() } else { removeFailed = true }
            }
            Button("Annuler", role: .cancel) {}
        }
    }
}
