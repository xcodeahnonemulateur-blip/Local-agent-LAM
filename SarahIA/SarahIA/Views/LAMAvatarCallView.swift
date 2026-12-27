import SwiftUI
import UIKit
import AVKit

// The call owns a single ChatViewModel audio session. This view only changes its
// presentation; it never starts the microphone from onAppear or onDisappear.
@available(iOS 16.2, *)
@MainActor
struct LAMAvatarCallView: View {
    @ObservedObject var viewModel: ChatViewModel

    private var expanded: Bool { viewModel.isAvatarCallExpanded }

    var body: some View {
        GeometryReader { geo in
            let side: CGFloat = min(geo.size.width * 0.53, max(96, geo.size.height - 44))
            ZStack(alignment: .topTrailing) {
                if expanded {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                }
                VStack(spacing: 5) {
                    if expanded { name }
                    LAMAvatarPiPSource(viewModel: viewModel, fullLength: expanded)
                        .frame(width: expanded ? nil : side, height: expanded ? nil : side)
                        .frame(maxWidth: expanded ? .infinity : nil, maxHeight: expanded ? .infinity : nil)
                        .clipShape(RoundedRectangle(cornerRadius: expanded ? 0 : side / 2))
                        .accessibilityHidden(true)
                    if expanded {
                        Text(status)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 12)
                    } else {
                        name
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(expanded ? 12 : 4)
                controls
                    .padding(.trailing, 10)
                    .padding(.top, 6)
            }
        }
        .frame(minHeight: 150)
        .alert("Fenêtre flottante indisponible", isPresented: $viewModel.avatarPiPError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cet appareil ou l’état actuel de l’appel ne permet pas le mode Picture-in-Picture. Tu peux continuer l’appel dans LAM.")
        }
        .accessibilityIdentifier("lam.avatar.call.surface")
    }

    private var name: some View {
        Text(viewModel.activeAgent.displayName)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 15)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .accessibilityIdentifier("lam.avatar.call.name")
    }

    private var status: String {
        if viewModel.isVoiceMicrophoneMuted { return "Micro coupé" }
        switch viewModel.voiceStatus {
        case .starting: return "Connexion…"
        case .listening: return "À l’écoute"
        case .processing: return "Réflexion…"
        case .speaking: return "Parle"
        case .error(let message): return message
        case .idle: return "Appel en cours"
        }
    }

    private var controls: some View {
        VStack(spacing: 2) {
            control("phone.down.fill", label: "Raccrocher", id: "hangup", tint: .red) {
                viewModel.stopVoiceConversation()
            }
            control(viewModel.isVoiceMicrophoneMuted ? "mic.slash.fill" : "mic",
                    label: viewModel.isVoiceMicrophoneMuted ? "Réactiver le microphone" : "Couper le microphone",
                    id: "mute") {
                viewModel.toggleMicrophone(forceMuteToggle: true)
            }
            control(expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    label: expanded ? "Réduire dans le chat" : "Agrandir en plein écran", id: "expand") {
                withAnimation(.easeInOut(duration: 0.25)) {
                    viewModel.isAvatarCallExpanded.toggle()
                }
            }
            if expanded {
                control("pip.enter", label: "Afficher dans une fenêtre flottante", id: "pip") {
                    if !viewModel.avatarPiP.start() { viewModel.avatarPiPError = true }
                }
            }
        }
        .padding(3)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.5))
    }

    private func control(_ icon: String, label: String, id: String,
                         tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("lam.avatar.call." + id)
    }
}

/// Resolves existing app artwork; the latest avatar selector can supply its own
/// portrait/full-length assets through this resolver without changing call state.
@MainActor
private enum LAMAvatarCallArt {
    static func image(for agent: AgentType, fullLength: Bool) -> UIImage? {
        let name = agent.rawValue
        let names = fullLength ? [name + "AvatarFull", name + "Avatar"] : [name + "Avatar"]
        return names.lazy.compactMap { UIImage(named: $0) }.first
    }
}

@available(iOS 15.5, *)
@MainActor
private struct LAMAvatarCallArtwork: View {
    @ObservedObject var viewModel: ChatViewModel
    let fullLength: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artwork: UIImage? {
        LAMAvatarCallArt.image(for: viewModel.activeAgent, fullLength: fullLength)
    }

