import SwiftUI
import StoreKit
import CryptoKit
import Foundation
import Network
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Darwin
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Vue racine de SarahIA orientée stabilité.
///
/// Aucune couche décorative ne doit pouvoir intercepter les touches du chat.
/// Le tiroir et le mode vocal existent uniquement lorsqu'ils sont réellement
/// visibles. L'animation de lancement est purement visuelle et non interactive.
@available(iOS 16.2, *)
public struct ContentView: View {
    @StateObject private var viewModel = ChatViewModel()
    @ObservedObject private var siriNavigation = LAMSiriNavigation.shared
    @State private var siriCover: SiriCover?

    private enum SiriCover: String, Identifiable {
        case piano, connections, skills
        var id: String { rawValue }
    }
    @State private var isShowingSettings = false
    @State private var didRequestVoiceTestFromSettings = false
    @State private var didRequestTranslationFromSettings = false
    @State private var drawerDragProgress: CGFloat?
    @State private var drawerDragOrigin: CGFloat = 0
    @State private var drawerLastTranslation: CGFloat = 0
    @StateObject private var engine = SarahEnginePackInstaller.shared
    @State private var showEngineInstaller = false
    @State private var openedWatchNotification = false
    @State private var isShowingStartupAnimation = true
    @State private var didScheduleStartupDismissal = false
    @State private var startupEngineDecisionResolved = false
    @State private var showAppearancePrompt = false
    @State private var interruptedAppearanceLaunch = false
    @AppStorage(LAMAppearance.storageKey) private var appearance = ""
    private let showsAppearanceOnLaunch: Bool
    private let existingInstallation: Bool

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.layoutDirection) private var layoutDirection
    private var drawerOpeningSign: CGFloat { layoutDirection == .rightToLeft ? -1 : 1 }
    @State private var reviewRequestTask: Task<Void, Never>?
    @AppStorage("lam.review.firstUse") private var reviewFirstUse = 0.0
    @AppStorage("lam.review.lastAttempt") private var reviewLastAttempt = 0.0
    @AppStorage("lam.review.lastVersion") private var reviewLastVersion = ""

    public init() { self.init(showsAppearanceOnLaunch: false, existingInstallation: true) }

    init(showsAppearanceOnLaunch: Bool, existingInstallation: Bool) {
        self.showsAppearanceOnLaunch = showsAppearanceOnLaunch
        self.existingInstallation = existingInstallation
    }

    private func presentPendingEngineProgress() {
        guard AppDelegate.consumeEngineProgressPresentation() else { return }
        engine.refreshInstallationStatus()
        showAppearancePrompt = false
        showEngineInstaller = true
    }

    public var body: some View {
        GeometryReader { geo in
            let sidebarWidth = min(
                CGFloat(360),
                max(CGFloat(278), geo.size.width * 0.84)
            )

            let drawerProgress = drawerDragProgress ?? viewModel.drawerProgress
            ZStack(alignment: .leading) {
                ChatScreenView(
                    viewModel: viewModel,
                    isShowingSettings: $isShowingSettings
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Keep accessibility on the real foreground, not Chat behind its startup cover.
                .accessibilityHidden(!startupEngineDecisionResolved || showEngineInstaller)
                .zIndex(0)

                if drawerDragProgress != nil || viewModel.isDrawerOpen || drawerProgress > 0 {
                    drawerOverlay(progress: drawerProgress)
                        .allowsHitTesting(viewModel.isDrawerOpen && drawerDragProgress == nil)
                        .transition(.opacity)
                        .zIndex(30)

                    SidebarView(
                        viewModel: viewModel,
                        isShowingSettings: $isShowingSettings
                    )
                    .frame(width: sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .background(LAMInterfaceColors.background)
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
                    .offset(x: -drawerOpeningSign * sidebarWidth * (1 - drawerProgress))
                    .allowsHitTesting(viewModel.isDrawerOpen && drawerDragProgress == nil)
                    .accessibilityHidden(!viewModel.isDrawerOpen || drawerDragProgress != nil)
                    .transition(.offset(x: -drawerOpeningSign * sidebarWidth))
                    .zIndex(31)
                }

                if isShowingStartupAnimation {
                    SarahStartupAnimationView()
                        .allowsHitTesting(false)
                        .zIndex(100)
                        .transition(.opacity)
                }


            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ConversationDrawerPanHost(
                enabled: canDragConversationDrawer,
                drawerIsOpen: viewModel.isDrawerOpen,
                openingSign: drawerOpeningSign,
                onPan: { state, translation, velocity in
                    updateDrawerDrag(state, translation: translation, velocity: velocity, width: sidebarWidth)
                }
            ))
        }
        .background(LAMInterfaceColors.background.ignoresSafeArea())
        .lamAppearancePrompt(isPresented: $showAppearancePrompt)
        .onChange(of: canDragConversationDrawer) { enabled in
            if !enabled, drawerDragProgress != nil { settleDrawer(open: drawerDragOrigin == 1) }
        }
        .sheet(isPresented: $viewModel.isShowingVoiceOrbModal, onDismiss: openSiriDestination) {
            voiceSheetContent
        }
        .fullScreenCover(isPresented: $isShowingSettings, onDismiss: {
            if didRequestTranslationFromSettings {
                didRequestTranslationFromSettings = false
                NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
            } else if didRequestVoiceTestFromSettings {
                didRequestVoiceTestFromSettings = false
                viewModel.requestVoiceModeFromButton()
            }
            openSiriDestination()
        }) {
            LAMAppearancePresentation {
                SettingsView(viewModel: viewModel, onTestVoice: {
                    didRequestVoiceTestFromSettings = true
                    isShowingSettings = false
                }, onOpenTranslateLive: {
                    // Wait for this entire cover to dismiss, not just its nested Skills page.
                    didRequestTranslationFromSettings = true
                    isShowingSettings = false
                })
            }
        }
        .fullScreenCover(isPresented: $showEngineInstaller, onDismiss: openSiriDestination) {
            SarahEngineInstallerView(engine: engine)
        }
        .fullScreenCover(item: $siriCover, onDismiss: openSiriDestination) { cover in
            siriCoverContent(cover)
        }
        .onAppear(perform: openSiriDestination)
        .onChange(of: siriNavigation.pending) { _ in openSiriDestination() }
        .onChange(of: startupEngineDecisionResolved) { _ in openSiriDestination() }
        .onChange(of: scenePhase) { _ in openSiriDestination() }
        .onReceive(NotificationCenter.default.publisher(for: .sarahPresentLiveTranslation)) { notice in
            interruptedAppearanceLaunch = true
            showAppearancePrompt = false
            guard notice.userInfo?["watchNotificationTap"] as? Bool == true else { return }
            openedWatchNotification = true
            showEngineInstaller = false
            isShowingSettings = false
            viewModel.closeDrawer()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.engineProgressNotification)) { _ in
            presentPendingEngineProgress()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SarahEngineInstallRequested"))) { _ in
            engine.refreshInstallationStatus()
            if !engine.isInstalled && !LiveTranslationSession.shared.isActive {
                showAppearancePrompt = false
                showEngineInstaller = true
            }
        }
        .onChange(of: viewModel.isGeneratingResponse) { isGenerating in
            reviewRequestTask?.cancel()
            guard !isGenerating else { return }
            scheduleReviewAfterCompletedResponse()
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { reviewRequestTask?.cancel() }
        }
        .onDisappear { reviewRequestTask?.cancel() }
        .onAppear {
            presentPendingEngineProgress()
            if reviewFirstUse == 0 { reviewFirstUse = Date().timeIntervalSince1970 }

            // Toujours repartir d'un état visuel interactif et déterministe.
            viewModel.isDrawerOpen = false
            viewModel.drawerProgress = 0
            viewModel.isShowingVoiceOrbModal = false
            isShowingSettings = false

            guard !didScheduleStartupDismissal else { return }
            didScheduleStartupDismissal = true

            // L'intro reprend l'ancien écran Sarah, mais elle n'a jamais le droit
            // de participer au hit testing. Elle disparaît rapidement après le rendu.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                withAnimation(.easeOut(duration: 0.32)) {
                    isShowingStartupAnimation = false
                }
            }

            // Prépare le modèle Whisper après le premier rendu. Le chargement reste
            // entièrement hors du thread principal afin que le premier appui sur le
            // mode vocal ouvre l'interface immédiatement.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.35) {
                // Do not keep a second inference context in RAM while the chat loads.
                if siriNavigation.pending == nil && !openedWatchNotification && !interruptedAppearanceLaunch &&
                    !showEngineInstaller && !isShowingSettings && !viewModel.isShowingVoiceOrbModal &&
                    !LiveTranslationSession.shared.isActive {
                    if showsAppearanceOnLaunch {
                        switch LAMAppearance.startup(existingInstallation: existingInstallation, stored: appearance) {
                        case .installer: showEngineInstaller = true
                        case .prompt: showAppearancePrompt = true
                        case .none: if !engine.isInstalled { showEngineInstaller = true }
                        }
                    } else if LAMAppearance(rawValue: appearance) != nil && !engine.isInstalled {
                        showEngineInstaller = true
                    }
                }
                startupEngineDecisionResolved = true
                // Réutilise les langues système téléchargées ; prépare autrement le secours local.
                TranslationEngine.shared.prepareOfflinePacks(for: ["he", "fr", "en"])
            }
        }
        // La voix continue fonctionne dans le mini-orbe tant que l'application
        // reste au premier plan. En arrière-plan on rend le micro à iOS.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            didRequestVoiceTestFromSettings = false
            didRequestTranslationFromSettings = false
            viewModel.isShowingVoiceOrbModal = false
            if viewModel.isContinuousConversationActive {
                viewModel.stopVoiceConversation()
            }
        }
        .onChange(of: isShowingSettings) { isPresented in
            if isPresented {
                viewModel.closeDrawer()
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSNotification.Name("SarahOpenDeepLink")
            )
        ) { notification in
            guard let host = notification.object as? String else { return }
            interruptedAppearanceLaunch = true
            showAppearancePrompt = false

            switch host {
            case "chat":
                viewModel.stopVoiceConversation()
                viewModel.isShowingVoiceOrbModal = false
                viewModel.closeDrawer()
            default:
                break
            }
        }
    }

    @MainActor
    private func openSiriDestination() {
        guard scenePhase == .active, startupEngineDecisionResolved,
              let pending = siriNavigation.pending else { return }
        if isShowingSettings { isShowingSettings = false; return }
        if showEngineInstaller { showEngineInstaller = false; return }
        if siriCover != nil { siriCover = nil; return }
        if viewModel.isShowingVoiceOrbModal {
            if pending == .voice { _ = siriNavigation.take(); return }
            viewModel.stopVoiceConversation()
            viewModel.isShowingVoiceOrbModal = false
            return
        }
        guard let route = siriNavigation.take() else { return }
        interruptedAppearanceLaunch = true
        showAppearancePrompt = false
        viewModel.closeDrawer()
        switch route {
        case .translate:
            NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
        case .piano: siriCover = .piano
        case .voice: viewModel.requestVoiceModeFromButton()
        case .agent(let agent):
            viewModel.isShowingBureau = false
            viewModel.activeAgent = agent.agentType
        case .tool(let tool):
            switch tool {
            case .vision: viewModel.isShowingBureau = true
            case .chat: viewModel.isShowingBureau = false
            case .studio:
                viewModel.activeAgent = .raphael
                viewModel.isShowingVAICodingStudio = true
            case .photoText:
                NotificationCenter.default.post(name: .lamSiriOpenPhotoText, object: nil)
            case .image, .music:
                // Keep an existing draft. Neither action runs until the user presses Send.
                viewModel.isShowingBureau = false
                if viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    viewModel.inputText = tool == .image ? "Génère une image de " : "Compose une musique "
                }
            case .connections: siriCover = .connections
            case .skills: siriCover = .skills
            case .settings: isShowingSettings = true
            case .engine:
                engine.refreshInstallationStatus()
                showEngineInstaller = true
            }
        }
    }

    private func siriCoverContent(_ cover: SiriCover) -> some View {
        NavigationView {
            Group {
                switch cover {
                case .piano: LAMSiriPhonePianoView()
                case .connections: ConnectionsSettingsView()
                case .skills:
                    SkillsSettingsView(openTranslateLive: { siriNavigation.request(.translate) },
                                       openWebsiteStudio: { siriNavigation.request(.tool(.studio)) })
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { siriCover = nil }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @MainActor
    private func scheduleReviewAfterCompletedResponse() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard reviewSceneIfIdle() != nil, reviewIsDue(version: version) else { return }
        reviewRequestTask = Task { @MainActor in
            // Do not interrupt the user at the instant a reply arrives.
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            guard !Task.isCancelled,
                  reviewIsDue(version: version),
                  let scene = reviewSceneIfIdle() else { return }
            // StoreKit does not report whether it actually showed the prompt.
            reviewLastVersion = version
            reviewLastAttempt = Date().timeIntervalSince1970
            if #available(iOS 18.0, *) {
                AppStore.requestReview(in: scene)
            } else {
                SKStoreReviewController.requestReview(in: scene)
            }
        }
    }

    private func reviewIsDue(version: String) -> Bool {
        let now = Date().timeIntervalSince1970
        let day: TimeInterval = 86_400
        return reviewFirstUse > 0 && now - reviewFirstUse >= 14 * day
            && !version.isEmpty && version != reviewLastVersion
            && (reviewLastAttempt == 0 || now - reviewLastAttempt >= 180 * day)
    }

    @MainActor
    private func reviewSceneIfIdle() -> UIWindowScene? {
        guard scenePhase == .active, !isShowingStartupAnimation,
              !isShowingSettings, !showEngineInstaller, !didRequestVoiceTestFromSettings,
              !viewModel.isDrawerOpen, drawerDragProgress == nil,
              !viewModel.isShowingBureau, !viewModel.isSearchActive,
              !viewModel.isShowingVAICodingStudio, !viewModel.isShowingWebsiteBuilder,
              !viewModel.isShowingVoiceOrbModal, !viewModel.isContinuousConversationActive,
              !viewModel.isMicRunning, !viewModel.isSpeaking, viewModel.voiceStatus == .idle,
              !viewModel.isGeneratingResponse, !LiveTranslationSession.shared.isActive else { return nil }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        guard scenes.count == 1, let scene = scenes.first,
              let window = scene.windows.first(where: { $0.isKeyWindow }),
              let root = window.rootViewController as? UIHostingController<ContentView>,
              root.presentedViewController == nil,
              root.viewIfLoaded?.window === window,
              !window.hasReviewBlockingInput else { return nil }
        return scene
    }

    @ViewBuilder
    private var voiceSheetContent: some View {
        if #available(iOS 16.0, *) {
            VoiceSheetDetentHost(
                viewModel: viewModel,
                onOpenMenu: {
                    viewModel.isShowingVoiceOrbModal = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        viewModel.openDrawer()
                    }
                },
                onOpenSettings: {
                    viewModel.isShowingVoiceOrbModal = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        isShowingSettings = true
                    }
                }
            )
        } else {
            VoiceOrbModalView(
                viewModel: viewModel,
                onOpenMenu: {
                    viewModel.isShowingVoiceOrbModal = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        viewModel.openDrawer()
                    }
                },
                onOpenSettings: {
                    viewModel.isShowingVoiceOrbModal = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        isShowingSettings = true
                    }
                }
            )
        }
    }

    private var canDragConversationDrawer: Bool {
        scenePhase == .active && !isShowingStartupAnimation &&
        !viewModel.isShowingBureau && !isShowingSettings && !showEngineInstaller && !showAppearancePrompt &&
        !viewModel.isShowingVoiceOrbModal && !viewModel.isShowingVAICodingStudio &&
        !viewModel.isShowingWebsiteBuilder && !LiveTranslationSession.shared.isActive
    }

    private func drawerOverlay(progress: CGFloat) -> some View {
        Color.black
            .opacity(Double(progress) * 0.40)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .accessibilityHidden(true)
            .onTapGesture {
                viewModel.closeDrawer()
            }
    }

    private func updateDrawerDrag(_ state: UIGestureRecognizer.State, translation: CGFloat,
                                  velocity: CGFloat, width: CGFloat) {
        switch state {
        case .began:
            guard canDragConversationDrawer else { return }
            drawerDragOrigin = viewModel.isDrawerOpen ? 1 : 0
            drawerLastTranslation = translation
            drawerDragProgress = ConversationDrawerGestureMath.progress(
                from: drawerDragOrigin, translation: translation, width: width
            )
        case .changed:
            guard let current = drawerDragProgress else { return }
            guard canDragConversationDrawer else { settleDrawer(open: drawerDragOrigin == 1); return }
            // Incréments signés : en butée, repartir dans l'autre sens ne demande pas de lever le doigt.
            drawerDragProgress = ConversationDrawerGestureMath.progress(
                from: current, translation: translation - drawerLastTranslation, width: width
            )
            drawerLastTranslation = translation
        case .ended:
            guard let current = drawerDragProgress else { return }
            guard canDragConversationDrawer else { settleDrawer(open: drawerDragOrigin == 1); return }
            let open = ConversationDrawerGestureMath.shouldOpen(
                from: current, translation: translation - drawerLastTranslation, velocity: velocity,
                width: width, cancelled: false
            )
            settleDrawer(open: open)
        case .cancelled, .failed:
            guard drawerDragProgress != nil else { return }
            settleDrawer(open: drawerDragOrigin == 1)
        default:
            break
        }
    }

    private func settleDrawer(open: Bool) {
        if open && !viewModel.isDrawerOpen { KeyboardObserver.shared.dismiss() }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            viewModel.isDrawerOpen = open
            viewModel.drawerProgress = open ? 1 : 0
            drawerDragProgress = nil
            drawerLastTranslation = 0
        }
    }
}

