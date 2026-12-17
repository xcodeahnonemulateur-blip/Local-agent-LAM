"""Check shared iOS 15 routes and native full-screen, theme-aware presentation."""
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
legacy = (APP / "Views" / "LAMLegacyHomeView.swift").read_text(encoding="utf-8")
app = (APP / "SarahIAApp.swift").read_text(encoding="utf-8")
content = (APP / "ContentView.swift").read_text(encoding="utf-8")
message_bar = (APP / "Views" / "MessageBar.swift").read_text(encoding="utf-8")


class LegacyPackEntry(unittest.TestCase):
    def test_ios15_root_presents_same_engine_installer(self):
        self.assertIn("@available(iOS 15.0, *)\nstruct LAMLegacyHomeView", legacy)
        self.assertIn("let home = LAMLegacyHomeView(showsAppearanceOnLaunch: isNormalLaunch, existingInstallation: existingInstallation)", app)
        self.assertIn("UIHostingController(rootView: LAMAppearanceRoot(content: LAMAppLanguageRoot(LAMStudioIncomingHost(content: home))))", app)
        settings = legacy.split("        case .settings:", 1)[1].split("        case .engine:", 1)[0]
        self.assertIn('LAMSettingsRow(title: "Sarah Engine", icon: "sparkles"', settings)
        self.assertNotIn('drawerRow("Sarah Engine"', legacy)
        self.assertIn('.accessibilityIdentifier("legacy.sarah-engine.open")', legacy)
        self.assertIn(".fullScreenCover(item: $presentedSheet)", legacy)
        self.assertIn("LAMAppearancePresentation { menuSheet(item) }", legacy)
        self.assertNotIn("menuSheet(item).preferredColorScheme(colorScheme)", legacy)
        self.assertNotIn(".sheet(item: $presentedSheet", legacy)
        self.assertIn("case .engine:\n            SarahEngineInstallerView(engine: SarahEnginePackInstaller.shared)", legacy)
        self.assertIn("SarahEngineInstallerView(engine: engine)", content)
        self.assertIn("@StateObject private var engine = SarahEnginePackInstaller.shared", content)

    def test_legacy_reconciles_real_system_transfer_on_foreground(self):
        did_become_active = app.split("func sceneDidBecomeActive(", 1)[1].split(
            "func sceneDidEnterBackground(", 1
        )[0]
        self.assertIn("SarahEnginePackInstaller.shared.resumeAfterForegrounding()", did_become_active)
        self.assertNotIn("#available(iOS 16.2", did_become_active)

    def test_engine_link_is_recoverable_before_legacy_view_mounts(self):
        self.assertIn('Notification.Name("SarahEngineShowProgress")', app)
        self.assertIn('url.scheme?.lowercased() == "localagentllm", host == "engine"', app)
        route = app.split('host == "engine"', 1)[1].split('return', 1)[0]
        self.assertIn("requestEngineProgressPresentation()", route)
        queue = app.split("func requestEngineProgressPresentation()", 1)[1].split(
            "func consumeEngineProgressPresentation()", 1
        )[0]
        self.assertLess(queue.index("pendingEngineProgressPresentation = true"),
                        queue.index("post(name: engineProgressNotification"))
        mount = legacy.split(".onAppear {", 1)[1].split(".onReceive(", 1)[0]
        self.assertIn("presentPendingEngineProgress()", mount)
        self.assertIn("presentPinnedStudioAttachment()", mount)
        self.assertIn("publisher(for: AppDelegate.engineProgressNotification)", legacy)
        self.assertIn("guard AppDelegate.consumeEngineProgressPresentation()", legacy)

    def test_install_notification_opens_engine_on_warm_or_cold_tap(self):
        warm = app.split("didReceive response: UNNotificationResponse", 1)[1].split(
            "// MARK: - Deep links", 1
        )[0]
        engine = warm.split('if info["sarahPackInstalled"]', 1)[1].split(
            'if info["watchTranslation"]', 1
        )[0]
        self.assertIn("UNNotificationDefaultActionIdentifier", engine)
        self.assertIn("DispatchQueue.main.async { Self.requestEngineProgressPresentation() }", engine)
        self.assertEqual(engine.count("completionHandler()"), 1)
        self.assertTrue(engine.index("completionHandler()") < engine.index("return"))
        cold = app.split("if let response = connectionOptions.notificationResponse", 1)[1].split(
            "func sceneDidBecomeActive(", 1
        )[0]
        self.assertIn('if info["sarahPackInstalled"] as? Bool == true', cold)
        self.assertIn("AppDelegate.requestEngineProgressPresentation()", cold)

    def test_legacy_shell_uses_top_modes_and_real_translate_entry(self):
        shell = legacy.split("private enum LegacyAppearance", 1)[0]
        self.assertIn('@State private var tab: Tab = .chat', shell)
        self.assertIn('LAMHomeChrome.mode("Vision", icon: "eye.fill", selected: tab == .studio, onDarkCanvas: colorScheme == .dark) { open(.studio) }', shell)
        self.assertIn('LAMHomeChrome.mode("Chat", icon: "bubble.left.and.bubble.right.fill", selected: tab == .chat, onDarkCanvas: colorScheme == .dark) { open(.chat) }', shell)
        self.assertIn('.overlay(alignment: .top) { topBar }', shell)
        self.assertIn('LAMHomeChrome.menu(onDarkCanvas: colorScheme == .dark) { setDrawer(true) }', shell)
        self.assertIn('Color.clear.frame(width: 44, height: 44)\n                .allowsHitTesting(false)', shell)
        for label in ("Chat", "Vision", "Vision A", "Traduire"):
            self.assertNotIn(f'drawerRow("{label}"', shell)
        self.assertIn('Label("Translate Live", systemImage: "waveform")', shell)
        self.assertNotIn("tabButton(", shell)
        self.assertIn("LegacyTranslateLiveView()", shell)
        self.assertIn("session.startPhone(voiceEnabled: readsTranslation)", legacy)
        self.assertIn("session.microphoneSource == .watch", legacy)

    def test_scene_stays_lightweight_and_fills_vision(self):
        self.assertIn('if visionOpened {', legacy)
        self.assertRegex(legacy, r'LiteOfficeScene\(selection: \$agent, active: [^\n]*\)\s*\.ignoresSafeArea\(')
        self.assertIn("optics.orthographicScale = LiteOfficeViewport.baseScale", legacy)
        self.assertIn("static let baseScale = 4.65", legacy)
        self.assertIn("var zoomFactor = 1.0 { didSet { updateProjection() } }", legacy)
        self.assertIn("min(1.35, max(0.20, fraction))", legacy)
        self.assertIn("shouldRecognizeSimultaneouslyWith other", legacy)
        self.assertIn("view.backgroundColor = context.environment.colorScheme == .dark", legacy)
        self.assertIn("? LegacyAppearance.officeBackground : LegacyAppearance.lightOfficeBackground", legacy)
        self.assertIn("view.rendersContinuously = false", legacy)
        self.assertIn("view.preferredFramesPerSecond = 24", legacy)
        self.assertNotIn("NavigationStack", legacy)

    def test_shared_apps_hub_and_other_supported_catalogs(self):
        self.assertIn('drawerRow("Apps", icon: "square.grid.2x2", selected: false) { present(.apps) }', legacy)
        apps = legacy.split("        case .apps:", 1)[1].split("        case .connections:", 1)[0]
        self.assertIn("NavigationView { LAMAppsHubView().toolbar { closeCatalogToolbar } }", apps)
        self.assertIn(".navigationViewStyle(.stack)", apps)
        self.assertNotIn(".preferredColorScheme(", apps)
        self.assertNotIn(r".environment(\.colorScheme,", apps)
        self.assertIn("NavigationView { ConnectionsSettingsView().toolbar { closeCatalogToolbar } }", legacy)
        self.assertIn('drawerRow("Skills",', legacy)
        self.assertIn('Button { present(.settings) }', legacy)
        self.assertIn('.accessibilityLabel("Réglages")', legacy)
        self.assertIn("LegacyAppearance.drawerSelection", legacy)

    def test_legacy_discussions_are_persisted_and_actions_use_the_same_history(self):
        self.assertIn('@StateObject private var history = LegacyConversationHistory()', legacy)
        self.assertIn('LegacyBundledChatView(', legacy)
        self.assertIn('history: history, conversationID: chatIdentity, activeAgent: $chatAgent', legacy)
        self.assertIn('TextField("Rechercher", text: $historyQuery)', legacy)
        self.assertIn('history.togglePinned(item.id)', legacy)
        self.assertIn('history.setArchived(!item.isArchived, for: item.id)', legacy)
        self.assertIn('history.delete(id)', legacy)
        self.assertIn('.confirmationDialog("Supprimer cette discussion ?"', legacy)
        self.assertIn('history.append(turn, to: conversationID)', legacy)
        self.assertIn('history.answer(response, to: turn.id, in: conversationID, agentName: replyingAgent.displayName)', legacy)
        self.assertIn('JSONDecoder().decode([LegacyConversation].self', legacy)
        self.assertIn('JSONEncoder().encode(conversations)', legacy)
        self.assertIn('UserDefaults.standard.set(data, forKey: Self.key)', legacy)
        self.assertNotIn('@State private var turns:', legacy)

    def test_native_vision_orbit_selection_and_lightweight_animation(self):
        self.assertIn("UIPanGestureRecognizer(target: self, action: #selector(orbitDragged(_:)))", legacy)
        self.assertIn("UIPinchGestureRecognizer(target: self, action: #selector(officePinched(_:)))", legacy)
        self.assertIn('forKey: "aquarium.swim"', legacy)
        self.assertIn('forKey: "figure.greeting"', legacy)
        self.assertIn("view.antialiasingMode = .none", legacy)
        self.assertIn("view.isPlaying = active", legacy)
        self.assertIn("compact: true", legacy)
        self.assertNotIn("WKWebView", legacy)

    def test_homes_share_palette_and_controls_without_agent_button_strip(self):
        modern = (APP / "Views" / "ChatScreenView.swift").read_text(encoding="utf-8")
        sidebar = (APP / "Views" / "SidebarView.swift").read_text(encoding="utf-8")
        for home in (modern, legacy):
            self.assertIn("LAMHomeChrome.menu", home)
            self.assertRegex(home, r'LAMHomeChrome\.mode\(\s*"Vision"')
            self.assertRegex(home, r'LAMHomeChrome\.mode\(\s*"Chat"')
        self.assertIn("static let paper = LAMInterfaceColors.background", sidebar)
        drawer = legacy.split("    private var drawer: some View", 1)[1].split("    private var drawerContent:", 1)[0]
        self.assertIn("LAMInterfaceColors.background.ignoresSafeArea()", drawer)
        self.assertNotIn("colorScheme", drawer)
        studio = legacy.split("    private var studio: some View", 1)[1].split("private enum LegacyAppearance", 1)[0]
        self.assertIn("Picker(\"Agent\", selection: $agent)", studio)
        self.assertNotIn("Button { agent = item }", studio)
        self.assertIn("LiteOfficeScene(selection: $agent", studio)

    def test_legacy_reuses_real_composer_and_explicit_offline_voice(self):
        self.assertIn("showsHistory: tab == .chat, useVisionPalette: tab == .studio", legacy)
        self.assertIn("if showsHistory { conversation }", legacy)
        self.assertIn("MessageBar(", legacy)
        self.assertIn("offersAttachments: false", legacy)
        self.assertIn("offersAttachments: Bool = true", message_bar)
        self.assertIn("offersCodingShortcut: Bool = true", message_bar)
        self.assertIn("allowsDictation: Bool = true", message_bar)
        self.assertIn("if offersAttachments {", message_bar)
        self.assertIn("WhisperSpeechRecognizer.shared", message_bar)
        self.assertIn("Button(action: startVoiceRecording)", legacy)
        self.assertEqual(legacy.count("whisper.startRecording("), 1)
        self.assertIn("whisper.stopRecordingAndTranscribe", legacy)
        self.assertIn("ask(text, spokenSession: generation)", legacy)
        self.assertIn("readVoiceReply(response, as: replyingAgent, session: spokenSession)", legacy)
        self.assertIn("session == voiceGeneration, showsVoice, scenePhase == .active", legacy)
        self.assertIn("if $0 == .background { closeVoice() }", legacy)

    def test_waiting_background_task_keeps_its_source(self):
        timer = content.split("private func armFirstByteCheck", 1)[1].split("private static let resumedTag", 1)[0]
        before, after = timer.split("DispatchQueue.main.asyncAfter", 1)
        self.assertIn("!waitingForNetwork.contains(id)", before)
        self.assertIn("self.firstByteChecks[id] == ticket", after)
        self.assertLess(after.index("!self.waitingForNetwork.contains(id)"), after.index("self.switchToBackup(asset)"))
        callback = content.split("taskIsWaitingForConnectivity task:", 1)[1].split("didResumeAtOffset", 1)[0]
        self.assertIn("firstByteChecks.removeValue(forKey: task.taskIdentifier)", callback)

    def test_interrupted_transfer_reconciles_once_without_waiting_for_foreground(self):
        recovery = content.split("private func scheduleInterruptedDownloadRecovery", 1)[1].split("private func armFirstByteCheck", 1)[0]
        self.assertIn("self.reconnectTicket == ticket", recovery)
        self.assertIn("self.networkAvailable == true", recovery)
        self.assertIn("!self.retriedOnCurrentConnection", recovery)
        self.assertLess(recovery.index("self.retriedOnCurrentConnection = true"), recovery.index("self.restore()"))
        path = content.split("networkMonitor.pathUpdateHandler", 1)[1].split("networkMonitor.start", 1)[0]
        self.assertIn("scheduleInterruptedDownloadRecovery()", path)
        self.assertIn("self.firstByteChecks.removeAll()", path)
        failed = content.split("case .onReturn:", 1)[1].split("case .showError:", 1)[0]
        self.assertLess(failed.index("UserDefaults.standard.set(resume, forKey: key)"), failed.index("scheduleInterruptedDownloadRecovery()"))
        mirror = content.split("static func shouldTryBackup", 1)[1].split("static func shouldCheckFirstByte", 1)[0]
        self.assertNotIn(".networkConnectionLost", mirror)

    def test_signed_legacy_model_no_redownload(self):
        self.assertIn('identifier.hasPrefix("iPhone9,")', content)
        self.assertIn('guard tier == "Legacy" else { return nil }', content)
        self.assertIn("static var chatURL: URL? { bundledLiteChatURL ?? installed(recommended[0]) }", content)
        self.assertIn("if bundledLiteChatURL != nil { return 0 }", content)
        self.assertIn("model = LegacyBundledModel.locate()", legacy)


if __name__ == "__main__":
    unittest.main()