    var body: some View {
        ZStack {
            if let artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                GeometryReader { geo in
                    let size = min(geo.size.width, geo.size.height)
                    Image(systemName: viewModel.activeAgent.iconName)
                        .font(.system(size: size * 0.34, weight: .medium))
                        .foregroundColor(viewModel.activeAgent.themeColor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(viewModel.activeAgent.themeColor.opacity(0.12), in: Circle())
            }
        }
        // Actual speech state drives this subtle animation, not an endlessly
        // running fake lip-sync. Full-body animation assets can be added later.
        .scaleEffect(!reduceMotion && viewModel.isSpeaking ? 1.025 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: viewModel.isSpeaking)
        .accessibilityHidden(true)
    }
}

@available(iOS 15.5, *)
@MainActor
private struct LAMAvatarPiPContent: View {
    @ObservedObject var viewModel: ChatViewModel
    var body: some View {
        VStack(spacing: 4) {
            LAMAvatarCallArtwork(viewModel: viewModel, fullLength: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if viewModel.isVoiceMicrophoneMuted {
                Image(systemName: "mic.slash.fill")
                    .foregroundColor(.secondary)
                    .padding(.bottom, 6)
            }
        }
        .padding(8)
        .background(Color(uiColor: .systemBackground))
    }
}

/// The source view is in the actual avatar layout, so AVKit can animate from
/// the visible avatar into the system-owned floating window.
@available(iOS 15.5, *)
@MainActor
private struct LAMAvatarPiPSource: UIViewRepresentable {
    @ObservedObject var viewModel: ChatViewModel
    let fullLength: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class SourceView: UIView {
        var onAttach: ((UIView) -> Void)?
        private let artwork = UIImageView()
        private var usesSymbol = false
        private var isSpeaking = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            clipsToBounds = true
            artwork.contentMode = .scaleAspectFit
            addSubview(artwork)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { onAttach?(self) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let inset = usesSymbol ? min(bounds.width, bounds.height) * 0.30 : 0
            artwork.bounds = CGRect(origin: .zero, size: bounds.insetBy(dx: inset, dy: inset).size)
            artwork.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        func render(image: UIImage?, agent: AgentType, speaking: Bool, reduceMotion: Bool) {
            let fallback = image == nil
            if usesSymbol != fallback { usesSymbol = fallback; setNeedsLayout() }
            artwork.image = image ?? UIImage(systemName: agent.iconName)
            artwork.tintColor = agent.uiColor
            backgroundColor = fallback ? agent.uiColor.withAlphaComponent(0.10) : .clear
            if isSpeaking != speaking || reduceMotion {
                isSpeaking = speaking
                UIView.animate(withDuration: reduceMotion ? 0 : 0.18) {
                    self.artwork.transform = speaking && !reduceMotion
                        ? CGAffineTransform(scaleX: 1.025, y: 1.025) : .identity
                }
            }
        }
    }

    func makeUIView(context: Context) -> SourceView {
        SourceView(frame: .zero)
    }

    func updateUIView(_ uiView: SourceView, context: Context) {
        uiView.render(image: LAMAvatarCallArt.image(for: viewModel.activeAgent, fullLength: fullLength),
                      agent: viewModel.activeAgent, speaking: viewModel.isSpeaking, reduceMotion: reduceMotion)
        uiView.onAttach = { [weak viewModel] source in
            guard let viewModel, viewModel.isAvatarCallActive else { return }
            viewModel.avatarPiP.prepare(source: source, viewModel: viewModel)
        }
        if uiView.window != nil { uiView.onAttach?(uiView) }
    }
}

/// A real AVKit video-call PiP controller; no custom overlay above other apps,
/// no camera or background sound workaround. iOS owns the window and edge tab.
@available(iOS 15.5, *)
@MainActor
final class LAMAvatarPictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    private var controller: AVPictureInPictureController?
    private weak var source: UIView?
    private weak var viewModel: ChatViewModel?
    private var restoring = false

    var isActive: Bool { controller?.isPictureInPictureActive == true }
    var hasConfiguredSource: Bool { controller != nil }

    func prepare(source: UIView, viewModel: ChatViewModel) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              viewModel.isAvatarCallActive else { return }
        if self.source === source, controller != nil { return }
        if isActive { return }
        stop()
        self.source = source
        self.viewModel = viewModel
        let video = AVPictureInPictureVideoCallViewController()
        video.preferredContentSize = CGSize(width: 240, height: 400)
        let host = UIHostingController(rootView: LAMAvatarPiPContent(viewModel: viewModel))
        video.addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        video.view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: video.view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: video.view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: video.view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: video.view.bottomAnchor)
        ])
        host.didMove(toParent: video)
        let contentSource = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: source, contentViewController: video
        )
        let next = AVPictureInPictureController(contentSource: contentSource)
        next.delegate = self
        next.canStartPictureInPictureAutomaticallyFromInline = true
        controller = next
    }

    @discardableResult
    func start() -> Bool {
        guard viewModel?.isAvatarCallActive == true, let controller,
              controller.isPictureInPicturePossible else { return false }
        if !controller.isPictureInPictureActive { controller.startPictureInPicture() }
        return true
    }

    func stop() {
        let old = controller
        controller = nil
        source = nil
        viewModel = nil
        restoring = false
        old?.delegate = nil
        old?.canStartPictureInPictureAutomaticallyFromInline = false
        if old?.isPictureInPictureActive == true { old?.stopPictureInPicture() }
        old?.contentSource = nil
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard controller === pictureInPictureController else { return }
        restoring = false
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        guard controller === pictureInPictureController else { return }
        if UIApplication.shared.applicationState == .background {
            viewModel?.stopVoiceConversation()
        } else {
            viewModel?.avatarPiPError = true
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        guard controller === pictureInPictureController,
              let viewModel, viewModel.isAvatarCallActive else {
            completionHandler(false)
            return
        }
        restoring = true
        viewModel.isAvatarCallExpanded = true
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard controller === pictureInPictureController else { return }
        let wasRestoring = restoring
        restoring = false
        // The system can stow the PiP window at an edge without stopping it.
        // An actual dismissal while away must not leave the microphone running.
        if !wasRestoring && UIApplication.shared.applicationState == .background {
            viewModel?.stopVoiceConversation()
        }
    }
}