// MARK: - Conversation drawer gesture math
enum ConversationDrawerGestureMath {
    enum InitialMotion: Equatable { case waiting, begin, reject }

    static func initialMotion(horizontal: CGFloat, vertical: CGFloat, open: Bool) -> InitialMotion {
        let horizontalDistance = abs(horizontal)
        let verticalDistance = abs(vertical)
        let opensInRequestedDirection = open ? horizontal < 0 : horizontal > 0
        if horizontalDistance >= 5, horizontalDistance > 1.5 * verticalDistance {
            return opensInRequestedDirection ? .begin : .reject
        }
        // Un petit tremblement ne compte pas comme un geste ou un défilement.
        if verticalDistance >= 5 && verticalDistance >= horizontalDistance { return .reject }
        if max(horizontalDistance, verticalDistance) >= 9 { return .reject }
        return .waiting
    }

    static func canBegin(horizontal: CGFloat, vertical: CGFloat, open: Bool) -> Bool {
        initialMotion(horizontal: horizontal, vertical: vertical, open: open) == .begin
    }

    static func progress(from origin: CGFloat, translation: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return origin }
        return min(1, max(0, origin + translation / width))
    }

    static func shouldOpen(from origin: CGFloat, translation: CGFloat, velocity: CGFloat,
                           width: CGFloat, cancelled: Bool) -> Bool {
        guard !cancelled else { return origin >= 0.5 }
        let usefulVelocity = min(1_200, max(-1_200, velocity))
        let predictedTranslation = translation + usefulVelocity * 0.12
        return progress(from: origin, translation: predictedTranslation, width: width) >= 0.5
    }
}
// MARK: - End conversation drawer gesture math

