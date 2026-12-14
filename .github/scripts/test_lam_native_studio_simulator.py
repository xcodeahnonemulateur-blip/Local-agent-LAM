#!/usr/bin/env python3
"""Studio simulator route parity and safe live code exchange checks."""
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from hashlib import sha256

ROOT = Path(__file__).resolve().parents[2]
IOS = ROOT / "SarahIA"
STUDIO = (IOS / "SarahIA/Views/LAMAppStudioView.swift").read_text()
SIM = (IOS / "SarahIA/Views/LAMNativePhoneSimulator.swift").read_text()
PBX = (IOS / "SarahIA.xcodeproj/project.pbxproj").read_text()
HTML = (IOS / "SarahIA/Resources/StudioPhone/index.html").read_text()
JS = (IOS / "SarahIA/Resources/StudioPhone/studio-phone.js").read_text()
ORIGINAL_ROUTES = {
    "safari", "shortcuts", "phone", "clock", "appstore", "youtube", "instagram",
    "game2048", "imessage", "contacts", "music", "settings", "camera", "maps", "galerie",
    "wallet", "intelligence",
}

class StudioSimulator(unittest.TestCase):
    def test_registered_and_reachable_from_studio(self):
        self.assertIn("LAMNativePhoneSimulator.swift in Sources", PBX)
        self.assertIn(".fullScreenCover(item: $simulatorLaunch)", STUDIO)
        self.assertIn("StudioHTMLSimulatorCover(project: project, screenID: launch.screenID)", STUDIO)
        self.assertIn("StudioPhone in Resources", PBX)
        self.assertIn("view.loadFileURL(file", STUDIO)
        self.assertIn('accessibilityIdentifier("lam.app-studio.simulator")', STUDIO)
        self.assertIn("@available(iOS 15.0, *)", SIM)
        self.assertIn('accessibilityIdentifier("lam.app-studio.project-simulator")', STUDIO)
        self.assertIn('onSimulator: { openProjectSimulator(project.id, screenID: $0) }', STUDIO)
        self.assertIn('accessibilityIdentifier("lam.app-studio.code-page")', STUDIO)
        self.assertIn(".background(LAMInterfaceColors.background.ignoresSafeArea())", SIM)
        self.assertNotIn(r".environment(\.colorScheme, .light)", SIM)

    def test_phone_warms_at_app_launch_and_reuses_the_local_view(self):
        app = (IOS / "SarahIA/SarahIAApp.swift").read_text()
        launch = app.split("window.makeKeyAndVisible()", 1)[1]
        self.assertIn("DispatchQueue.main.async { LAMStudioPhoneWarmup.start() }", launch)
        self.assertIn("LAMStudioPhoneWarmup.discardSpare()", app)
        self.assertIn("makeWebView(file: file, runtime: runtime, initial: nil)", STUDIO)
        self.assertIn("if let warmed = LAMStudioPhoneWarmup.take(file: file)", STUDIO)
        self.assertIn("if !firstFrameDelivered, onFirstFrame != nil", STUDIO)
        start = JS.split("function start()", 1)[1]
        self.assertIn("emit({ type: 'ready' });", start)
        self.assertNotIn("requestAnimationFrame", start)

    def test_selected_project_can_open_and_navigate_inside_phone(self):
        for phrase in ("private func simulatorContent", "project.screens.first",
                       "StudioCanvas(board: item, onLink:", "screenID = destination",
                       "StudioHTMLPhone(file: file", "screenID ?? initialScreen",
                       "case .page(let id):", "Button(action: openDemoSimulator)"):
            self.assertIn(phrase, STUDIO)
        self.assertIn('window.__lamStudioInitialBase64', STUDIO)
        self.assertIn('pageID = layer.to', JS)
        self.assertIn('case "lam-studio-project":', HTML)
        for phrase in ('accessibilityIdentifier("lam.sim.prototype.icon")',
                       'accessibilityIdentifier("lam.sim.prototype.content")',
                       'accessibilityIdentifier("lam.sim.home")',
                       "if prototypeOpen, let prototype", "prototypeOpen = false; pane = next"):
            self.assertIn(phrase, SIM)

    def test_editor_uses_the_same_interactive_phone_without_opening_a_sheet(self):
        for phrase in ('@State private var phoneShowsPrototype = true', 'private var phoneWorkspace',
                       'embedded: true', 'prototypeVisibility: $phoneShowsPrototype',
                       'private var phoneProject', 'onSelect: { layerID = $0 }, onDrag: move',
                       'StudioSimulatorProjectPreview(project: project, screenID: $previewScreenID)',
                       'showInlinePrototype(testing: true)', '.disabled(!canEditPrototype)'):
            self.assertIn(phrase, STUDIO)
        self.assertNotIn('.fullScreenCover(isPresented: $previewOpen)', STUDIO)
        for phrase in ('if embedded {', 'private var fittedDevice',
                       'prototypeVisibility.wrappedValue = newValue'):
            self.assertIn(phrase, SIM)

    def test_view_code_keeps_the_embedded_phone_and_does_not_change_home_gesture(self):
        for phrase in (".opacity(codeMode ? 0 : 1)", ".allowsHitTesting(!codeMode)",
                       ".accessibilityHidden(codeMode)", "if codeMode { codePane }"):
            self.assertIn(phrase, STUDIO)
        mode_switch = STUDIO.split("private func modeButton", 1)[1].split("private var codePane", 1)[0]
        apply_code = STUDIO.split("private func applyCode", 1)[1].split("private var visualPane", 1)[0]
        for path in (mode_switch, apply_code):
            self.assertNotIn("showInlinePrototype", path)
            self.assertNotIn("phoneShowsPrototype", path)
        self.assertIn('coordinateSpace: .global', SIM)
        self.assertIn('LAMSimHomeGesture.release(', SIM)
        self.assertIn('if overlayOpen { return upwardDistance > 30 ? .home : .stay }', SIM)
        self.assertIn('if appOpen { return upwardDistance >= 35 ? .home : .stay }', SIM)
        self.assertIn('return upwardDistance > 60 ? .recent : .stay', SIM)
        self.assertNotIn('Button(action: homeAction) { Capsule()', SIM)
        self.assertIn('private func homeAction() { open(.home) }', SIM)

    def test_embedded_html_preserves_original_home_gesture(self):
        gesture = HTML.split("function initializeHomeIndicator()", 1)[1].split("// js/ui/keyboard.js", 1)[0]
        self.assertEqual(sha256(gesture.encode()).hexdigest(),
                         "e0ef68fcd8c6172994acad844cdbf02f85c37eed93d9d2cb3c58ffd1ee79a44d")
        self.assertIn("connect-src 'none'", HTML)
        self.assertIn("el.textContent = String(layer.text", JS)

    def test_home_clock_and_dock_match_reference(self):
        for phrase in ('static let dock: [Self] = [.phone, .imessage, .contacts, .safari]',
                       'accessibilityIdentifier("lam.sim.home.clock")',
                       'accessibilityIdentifier("lam.sim.home.dock")',
                       'Text(tick.date, style: .time)',
                       'GridItem(.fixed(62), spacing: 18)',
                       '.background(homeGrid)'):
            self.assertIn(phrase, SIM)
        self.assertNotIn("Météo de démonstration", SIM)
        self.assertIn('if let prototype {', SIM)

    def test_all_original_routes_have_distinct_native_views(self):
        routes = SIM.split("private var content: some View", 1)[1].split("private func bodyScroll", 1)[0]
        self.assertEqual(set(re.findall(r"case \.(\w+):", routes)), ORIGINAL_ROUTES)
        self.assertEqual(len(re.findall(r"case \.\w+: (\w+)", routes)), len(ORIGINAL_ROUTES))
        for forbidden in ("WKWebView", "SafariServices", "AVCaptureDevice", "CNContactStore", "UIApplication.shared", "URLSession"):
            self.assertNotIn(forbidden, SIM)

    def test_code_commit_is_shared_and_guards_dirty_draft(self):
        for phrase in ('.onChange(of: project)', "if codeDraft == cleanCode { refreshCode() }",
                       "guard project == codeBase else", "project = try StudioProjectCode.apply",
                       "workspace.run(request, project: project, screenID: screen.id)",
                       "decoded.id = previous.id", 'modeButton("View"', 'modeButton("Code"'):
            self.assertIn(phrase, STUDIO)

    def test_native_domain_logic_when_swift_is_available(self):
        swift = shutil.which("swift")
        if not swift:
            self.skipTest("portable Swift runtime is not installed")
        core = SIM.split("private extension LAMSimApp", 1)[0]
        core = "\n".join(l for l in core.splitlines() if l not in ("import SwiftUI", "import AVFoundation"))
        model = STUDIO.split("private struct StudioProject:", 1)[1].split("private struct StudioJSONDocument", 1)[0]
        code = STUDIO.split("private enum StudioProjectCode", 1)[1].split("private enum StudioTheme", 1)[0]
        suite = r'''
func runChecks() throws {
precondition(LAMSimHomeGesture.release(upwardDistance: 34.9, appOpen: true, overlayOpen: false) == .stay)
precondition(LAMSimHomeGesture.release(upwardDistance: 35, appOpen: true, overlayOpen: false) == .home)
precondition(LAMSimHomeGesture.release(upwardDistance: 60, appOpen: false, overlayOpen: false) == .stay)
precondition(LAMSimHomeGesture.release(upwardDistance: 61, appOpen: false, overlayOpen: false) == .recent)
precondition(LAMSimHomeGesture.release(upwardDistance: 31, appOpen: false, overlayOpen: true) == .home)
precondition(LAMSimApp.stock.count == 14)
precondition(LAMSimApp.dock == [.phone, .imessage, .contacts, .safari])
precondition(LAMSimApp.stock.filter { !LAMSimApp.dock.contains($0) }.first == .music)
var simulator = LAMSimData()
precondition(simulator.install(.game2048) && !simulator.install(.game2048))
precondition(simulator.remove(.game2048) && !simulator.remove(.settings))
simulator.send("Message", to: "camille")
precondition(simulator.threads["camille"] == ["Message"])
simulator.settings.toggleAirplane()
precondition(simulator.settings.airplane && !simulator.settings.wifi)
let first = [2,2,2,2]
let collapsed = LAMSim2048.collapse(first)
precondition(collapsed.line == [4,4,0,0] && collapsed.points == 8)
var game = LAMSim2048()
game.board[0] = 2; game.board[4] = 2
precondition(game.shifted(.up).board[0] == 4 && game.shifted(.down).board[12] == 4)
precondition(LAMSimLocalText.transform("  salut   yoel  ", mode: 0) == "Salut yoel.")
var project = StudioProject()
var firstLayer = StudioLayer(kind: .rect)
firstLayer.imageJPEG = Data([1, 2, 3])
project.screens[0].elements = [firstLayer]
project.screens.append(StudioScreen(name: "Écran 2"))
let code = try StudioProjectCode.display(project)
precondition(!code.contains("imageJPEG") && code.contains("Écran 2"))
let renamed = try StudioProjectCode.apply(code.replacingOccurrences(of: "Écran 2", with: "Écran corrigé"), to: project)
precondition(renamed.id == project.id && renamed.screens[0].elements[0].imageJPEG == firstLayer.imageJPEG)
precondition(renamed.screens[1].name == "Écran corrigé")
precondition((try? StudioProjectCode.apply("[]", to: project)) == nil)
print("Studio native domain checks passed")
}
try runChecks()
'''
        with tempfile.TemporaryDirectory() as working_dir:
            script = Path(working_dir) / "main.swift"
            source = core + "\nprivate struct StudioProject:" + model + "\nprivate enum StudioProjectCode" + code + suite
            script.write_text(source)
            subprocess.run([swift, "-module-cache-path", str(script.parent / "cache"), str(script)], check=True)

if __name__ == "__main__":
    unittest.main()
