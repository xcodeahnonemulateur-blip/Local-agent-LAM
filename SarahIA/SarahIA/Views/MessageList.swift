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
                        if !isKeyboardVisible, let onSelectSuggestion {
                            LAMChatWelcomeView(onAskAboutAgents: {
                                onSelectSuggestion(LAMChatQuickStart.question)
                            })
                            .padding(.top, 28)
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
    let onAskAboutAgents: () -> Void

    var body: some View {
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