/// A direction-filtered observer on the current Chat window. The SwiftUI host
/// remains non-interactive, so it never sits on top of the list or its buttons.
private struct ConversationDrawerPanHost: UIViewRepresentable {
    let enabled: Bool
    let drawerIsOpen: Bool
    let openingSign: CGFloat
    let onPan: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> PanAnchor { PanAnchor(frame: .zero) }

    func updateUIView(_ view: PanAnchor, context: Context) {
        view.enabled = enabled
        view.drawerIsOpen = drawerIsOpen
        view.openingSign = openingSign
        view.onPan = onPan
    }

    static func dismantleUIView(_ view: PanAnchor, coordinator: ()) {
        view.detach()
    }

    final class PanAnchor: UIView, UIGestureRecognizerDelegate {
        var enabled = false
        var drawerIsOpen = false
        var openingSign: CGFloat = 1
        var onPan: ((UIGestureRecognizer.State, CGFloat, CGFloat) -> Void)?
        private weak var attachedWindow: UIWindow?
        private lazy var pan: DrawerPanRecognizer = {
            let recognizer = DrawerPanRecognizer(target: self, action: #selector(handlePan(_:)))
            recognizer.delegate = self
            return recognizer
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard attachedWindow !== window else { return }
            detach()
            if let window {
                window.addGestureRecognizer(pan)
                attachedWindow = window
            }
        }

        func detach() {
            attachedWindow?.removeGestureRecognizer(pan)
            attachedWindow = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard enabled, let attachedWindow, attachedWindow.rootViewController?.presentedViewController == nil,
                  bounds.contains(touch.location(in: self)) else { return false }
            pan.drawerIsOpen = drawerIsOpen
            pan.openingSign = openingSign
            var target = touch.view
            while let view = target {
                if view is UIControl || view is UITextView || view is UITextField { return false }
                if view === attachedWindow { break }
                target = view.superview
            }
            return true
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            enabled && attachedWindow != nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        @objc private func handlePan(_ recognizer: DrawerPanRecognizer) {
            guard attachedWindow != nil else { return }
            onPan?(recognizer.state, recognizer.horizontalTranslation, recognizer.horizontalVelocity)
        }
    }

    /// UIKit's standard pan has a private activation distance. Start this one at
    /// the first clear five-point horizontal movement, independently of release.
    final class DrawerPanRecognizer: UIGestureRecognizer {
        var drawerIsOpen = false
        var openingSign: CGFloat = 1
        private(set) var horizontalTranslation: CGFloat = 0
        private(set) var horizontalVelocity: CGFloat = 0
        private weak var trackedTouch: UITouch?
        private var start: CGPoint = .zero
        private var lastTimestamp: TimeInterval = 0

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            guard trackedTouch == nil, touches.count == 1, let touch = touches.first, let host = view else {
                state = state == .possible ? .failed : .cancelled
                return
            }
            trackedTouch = touch
            start = touch.location(in: host)
            lastTimestamp = touch.timestamp
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesMoved(touches, with: event)
            guard let touch = trackedTouch, touches.contains(touch), let host = view else { return }
            let point = touch.location(in: host)
            updateSample(point: point, time: touch.timestamp)
            switch state {
            case .possible:
                switch ConversationDrawerGestureMath.initialMotion(
                    horizontal: horizontalTranslation, vertical: point.y - start.y, open: drawerIsOpen
                ) {
                case .waiting: break
                case .begin: state = .began
                case .reject: state = .failed
                }
            case .began, .changed:
                state = .changed
            default: break
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesEnded(touches, with: event)
            guard let touch = trackedTouch, touches.contains(touch), let host = view else { return }
            guard state == .began || state == .changed else { state = .failed; return }
            let point = touch.location(in: host)
            if (point.x - start.x) * openingSign != horizontalTranslation {
                updateSample(point: point, time: touch.timestamp)
            } else if touch.timestamp - lastTimestamp > 0.08 {
                horizontalVelocity = 0
            }
            state = .ended
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesCancelled(touches, with: event)
            state = state == .possible ? .failed : .cancelled
        }

        override func reset() {
            super.reset()
            trackedTouch = nil
            horizontalTranslation = 0
            horizontalVelocity = 0
            lastTimestamp = 0
        }

        private func updateSample(point: CGPoint, time: TimeInterval) {
            let translation = (point.x - start.x) * openingSign
            let elapsed = time - lastTimestamp
            if elapsed > 0 {
                horizontalVelocity = (translation - horizontalTranslation) / CGFloat(elapsed)
            }
            horizontalTranslation = translation
            lastTimestamp = time
        }
    }
}

private extension UIView {
    var hasReviewBlockingInput: Bool {
        (isFirstResponder && conforms(to: UIKeyInput.self))
            || subviews.contains(where: { $0.hasReviewBlockingInput })
    }
}

/// Hôte du mode vocal moderne. La feuille reste grande ; un glissement vers le bas
/// la ferme visuellement sans couper la conversation. Le petit orbe apparaît alors
/// au-dessus du véritable composer du chat.
@available(iOS 16.2, *)
private struct VoiceSheetDetentHost: View {
    @ObservedObject var viewModel: ChatViewModel
    let onOpenMenu: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VoiceOrbModalView(
            viewModel: viewModel,
            onOpenMenu: onOpenMenu,
            onOpenSettings: onOpenSettings
        )
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// Animation d'ouverture légère inspirée de l'ancien écran "Sarah".
/// Important : cette vue est décorative uniquement et ne peut jamais bloquer
/// un Button, Menu ou TextField placé derrière elle.
@available(iOS 15.0, *)
private struct SarahStartupAnimationView: View {
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black

            RadialGradient(
                colors: [
                    Color.cyan.opacity(appeared ? 0.20 : 0.04),
                    Color.blue.opacity(appeared ? 0.08 : 0.02),
                    Color.clear
                ],
                center: .center,
                startRadius: 4,
                endRadius: 280
            )

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.cyan.opacity(appeared ? 0.32 : 0.06), lineWidth: 1)
                        .frame(width: 78, height: 78)
                        .scaleEffect(appeared ? 1.0 : 0.72)

                    Circle()
                        .fill(Color.cyan.opacity(appeared ? 0.09 : 0.02))
                        .frame(width: 58, height: 58)

                    Image(systemName: "sparkles")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(.white)
                }

                Text("Sarah")
                    .font(.system(size: 39, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundColor(.white)
                    .shadow(color: Color.cyan.opacity(appeared ? 0.46 : 0), radius: 18)
            }
            .scaleEffect(appeared ? 1.0 : 0.92)
            .opacity(appeared ? 1.0 : 0.08)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeOut(duration: 0.52)) {
                appeared = true
            }
        }
    }
}


// Sarah Engine v0.1.1: only model data is downloaded. All native runtime code stays in the signed app.
// Keep the retry policy independent of the UI and URLSession delegate ordering.
private enum SarahPackCopy {
    private static var selectedLocale: Locale {
        let selection = UserDefaults.standard.string(forKey: LAMAppLanguage.storageKey) ?? LAMAppLanguage.system.rawValue
        if let identifier = LAMAppLanguage(rawValue: selection)?.localization { return Locale(identifier: identifier) }
        return Locale(identifier: Bundle.main.preferredLocalizations.first ?? Locale.current.identifier)
    }

    static func text(_ key: String, locale: Locale? = nil) -> String {
        let lookup = "pack." + key
        let localized = LAMAppLanguage.text(lookup, locale: locale ?? selectedLocale)
        return localized == lookup ? key : localized
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        let locale = selectedLocale
        return String(format: text(key, locale: locale), locale: locale, arguments: arguments)
    }
}

