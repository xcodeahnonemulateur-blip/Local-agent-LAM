#!/usr/bin/env python3
"""Source and bundled-asset contracts for the native Agent Chat entry point."""
import json
import struct
from pathlib import Path

root = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
scene = (root / "Views/BureauOvaleView.swift").read_text()
chat = (root / "Views/ChatScreenView.swift").read_text()
model = (root / "ViewModels/ChatViewModel.swift").read_text()
engine = (root / "Services/TranslationEngine.swift").read_text()

assert 'installAgentChatIcon(on: desktopScreen, width: 1.16, height: 0.65, owner: .sarah)' in scene
assert 'installAgentChatIcon(on: display, width: 0.665, height: 0.40, owner: .sarah)' in scene
assert 'installAgentChatIcon(on: screen, width: 1.00, height: 0.563, owner: .ethel)' in scene
assert 'name.hasPrefix("sarah.workstation.agentChat")' in scene
assert 'name.hasPrefix("ethel.workstation.agentChat")' in scene
assert 'openAccessibleEthelAgentChat() -> Bool { onOpenAgentChat?(.ethel)' in scene
assert 'desktopTap.require(toFail: reset)' not in scene
assert 'case "agent-chat-desktop": return hitsDesktop' in scene
assert 'case "office-camera-reset": return !hitsDesktop' in scene
assert 'private lazy var agentChatIconImage' in scene
assert 'view.hitTest(point, options:' in scene and '.categoryBitMask: Self.agentChatHitCategory' in scene
assert 'UIAccessibilityCustomAction(name: "Ouvrir Agent Chat sur le Mac de Sarah"' in scene
assert 'context.coordinator.openAgentChat = openAgentChat' in scene
assert 'isShowingAgentChat = true' in chat and 'agentChatDesktop = owner' in chat
assert '.sheet(isPresented: $isShowingAgentChat) {' in chat and 'BureauAgentChatView(viewModel: viewModel, store: viewModel.bureauAgentChatStore,' in chat
assert 'let bureauAgentChatStore = BureauAgentChatStore()' in model
assert 'viewModel.bureauAgentChatStore.prepareIfNeeded()' in chat
assert 'final class BureauAgentChatStore: ObservableObject' in chat and '@ObservedObject var store: BureauAgentChatStore' in chat
assert 'sarah.bureau.agent-chat.local.v1' in chat
assert 'guard viewIsOpen else { return }' not in chat.split('private struct BureauAgentChatView:', 1)[1]
assert 'if viewIsOpen, thread == threadID, preview == .audio' in chat
native = chat.split('private struct BureauAgentChatView: View', 1)[1]
for needed in ('UIImage(named: "AgentChatDesktopIcon")', 'case audio', 'case video',
               'BureauAgentChatLocal.translate(payload)', 'viewModel.officeEvent(for: recipient)', 'Caméra désactivée'):
    assert needed in native, needed
for forbidden in ('WKWebView', 'URLSession', 'openURL', 'AVCaptureSession', 'startListening', 'requestRecordPermission'):
    assert forbidden not in native, forbidden
assert 'token == bureauAgentChatVoiceToken()' in model
assert 'allowModelDownload: false' in model
assert 'if allowModelDownload { ensureDownloaded(from: source, to: target) }' in engine
# Opening Translate Live must dismiss Agent Chat, regardless of optional launch parameters.
translation = chat.split('private func presentContinuousTranslation(', 1)[1].split('private func', 1)[0]
assert 'isShowingAgentChat = false' in translation
assert translation.index('isShowingAgentChat = false') < translation.index('isShowingLiveTranslation = true')

assets = root / "Assets.xcassets" / "AgentChatDesktopIcon.imageset"
manifest = json.loads((assets / "Contents.json").read_text())
assert manifest["images"] == [{"filename": "AgentChatDesktopIcon.png", "idiom": "universal"}]
icon = (assets / manifest["images"][0]["filename"]).read_bytes()
assert icon[:8] == b"\x89PNG\r\n\x1a\n" and icon[12:16] == b"IHDR"
assert struct.unpack(">IIBB", icon[16:26]) == (256, 256, 8, 6), "Expected approved 256x256 RGBA icon"
assert 'case .yohan, .esther: return "AgentChatDesktopIconBlue"' in native
assert 'case .sarah, .ethel: return "AgentChatDesktopIcon"' in native
assert 'AgentChatDesktopIconBlue' not in scene, "Sarah’s physical desktop keeps the pink icon"
blue = root / "Assets.xcassets" / "AgentChatDesktopIconBlue.imageset"
blue_manifest = json.loads((blue / "Contents.json").read_text())
assert blue_manifest["images"] == [{"filename": "AgentChatDesktopIconBlue.png", "idiom": "universal"}]
blue_icon = (blue / blue_manifest["images"][0]["filename"]).read_bytes()
assert blue_icon[:8] == b"\x89PNG\r\n\x1a\n" and blue_icon[12:16] == b"IHDR"
assert struct.unpack(">IIBB", blue_icon[16:26]) == (256, 256, 8, 6)
assert blue_icon != icon
print("PASS: Both desktop routes, pink Dock, shared observable store, local files and voice guards.")