private enum SarahPackRetry {
    enum Next: Equatable { case freshURL, onReturn, showError }

    static func next(resumed: Bool, alreadyRetried: Bool, status: Int?, errorCode: URLError.Code?) -> Next {
        if let status {
            if resumed && !alreadyRetried && [401, 403, 404, 410, 416].contains(status) { return .freshURL }
            return .showError
        }
        switch errorCode {
        case .networkConnectionLost, .notConnectedToInternet, .timedOut, .backgroundSessionWasDisconnected, .cancelled:
            return .onReturn
        default:
            return resumed && !alreadyRetried ? .freshURL : .showError
        }
    }

    static func shouldTryBackup(status: Int?, errorCode: URLError.Code?) -> Bool {
        if let status { return [403, 404, 408, 410, 429].contains(status) || (500...599).contains(status) }
        switch errorCode {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    static func shouldCheckFirstByte(networkAvailable: Bool, bytes: Int64, running: Bool) -> Bool {
        networkAvailable && bytes == 0 && running
    }

    static func hasHTTPFailure(_ status: Int?) -> Bool {
        guard let status else { return false }
        return !(200...299).contains(status)
    }
}

final class SarahEnginePackInstaller: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = SarahEnginePackInstaller()
    struct Asset {
        let name: String
        let size: Int64
        let sha: String
    }
    private static let release = "https://github.com/200012Yoel/Sarah-Engine-pack/releases/download/ios-models-v0.1.1-46474537005-1/"
    static let liteChat = Asset(name: "qwen2.5-0.5b-instruct-q4_k_m.gguf", size: 491400032, sha: "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db")
    static let standardChat = Asset(name: "qwen2.5-1.5b-instruct-q4_k_m.gguf", size: 1117320736, sha: "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e")
    static let liteSpeech = Asset(name: "ggml-base-q5_1.bin", size: 59707625, sha: "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898")
    static let standardSpeech = Asset(name: "ggml-small-q5_1.bin", size: 190085487, sha: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb")
    static var memory: UInt64 { ProcessInfo.processInfo.physicalMemory }
    static let deviceIdentifier: String = {
        #if targetEnvironment(simulator)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        #endif
        var system = utsname()
        guard uname(&system) == 0 else { return "" }
        return withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()
    private struct DeviceProfile: Decodable {
        let name: String
        let contextTokens: Int
        let chatFile: String
        let chatURL: String
        let chatBytes: Int64
        let chatSHA256: String
    }
    private struct DeviceCatalog: Decodable {
        let schemaVersion: Int
        let profiles: [String: DeviceProfile]
    }
    private static let deviceNames: [String: String] = [
        "iPhone8,1": "iPhone 6s", "iPhone8,2": "iPhone 6s Plus",
        "iPhone8,4": "iPhone SE (1re génération)",
        "iPhone9,1": "iPhone 7", "iPhone9,3": "iPhone 7",
        "iPhone9,2": "iPhone 7 Plus", "iPhone9,4": "iPhone 7 Plus",
        "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8",
        "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
        "iPhone10,3": "iPhone X", "iPhone10,6": "iPhone X",
        "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2e génération)",
        "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
        "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,6": "iPhone SE (3e génération)",
        "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e", "iPhone18,1": "iPhone 17 Pro",
        "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17",
        "iPhone18,4": "iPhone Air"
    ]
    private static let catalog: DeviceCatalog? = {
        guard let url = Bundle.main.url(forResource: "ios-device-packs-v2", withExtension: "json", subdirectory: "SarahEngine"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(DeviceCatalog.self, from: data),
              decoded.schemaVersion == 2 else { return nil }
        return decoded
    }()
    private static var deviceProfile: DeviceProfile? {
        guard let profile = catalog?.profiles[deviceIdentifier],
              profile.name == deviceNames[deviceIdentifier],
              profile.chatFile == standardChat.name,
              profile.chatSHA256 == standardChat.sha,
              profile.chatBytes == standardChat.size,
              profile.chatURL == release + standardChat.name else { return nil }
        return profile
    }
    static var detectedDeviceName: String {
        if let name = deviceNames[deviceIdentifier] { return name }
        if deviceIdentifier.hasPrefix("iPhone") { return "iPhone (\(deviceIdentifier))" }
        return SarahPackCopy.text("Appareil non identifié")
    }

    // A known phone still needs the required RAM. An unknown identifier never
    // borrows the name of a different iPhone or downloads the largest pack.
    static func packTier(identifier: String, memory: UInt64) -> String {
        if identifier.hasPrefix("iPhone8,") || identifier.hasPrefix("iPhone9,") ||
           identifier.hasPrefix("iPhone10,") || memory < 3_000_000_000 { return "Legacy" }
        guard deviceNames[identifier] != nil, memory >= 5_200_000_000 else { return "Lite" }
        return memory >= 7 * 1024 * 1024 * 1024 ? "Performance" : "Compact"
    }
    static var tier: String { packTier(identifier: deviceIdentifier, memory: memory) }
    static var contextTokens: Int {
        let safe = tier == "Performance" ? 4096 : (tier == "Lite" || tier == "Legacy" ? 1024 : 2048)
        return min(safe, deviceProfile?.contextTokens ?? safe)
    }
    static var packLabel: String {
        let mode = tier == "Legacy" ? SarahPackCopy.text("Intégré") : (tier == "Lite" ? SarahPackCopy.text("Léger") : (tier == "Performance" ? "Performance" : SarahPackCopy.text("Optimisé")))
        return detectedDeviceName + " · " + mode
    }
    static var textModelStatus: String {
        if bundledLiteChatURL != nil { return SarahPackCopy.text("0,5B · ultra-léger intégré") }
        let label = usesSmallDownload ? SarahPackCopy.text("0,5B · léger") : SarahPackCopy.text("1,5B · optimisé")
        return chatURL != nil ? SarahPackCopy.format("%@ · installé", label) : SarahPackCopy.format("%@ · à installer", label)
    }
    static var bundledLiteChatURL: URL? {
        guard tier == "Legacy" else { return nil }
        return LegacyBundledModel.locate()
    }
    private static var usesSmallDownload: Bool { tier == "Legacy" || tier == "Lite" }
    static var bundledSpeechURL: URL? {
        Bundle.main.url(forResource: "ggml-base", withExtension: "bin", subdirectory: "WhisperModels")
    }
    static var recommended: [Asset] {
        [usesSmallDownload ? liteChat : standardChat]
    }
    private static func downloadURL(for asset: Asset) -> URL? {
        if asset.name == standardChat.name, let profile = deviceProfile {
            return URL(string: profile.chatURL)
        }
        return URL(string: release + asset.name)
    }
    // Official Qwen mirrors, pinned to files with the same byte count and SHA-256.
    private static func backupURL(for asset: Asset) -> URL? {
        let path: String
        switch asset.name {
        case liteChat.name:
            path = "Qwen2.5-0.5B-Instruct-GGUF/resolve/9217f5db79a29953eb74d5343926648285ec7e67/"
        case standardChat.name:
            path = "Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/"
        default:
            return nil
        }
        return URL(string: "https://huggingface.co/Qwen/" + path + asset.name)
    }

    private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SarahEngine/ios-v0.1.1", isDirectory: true)
    }
    private static func installed(_ asset: Asset) -> URL? {
        let url = directory.appendingPathComponent(asset.name)
        let marker = directory.appendingPathComponent(asset.name + ".verified")
        guard (try? String(contentsOf: marker, encoding: .utf8)) == asset.sha,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.int64Value == asset.size else { return nil }
        if asset.name.hasSuffix(".gguf") {
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            guard (try? file.read(upToCount: 4)) == Data([0x47, 0x47, 0x55, 0x46]) else { return nil }
        }
        return url
    }
    static var chatURL: URL? { bundledLiteChatURL ?? installed(recommended[0]) }
    static var speechURL: URL? { bundledSpeechURL ?? installed(liteSpeech) ?? installed(standardSpeech) }
    static var ready: Bool { chatURL != nil }
    static var downloadBytes: Int64 {
        if bundledLiteChatURL != nil { return 0 }
        return recommended.filter { installed($0) == nil }.reduce(0) { $0 + $1.size }
    }
    @Published private(set) var isInstalled = SarahEnginePackInstaller.ready
    @Published private(set) var isInstalling = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var transferredBytes: Int64 = 0
    var presentationPercent: Int { isInstalled ? 100 : min(99, Int(progress * 100)) }
    @Published private(set) var status = ""
    @Published private(set) var error: String?
    static let backgroundIdentifier = "com.sarahia.engine.pack.download.v1"
    private let intentKey = "SarahEngine.background.installRequested.v1"
    private let verificationQueue = DispatchQueue(label: "com.sarahia.engine.verify", qos: .utility)
    private var active: [Int: URLSessionDownloadTask] = [:]
    private var received: [String: Int64] = [:]
    private var verifying = Set<String>()
    private var completedIDs = Set<Int>()
    private var restoring = true
    private var reconciliationInFlight = false
    private var waitingForNetwork = Set<Int>()
    private let networkMonitor = NWPathMonitor()
    private var networkAvailable: Bool?
    private var firstByteChecks: [Int: UUID] = [:]
    private var reconnectTicket: UUID?
    private var retriedOnCurrentConnection = false
    private var replaceAfterCancellation = Set<Int>()
    private var retriedFresh = Set<String>()
    private var responseErrors: [Int: Int] = [:]
    private var handoffLease: UIBackgroundTaskIdentifier = .invalid
    private var cancelled = false
    private var retryOnReturn = false
    private var verificationLease: UIBackgroundTaskIdentifier = .invalid
    private var backgroundCompletion: (() -> Void)?
    private var backgroundEventsFinished = false

    private lazy var network: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 7 * 24 * 3600
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private override init() {
        super.init()
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self else { return }
                let previous = self.networkAvailable
                self.networkAvailable = connected
                if connected {
                    for task in self.active.values { self.armFirstByteCheck(for: task) }
                    self.scheduleInterruptedDownloadRecovery()
                } else if previous != false {
                    self.reconnectTicket = nil
                    self.retriedOnCurrentConnection = false
                    // An old watchdog must not expire early on a new connection.
                    self.firstByteChecks.removeAll()
                }
                self.refresh()
            }
        }
        networkMonitor.start(queue: DispatchQueue(label: "com.sarahia.engine.connectivity", qos: .utility))
        // Reattach to system-owned downloads after a process relaunch.
        DispatchQueue.main.async { [weak self] in self?.restore() }
    }

    private static func backupKey(_ asset: Asset) -> String { "SarahEngine.backup." + asset.name }

    private func switchToBackup(_ asset: Asset) -> Bool {
        let flag = Self.backupKey(asset)
        guard Self.backupURL(for: asset) != nil, !UserDefaults.standard.bool(forKey: flag) else { return false }
        UserDefaults.standard.set(true, forKey: flag)
        // A checkpoint is tied to its source URL. Never replay it against the other host.
        UserDefaults.standard.removeObject(forKey: "SarahEngine.resume." + asset.name)
        return true
    }

    // The background session still owns live tasks. Reconcile only a completed
    // transient failure, at most once until the path goes offline again.
    private func scheduleInterruptedDownloadRecovery() {
        guard networkAvailable == true, retryOnReturn, !restoring,
              !cancelled, !Self.ready, !retriedOnCurrentConnection,
              reconnectTicket == nil, UserDefaults.standard.bool(forKey: intentKey) else { return }
        let ticket = UUID()
        reconnectTicket = ticket
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.reconnectTicket == ticket else { return }
            self.reconnectTicket = nil
            guard self.networkAvailable == true, self.retryOnReturn, !self.restoring,
                  !self.cancelled, !Self.ready, !self.retriedOnCurrentConnection,
                  UserDefaults.standard.bool(forKey: self.intentKey) else { return }
            self.retriedOnCurrentConnection = true
            self.retryOnReturn = false
            self.restore()
        }
    }

    private func armFirstByteCheck(for task: URLSessionDownloadTask) {
        let id = task.taskIdentifier
        guard networkAvailable == true, !waitingForNetwork.contains(id),
              task.countOfBytesReceived == 0, !cancelled,
              let asset = Self.asset(for: task), Self.backupURL(for: asset) != nil,
              !UserDefaults.standard.bool(forKey: Self.backupKey(asset)),
              firstByteChecks[id] == nil else { return }
        let ticket = UUID()
        firstByteChecks[id] = ticket
        // While suspended the OS still owns the URLSession transfer; this is only
        // a recovery check for an unstarted transfer when our process can run.
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            guard let self, self.firstByteChecks[id] == ticket else { return }
            self.firstByteChecks.removeValue(forKey: id)
            guard !self.cancelled, !Self.ready,
                  let current = self.active[id], !self.waitingForNetwork.contains(id),
                  UserDefaults.standard.bool(forKey: self.intentKey),
                  SarahPackRetry.shouldCheckFirstByte(networkAvailable: self.networkAvailable == true,
                      bytes: max(current.countOfBytesReceived, self.received[asset.name] ?? 0),
                      running: current.state == .running),
                  self.switchToBackup(asset) else { return }
            // Wait for didComplete before starting the replacement; never two copies.
            self.replaceAfterCancellation.insert(id)
            current.cancel()
            self.refresh()
        }
    }

    private static let resumedTag = "|resume"

    private static func asset(for task: URLSessionTask) -> Asset? {
        let description = task.taskDescription?.split(separator: "|").first.map(String.init)
        let name = description ?? task.originalRequest?.url?.lastPathComponent
        return [liteChat, standardChat, liteSpeech, standardSpeech].first { $0.name == name }
    }

    private static func prepareDirectory() throws {
        var root = directory
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: root.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
    }

    private static func staging(_ asset: Asset) -> URL {
        directory.appendingPathComponent(asset.name + ".partial")
    }

    private func restore() {
        guard !reconciliationInFlight else { return }
        reconciliationInFlight = true
        restoring = true
        if UserDefaults.standard.bool(forKey: intentKey), active.isEmpty && verifying.isEmpty {
            isInstalling = true
            status = SarahPackCopy.text("Recherche du téléchargement en cours…")
        }
        network.getAllTasks { [weak self] tasks in
            DispatchQueue.main.async {
                guard let self else { return }
                for case let task as URLSessionDownloadTask in tasks {
                    guard !self.completedIDs.contains(task.taskIdentifier),
                          let asset = Self.asset(for: task) else { continue }
                    guard !self.cancelled, !Self.ready,
                          Self.recommended.contains(where: { $0.name == asset.name }) else {
                        task.cancel()
                        continue
                    }
                    self.active[task.taskIdentifier] = task
                    self.received[asset.name] = max(self.received[asset.name] ?? 0, task.countOfBytesReceived)
                    if task.state == .suspended, UserDefaults.standard.bool(forKey: self.intentKey) {
                        task.resume()
                    }
                    self.armFirstByteCheck(for: task)
                }
                self.recoverCompletedDownloads()
                self.reconciliationInFlight = false
                self.restoring = false
                if !self.cancelled && UserDefaults.standard.bool(forKey: self.intentKey) {
                    if self.retryOnReturn && self.networkAvailable != false &&
                        UIApplication.shared.applicationState == .active {
                        self.retryOnReturn = false
                        self.error = nil
                    }
                    if self.error == nil && !self.retryOnReturn { self.startMissing() }
                }
                self.scheduleInterruptedDownloadRecovery()
                self.refresh()
                self.endHandoffLease()
                self.finishBackgroundEventsIfPossible()
            }
        }
    }

    private func recoverCompletedDownloads() {
        // The daemon may have delivered the file before a suspension or kill
        // during hashing or between the verified move and its marker write.
        for asset in Self.recommended where !Self.ready && Self.installed(asset) == nil {
            guard !active.values.contains(where: { Self.asset(for: $0)?.name == asset.name }),
                  !verifying.contains(asset.name) else { continue }
            let staged = Self.staging(asset)
            let destination = Self.directory.appendingPathComponent(asset.name)
            if FileManager.default.fileExists(atPath: staged.path) {
                verifyStaged(asset)
            } else if (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(asset.size) {
                verifyStaged(asset, recoveredDestination: destination)
            }
        }
    }

    @MainActor func install() {
        guard (!isInstalling || restoring), !Self.ready else { return }
        if error != nil && active.isEmpty && verifying.isEmpty {
            for asset in Self.recommended { UserDefaults.standard.removeObject(forKey: Self.backupKey(asset)) }
        }
        cancelled = false
        error = nil
        retryOnReturn = false
        reconnectTicket = nil
        retriedOnCurrentConnection = false
        retriedFresh.removeAll()
        UserDefaults.standard.set(true, forKey: intentKey)
        isInstalling = true
        status = SarahPackCopy.text("Préparation…")
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            SarahPackLiveProgress.shared.start(.init(percent: presentationPercent, phase: SarahPackCopy.text("Préparation…")))
        }
        #endif
        // A tap can race with the first system-task lookup. Let iOS finish
        // handing off the user's already-requested transfer if they leave immediately.
        if handoffLease == .invalid {
            handoffLease = UIApplication.shared.beginBackgroundTask(withName: "Sarah Engine download handoff") { [weak self] in
                self?.endHandoffLease()
            }
        }
        if !restoring {
            startMissing()
            refresh()
            endHandoffLease()
        }
    }

    private func endHandoffLease() {
        let lease = handoffLease
        handoffLease = .invalid
        if lease != .invalid { UIApplication.shared.endBackgroundTask(lease) }
    }

    private func startMissing() {
        guard !restoring, !cancelled, !Self.ready, UserDefaults.standard.bool(forKey: intentKey) else { return }
        do {
            try Self.prepareDirectory()
            recoverCompletedDownloads()
            let missing = Self.recommended.filter { asset in
                Self.installed(asset) == nil && !verifying.contains(asset.name) &&
                !active.values.contains { Self.asset(for: $0)?.name == asset.name }
            }
            if !missing.isEmpty {
                let free = try Self.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
                let needed = missing.reduce(Int64(0)) { $0 + $1.size }
                if let free, free < needed + 350_000_000 {
                    throw NSError(domain: "SarahEngine", code: 507, userInfo: [NSLocalizedDescriptionKey: SarahPackCopy.text("Espace libre insuffisant. Libérez du stockage puis réessayez.")])
                }
            }
            for asset in missing {
                let backup = UserDefaults.standard.bool(forKey: Self.backupKey(asset))
                guard let url = (backup ? Self.backupURL(for: asset) : nil) ?? Self.downloadURL(for: asset)
                else { throw URLError(.badURL) }
                let key = "SarahEngine.resume." + asset.name
                let resumeData = UserDefaults.standard.data(forKey: key)
                let task: URLSessionDownloadTask
                if let resumeData {
                    // Retain the last checkpoint until replaced, explicitly rejected, or installed.
                    task = network.downloadTask(withResumeData: resumeData)
                } else {
                    var request = URLRequest(url: url)
                    // The button authorizes moving this pack over Wi-Fi or mobile data.
                    request.allowsCellularAccess = true
                    request.allowsExpensiveNetworkAccess = true
                    task = network.downloadTask(with: request)
                    received[asset.name] = 0
                }
                task.taskDescription = asset.name + (resumeData == nil ? "" : Self.resumedTag)
                task.countOfBytesClientExpectsToReceive = asset.size
                active[task.taskIdentifier] = task
                task.resume()
                armFirstByteCheck(for: task)
            }
        } catch { self.error = error.localizedDescription }
    }

    @MainActor func cancel() {
        cancelled = true
        retryOnReturn = false
        reconnectTicket = nil
        endHandoffLease()
        for asset in Self.recommended {
            UserDefaults.standard.removeObject(forKey: "SarahEngine.resume." + asset.name)
            UserDefaults.standard.removeObject(forKey: Self.backupKey(asset))
        }
        UserDefaults.standard.set(false, forKey: intentKey)
        for task in active.values { task.cancel() }
        status = SarahPackCopy.text("Annulation…")
        refresh()
    }

    func refreshInstallationStatus() { refresh() }

    // Reconcile with the system session even if no delegate progress was
    // delivered while backgrounded. Existing task identifiers are never duplicated.
    @MainActor func resumeAfterForegrounding() {
        restore()
    }

    private func refresh() {
        defer { publishDownloadPresentation() }
        let assets = Self.recommended
        let total = assets.reduce(Int64(0)) { $0 + $1.size }
        let done = assets.reduce(Int64(0)) { sum, asset in
            sum + (Self.installed(asset) != nil || verifying.contains(asset.name)
                ? asset.size : min(asset.size, received[asset.name] ?? 0))
        }
        transferredBytes = done
        let wasInstalled = isInstalled
        isInstalled = Self.ready
        progress = isInstalled ? 1 : min(0.99, Double(done) / Double(max(1, total)))
        let wanted = UserDefaults.standard.bool(forKey: intentKey)
        if !isInstalled && ((restoring && wanted) || !active.isEmpty || !verifying.isEmpty) {
            isInstalling = true
            if !cancelled {
                if !verifying.isEmpty && active.isEmpty {
                    status = SarahPackCopy.text("Vérification du modèle…")
                } else if active.isEmpty {
                    status = SarahPackCopy.text("Préparation du téléchargement…")
                } else if networkAvailable == false || Set(active.keys).isSubset(of: waitingForNetwork) {
                    status = SarahPackCopy.text("En attente de connexion · reprise automatique")
                } else if done == 0 && Self.recommended.contains(where: {
                    UserDefaults.standard.bool(forKey: Self.backupKey($0))
                }) {
                    status = SarahPackCopy.text("Connexion au serveur de secours…")
                } else if done == 0 {
                    status = SarahPackCopy.text("Connexion au serveur de téléchargement…")
                } else {
                    status = SarahPackCopy.text("Téléchargement en arrière-plan")
                }
            }
            return
        }
        isInstalling = false
        if isInstalled || cancelled || !retryOnReturn {
            UserDefaults.standard.set(false, forKey: intentKey)
        }
        if isInstalled {
            for asset in Self.recommended { UserDefaults.standard.removeObject(forKey: Self.backupKey(asset)) }
            retryOnReturn = false
            status = SarahPackCopy.text("Sarah Engine installé")
            error = nil
            if !wasInstalled {
                if wanted { notifyVerifiedModel() }
                NotificationCenter.default.post(name: Notification.Name("SarahModelDownloadCompleted"), object: nil)
                if UIApplication.shared.applicationState == .active {
                    TranslationEngine.shared.prepareOfflinePacks(for: ["he", "fr", "en"])
                }
            }
        } else if cancelled {
            status = SarahPackCopy.text("Installation annulée")
            error = SarahPackCopy.text("Les composants déjà vérifiés sont conservés.")
        } else if retryOnReturn {
            if networkAvailable == false || reconnectTicket != nil {
                status = SarahPackCopy.text("En attente de connexion · reprise automatique")
            } else {
                status = SarahPackCopy.text("Téléchargement interrompu · reprise à la réouverture")
            }
        } else if error != nil {
            status = SarahPackCopy.text("Installation interrompue · Réessayez")
        } else {
            status = ""
        }
    }

    private func notifyVerifiedModel() {
        // The system honors the user's notification settings; there is no
        // extra permission prompt and we never send per-percent alerts.
        let content = UNMutableNotificationContent()
        content.title = SarahPackCopy.text("Fin de l’installation du moteur")
        content.body = SarahPackCopy.text("Sarah Engine est prêt sur ton iPhone.")
        content.userInfo = ["sarahPackInstalled": true]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "SarahEngine.verified", content: content, trigger: nil)
        )
    }

    private func publishDownloadPresentation() {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let phase: String
                let terminal: Bool
                if self.isInstalled { phase = SarahPackCopy.text("Installé"); terminal = true }
                else if self.cancelled { phase = SarahPackCopy.text("Installation annulée"); terminal = true }
                else if !self.isInstalling && !self.retryOnReturn && self.error != nil {
                    phase = SarahPackCopy.text("Installation interrompue"); terminal = true
                } else if !self.verifying.isEmpty && self.active.isEmpty {
                    phase = SarahPackCopy.text("Vérification du modèle…"); terminal = false
                } else if self.retryOnReturn {
                    phase = SarahPackCopy.text("Chargement en pause"); terminal = false
                } else if self.active.isEmpty {
                    phase = SarahPackCopy.text("Préparation…"); terminal = false
                } else if self.networkAvailable == false || Set(self.active.keys).isSubset(of: self.waitingForNetwork) {
                    phase = SarahPackCopy.text("En attente de connexion"); terminal = false
                } else {
                    phase = SarahPackCopy.text("Chargement"); terminal = false
                }
                SarahPackLiveProgress.shared.publish(.init(percent: self.presentationPercent, phase: phase),
                                                     terminal: terminal)
            }
        }
        #endif
    }

    func handleBackgroundEvents(completion: @escaping () -> Void) {
        backgroundCompletion = completion
        _ = network
        finishBackgroundEventsIfPossible()
    }

    private func finishBackgroundEventsIfPossible() {
        // The temporary URL was already moved to durable staging. Do not
        // hold iOS's session completion while hashing a large file.
        guard backgroundEventsFinished, !restoring,
              let completion = backgroundCompletion else { return }
        backgroundCompletion = nil
        backgroundEventsFinished = false
        completion()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundEventsFinished = true
        finishBackgroundEventsIfPossible()
    }

    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        guard Self.asset(for: task) != nil, !cancelled, !Self.ready else { return }
        waitingForNetwork.insert(task.taskIdentifier)
        firstByteChecks.removeValue(forKey: task.taskIdentifier)
        refresh()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didResumeAtOffset fileOffset: Int64, expectedTotalBytes: Int64) {
        guard let asset = Self.asset(for: downloadTask), !cancelled, !Self.ready,
              Self.recommended.contains(where: { $0.name == asset.name }) else { return }
        active[downloadTask.taskIdentifier] = downloadTask
        waitingForNetwork.remove(downloadTask.taskIdentifier)
        received[asset.name] = max(0, fileOffset)
        refresh()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let asset = Self.asset(for: downloadTask), !cancelled,
              !Self.ready, Self.recommended.contains(where: { $0.name == asset.name }) else { return }
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode,
           SarahPackRetry.hasHTTPFailure(status) { return }
        active[downloadTask.taskIdentifier] = downloadTask
        waitingForNetwork.remove(downloadTask.taskIdentifier)
        received[asset.name] = max(received[asset.name] ?? 0, totalBytesWritten)
        refresh()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let asset = Self.asset(for: downloadTask), !cancelled,
              !Self.ready, Self.recommended.contains(where: { $0.name == asset.name }) else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if SarahPackRetry.hasHTTPFailure(response.statusCode) {
                responseErrors[downloadTask.taskIdentifier] = response.statusCode
                return
            }
            try Self.prepareDirectory()
            let staging = Self.staging(asset)
            try? FileManager.default.removeItem(at: staging)
            // The temporary URL ceases to exist when this delegate callback returns.
            try FileManager.default.moveItem(at: location, to: staging)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: staging.path)
            UserDefaults.standard.removeObject(forKey: "SarahEngine.resume." + asset.name)
            verifyStaged(asset)
        } catch { self.error = error.localizedDescription }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError failure: Error?) {
        let id = task.taskIdentifier
        completedIDs.insert(id)
        active.removeValue(forKey: id)
        waitingForNetwork.remove(id)
        firstByteChecks.removeValue(forKey: id)
        let statusCode = responseErrors.removeValue(forKey: id)
        if replaceAfterCancellation.remove(id) != nil {
            if !cancelled { startMissing() }
            refresh()
            return
        }
        if let asset = Self.asset(for: task),
           !cancelled, !Self.ready, Self.recommended.contains(where: { $0.name == asset.name }),
           failure != nil || statusCode != nil {
            let key = "SarahEngine.resume." + asset.name
            let code = (failure as? URLError)?.code
            let resumed = task.taskDescription?.hasSuffix(Self.resumedTag) == true
            if !resumed, statusCode != nil || max(task.countOfBytesReceived, received[asset.name] ?? 0) == 0,
               networkAvailable != false, SarahPackRetry.shouldTryBackup(status: statusCode, errorCode: code),
               switchToBackup(asset) {
                error = nil
                retryOnReturn = false
                startMissing()
                refresh()
                return
            }
            let next = SarahPackRetry.next(resumed: resumed, alreadyRetried: retriedFresh.contains(asset.name),
                                           status: statusCode, errorCode: code)
            switch next {
            case .freshURL:
                retriedFresh.insert(asset.name)
                UserDefaults.standard.removeObject(forKey: key)
                received.removeValue(forKey: asset.name)
                error = nil
                retryOnReturn = false
                startMissing()
            case .onReturn:
                if let resume = (failure as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                    UserDefaults.standard.set(resume, forKey: key)
                }
                retryOnReturn = true
                error = nil
                scheduleInterruptedDownloadRecovery()
            case .showError:
                UserDefaults.standard.removeObject(forKey: key)
                received.removeValue(forKey: asset.name)
                retryOnReturn = false
                if let statusCode {
                    error = SarahPackCopy.format("Le serveur de téléchargement a répondu avec l’erreur %d. Réessayez.", Int32(statusCode))
                } else {
                    error = failure?.localizedDescription
                }
            }
        }
        refresh()
    }

    private func verifyStaged(_ asset: Asset, recoveredDestination: URL? = nil) {
        guard verifying.insert(asset.name).inserted else { return }
        if verificationLease == .invalid {
            verificationLease = UIApplication.shared.beginBackgroundTask(withName: "Sarah Engine model verification") { [weak self] in
                DispatchQueue.main.async { self?.endVerificationLease() }
            }
        }
        refresh()
        verificationQueue.async { [weak self] in
            let staging = Self.staging(asset)
            var failure: String?
            do {
                try Self.verify(recoveredDestination ?? staging, asset: asset)
                let destination = Self.directory.appendingPathComponent(asset.name)
                let marker = Self.directory.appendingPathComponent(asset.name + ".verified")
                try? FileManager.default.removeItem(at: marker)
                if recoveredDestination == nil {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.moveItem(at: staging, to: destination)
                }
                try asset.sha.write(to: marker, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: marker.path)
            } catch {
                failure = error.localizedDescription
                // Delete only a proven corrupt payload. An interrupted or
                // temporarily inaccessible file can be verified on a later launch.
                let verificationError = error as NSError
                if verificationError.domain == "SarahEngine" && verificationError.code == 422 {
                    try? FileManager.default.removeItem(at: recoveredDestination ?? staging)
                    try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(asset.name + ".verified"))
                }
            }
            let result = failure
            DispatchQueue.main.async {
                guard let self else { return }
                self.verifying.remove(asset.name)
                if let result {
                    self.error = result
                    self.received.removeValue(forKey: asset.name)
                }
                self.refresh()
                if self.verifying.isEmpty { self.endVerificationLease() }
                self.finishBackgroundEventsIfPossible()
            }
        }
    }
    private func endVerificationLease() {
        let lease = verificationLease
        verificationLease = .invalid
        guard lease != .invalid else { return }
        UIApplication.shared.endBackgroundTask(lease)
    }

    private static func verify(_ url: URL, asset: Asset) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        var bytes: Int64 = 0
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hash.update(data: chunk)
            bytes += Int64(chunk.count)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard bytes == asset.size, digest == asset.sha else {
            throw NSError(domain: "SarahEngine", code: 422, userInfo: [NSLocalizedDescriptionKey: SarahPackCopy.text("Le composant téléchargé est incomplet ou corrompu. Réessayez.")])
        }
    }
}
#if canImport(ActivityKit)
/// The system owns the transfer. ActivityKit only mirrors verified byte progress
/// when iOS gives the app time to process URLSession events; no remote push token.
@available(iOS 16.2, *)
@MainActor
private final class SarahPackLiveProgress {
    static let shared = SarahPackLiveProgress()
    typealias State = SarahPackActivityAttributes.ContentState
    private typealias DownloadActivity = Activity<SarahPackActivityAttributes>
    private var running: DownloadActivity?
    private var sending = false
    private var pending: (state: State, terminal: Bool)?
    private var last: State?
    private var lastUpdate = Date.distantPast

    func start(_ state: State) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if activeActivity() == nil {
            do {
                running = try Activity.request(attributes: SarahPackActivityAttributes(),
                                               content: ActivityContent(state: state, staleDate: nil),
                                               pushType: nil)
                last = state
                lastUpdate = Date()
            } catch {
                // Activity permission or system limits never block the download.
                return
            }
        }
        publish(state, terminal: false)
    }

    private func activeActivity() -> DownloadActivity? {
        if let running, running.activityState == .active || running.activityState == .stale {
            return running
        }
        running = Activity<SarahPackActivityAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
        return running
    }

    func publish(_ state: State, terminal: Bool) {
        guard let activity = activeActivity() else { return }
        if sending {
            pending = (state, terminal)
            return
        }
        guard terminal || state != last else { return }
        if !terminal, let last, last.phase == state.phase, state.percent < 99,
           abs(last.percent - state.percent) < 3, Date().timeIntervalSince(lastUpdate) < 2 { return }
        last = state
        lastUpdate = Date()
        sending = true
        // Keep only the most recent pending sample and serialize asynchronous updates.
        Task { @MainActor in
            let content = ActivityContent(state: state, staleDate: nil)
            if terminal {
                await activity.end(content, dismissalPolicy: state.percent == 100
                    ? .after(Date().addingTimeInterval(90)) : .immediate)
                if running?.id == activity.id { running = nil }
            } else {
                await activity.update(content)
            }
            sending = false
            if let next = pending {
                pending = nil
                publish(next.state, terminal: next.terminal)
            }
        }
    }
}
#endif

enum LAMAppearance: String, CaseIterable {
    case dark, light
    static let storageKey = "lam.app.appearance.v1"

    var colorScheme: ColorScheme { self == .dark ? .dark : .light }
    var title: LocalizedStringKey { self == .dark ? "Thème sombre" : "Thème clair" }
    var symbol: String { self == .dark ? "moon" : "sun.max" }

    enum Startup: Equatable { case none, installer, prompt }

    static func startup(existingInstallation: Bool, stored: String) -> Startup {
        guard LAMAppearance(rawValue: stored) == nil else { return .none }
        return existingInstallation ? .prompt : .installer
    }
}

/// One preference applies to the host and all inherited app surfaces, including iOS 15.
struct LAMAppearanceRoot<Content: View>: View {
    @AppStorage(LAMAppearance.storageKey) private var stored = ""
    let content: Content

    var body: some View {
        content.preferredColorScheme((LAMAppearance(rawValue: stored) ?? .dark).colorScheme)
    }
}

/// A cover owns its own presentation. Observe the preference inside the cover
/// so the visible settings update immediately, without rebuilding navigation.
struct LAMAppearancePresentation<Content: View>: View {
    @AppStorage(LAMAppearance.storageKey) private var stored = ""
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let scheme = (LAMAppearance(rawValue: stored) ?? .dark).colorScheme
        content
            .environment(\.colorScheme, scheme)
            .preferredColorScheme(scheme)
    }
}

/// The draft stays local until Continuer; opening or dismissing it never saves a choice.
struct LAMAppearanceChoice: View {
    @AppStorage(LAMAppearance.storageKey) private var stored = ""
    @Environment(\.sizeCategory) private var sizeCategory
    @State private var draft = LAMAppearance.dark
    let title: LocalizedStringKey
    let explanation: LocalizedStringKey?
    let previewsTheme: Bool
    let onConfirm: () -> Void

    init(title: LocalizedStringKey, explanation: LocalizedStringKey? = nil,
         previewsTheme: Bool = false, onConfirm: @escaping () -> Void = {}) {
        self.title = title
        self.explanation = explanation
        self.previewsTheme = previewsTheme
        self.onConfirm = onConfirm
    }

    private var previewInk: Color {
        draft == .dark ? Color(red: 0.96, green: 0.93, blue: 0.99) : Color(red: 0.14, green: 0.10, blue: 0.18)
    }
    private var previewCard: Color {
        draft == .dark ? Color(red: 0.14, green: 0.11, blue: 0.18) : Color(red: 0.95, green: 0.93, blue: 0.97)
    }
    private var previewSelection: Color {
        draft == .dark ? Color(red: 0.33, green: 0.25, blue: 0.43) : Color(red: 0.88, green: 0.79, blue: 0.97)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if sizeCategory.isAccessibilityCategory {
                VStack(spacing: 8) { options }
            } else {
                HStack(spacing: 8) { options }
            }
            if let explanation {
                Text(explanation)
                    .font(.footnote)
                    .foregroundColor(previewsTheme ? previewInk.opacity(0.75) : LAMInterfaceColors.muted)
            }
            Button {
                stored = draft.rawValue
                onConfirm()
            } label: {
                Text("Continuer")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(Color(red: 0.13, green: 0.08, blue: 0.19))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(red: 0.87, green: 0.74, blue: 1), in: RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lam.appearance.continue")
        }
        .foregroundColor(previewsTheme ? previewInk : LAMInterfaceColors.ink)
        .padding(previewsTheme ? 20 : 0)
        .background(previewsTheme ? previewCard : .clear, in: RoundedRectangle(cornerRadius: 24))
        .onAppear { draft = LAMAppearance(rawValue: stored) ?? .dark }
    }

    private func optionFill(for appearance: LAMAppearance) -> Color {
        if previewsTheme {
            return draft == appearance ? previewSelection : previewInk.opacity(0.055)
        }
        return draft == appearance ? LAMInterfaceColors.rose : LAMInterfaceColors.surface
    }

    private var options: some View {
        ForEach(LAMAppearance.allCases, id: \.self) { appearance in
            Button {
                draft = appearance
            } label: {
                Label(appearance.title, systemImage: appearance.symbol)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(previewsTheme ? previewInk : LAMInterfaceColors.ink)
                    .background(optionFill(for: appearance), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(LAMInterfaceColors.accent.opacity(draft == appearance ? 0.85 : 0.16)))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(draft == appearance ? .isSelected : [])
            .accessibilityIdentifier("lam.appearance.\(appearance.rawValue)")
        }
    }
}

/// The Settings switch saves immediately; the welcome chooser still confirms its draft.
struct LAMAppearanceSettingsToggle: View {
    @AppStorage(LAMAppearance.storageKey) private var stored = ""

    private var darkMode: Binding<Bool> {
        Binding(
            get: { (LAMAppearance(rawValue: stored) ?? .dark) == .dark },
            set: { stored = $0 ? LAMAppearance.dark.rawValue : LAMAppearance.light.rawValue }
        )
    }

    var body: some View {
        Toggle(isOn: darkMode) {
            Label("lam.settings.dark_mode", systemImage: "moon.fill")
        }
        .toggleStyle(SwitchToggleStyle(tint: LAMInterfaceColors.accent))
        .accessibilityIdentifier("lam.settings.appearance")
    }
}

private struct LAMAppearancePromptModifier: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.sizeCategory) private var sizeCategory

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(isPresented)
            .allowsHitTesting(!isPresented)
            .overlay(alignment: .bottom) {
                if isPresented {
                    GeometryReader { geometry in
                        let height = min(geometry.size.height, sizeCategory.isAccessibilityCategory ? 430 : 240)
                        ZStack(alignment: .bottom) {
                            Color.black.opacity(0.42)
                                .ignoresSafeArea()
                                .accessibilityHidden(true)
                            ScrollView {
                                LAMAppearanceChoice(title: "Choisir un thème",
                                                    explanation: "Tu pourras le changer plus tard.",
                                                    previewsTheme: true) {
                                    isPresented = false
                                }
                                .frame(maxWidth: 460)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: height, alignment: .bottom)
                            }
                            .frame(height: height)
                            .accessibilityIdentifier("lam.appearance.prompt")
                            .accessibilityAddTraits(.isModal)
                        }
                    }
                }
            }
    }
}

extension View {
    func lamAppearancePrompt(isPresented: Binding<Bool>) -> some View {
        modifier(LAMAppearancePromptModifier(isPresented: isPresented))
    }
}

/// Shared by the main interface and the iOS 15 Studio screen.
struct SarahEngineInstallerView: View {
    @Environment(\.locale) private var packLocale
    private func packText(_ key: String) -> String { SarahPackCopy.text(key, locale: packLocale) }
    @ObservedObject var engine: SarahEnginePackInstaller
    @Environment(\.dismiss) private var dismiss
    @State private var more = false

    private var percent: Int { engine.presentationPercent }
    private var percentLabel: String {
        let value = Double(percent) / 100
        return percent == 0 && engine.transferredBytes > 0 ? "< " + 0.01.formatted(.percent) : value.formatted(.percent)
    }
    private var ink: Color { LAMInterfaceColors.ink }
    private var pink: Color { LAMInterfaceColors.rose }
    private var text: String {
        if engine.isInstalled { return packText("Installé") }
        if engine.isInstalling { return packText("Chargement") }
        return "Sarah Engine"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 17) {
                HStack {
                    Label("Local Agent", systemImage: "square.grid.2x2")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(LAMInterfaceColors.card, in: Circle())
                    }
                    .accessibilityLabel(packText("Fermer"))
                    .accessibilityIdentifier("lam.engine.installer.close")
                }
                VStack(spacing: 10) {
                    SarahPackProgressMark(percent: percent, side: 88)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                    Text(text).font(.system(.largeTitle, design: .rounded).bold()).multilineTextAlignment(.center)
                    Text(SarahEnginePackInstaller.packLabel)
                        .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.top, 5)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(engine.isInstalled ? packText("Modèle prêt") : packText("Modèle de conversation"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(percentLabel).monospacedDigit().font(.subheadline.weight(.semibold))
                    }
                    ProgressView(value: Double(percent), total: 100).tint(ink)
                        .accessibilityLabel(packText("Progression du modèle"))
                        .accessibilityValue(engine.transferredBytes > 0 && percent == 0
                            ? SarahPackCopy.format("Moins de %@", 0.01.formatted(.percent))
                            : (Double(percent) / 100).formatted(.percent))
                    Text(details).font(.footnote).foregroundStyle(.secondary)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 16))

                LAMAppearanceChoice(title: "Apparence") {
                    if engine.isInstalled || engine.isInstalling { dismiss() }
                }
                    .padding(15)
                    .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityIdentifier("lam.engine.appearance")

                if engine.isInstalling {
                    Button { dismiss() } label: { action(packText("Continuer en arrière-plan"), icon: "arrow.down.circle") }
                    Button(packText("Annuler l’installation"), role: .destructive) { engine.cancel() }
                        .font(.footnote.weight(.semibold)).padding(.vertical, 4)
                } else {
                    Button {
                        if engine.isInstalled { dismiss() } else { engine.install() }
                    } label: {
                        action(engine.isInstalled ? packText("Terminé") : packText("Installer le modèle"),
                               icon: engine.isInstalled ? "checkmark" : "arrow.down.circle")
                    }
                    if !engine.isInstalled {
                        Button(packText("Plus tard")) { dismiss() }.font(.footnote.weight(.semibold))
                    }
                }
                if let error = engine.error {
                    Text(error).font(.footnote).foregroundStyle(LAMInterfaceColors.error)
                        .multilineTextAlignment(.center)
                }
                if !engine.isInstalled {
                    Button(more ? packText("Voir moins") : packText("Comment ça marche ?")) { more.toggle() }
                        .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                if more {
                    Text(packText("Le téléchargement utilise le Wi-Fi ou tes données mobiles quand tu touches Installer. Il continue quand tu changes d’app. La barre atteint 100 % seulement quand le fichier a été vérifié et que le modèle est prêt."))
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 22).padding(.top, 11).padding(.bottom, 24)
            .frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .background(LAMInterfaceColors.background.ignoresSafeArea())
        .foregroundStyle(ink)
        .accessibilityIdentifier("lam.engine.installer")
    }

    private var details: String {
        if engine.isInstalled {
            return SarahEnginePackInstaller.bundledLiteChatURL != nil
                ? packText("Intégré à cette version. Aucun téléchargement nécessaire.")
                : packText("Le fichier est vérifié et installé sur ton iPhone.")
        }
        if engine.transferredBytes > 0 && engine.isInstalling && percent < 99 {
            let bytes = ByteCountFormatter.string(fromByteCount: engine.transferredBytes, countStyle: .file)
            return SarahPackCopy.format("%1$@ · %2$@ reçus", engine.status, bytes)
        }
        if !engine.status.isEmpty { return engine.status }
        let size = ByteCountFormatter.string(fromByteCount: SarahEnginePackInstaller.downloadBytes, countStyle: .file)
        return SarahPackCopy.format("%@ · Wi-Fi ou données mobiles", size)
    }

    private func action(_ label: String, icon: String) -> some View {
        Label(label, systemImage: icon)
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(pink, in: RoundedRectangle(cornerRadius: 14))
    }
}
