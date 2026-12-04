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

assert 'installAgentChatIcon(on: desktopScreen' in scene
assert 'installAgentChatIcon(on: display' in scene
assert 'view.hitTest(point, options:' in scene and '.categoryBitMask: Self.agentChatHitCategory' in scene
assert 'UIAccessibilityCustomAction(name: "Ouvrir Agent Chat sur le Mac de Sarah"' in scene
assert 'context.coordinator.openAgentChat = openAgentChat' in scene
assert 'isShowingAgentChat = true' in chat
assert '.sheet(isPresented: $isShowingAgentChat) {' in chat and 'BureauAgentChatView(viewModel: viewModel)' in chat
native = chat.split('private struct BureauAgentChatView: View', 1)[1]
for needed in ('UIImage(named: "AgentChatDesktopIcon")', 'sarah.bureau.agent-chat.local.v1', 'case audio', 'case video',
               'BureauAgentChatLocal.translate(payload)', 'viewModel.officeEvent(for: recipient)', 'Caméra désactivée'):
    assert needed in native, needed
for forbidden in ('WKWebView', 'URLSession', 'openURL', 'AVCaptureSession', 'startListening', 'requestRecordPermission'):
    assert forbidden not in native, forbidden
assert 'token == bureauAgentChatVoiceToken()' in model
assert 'allowModelDownload: false' in model
assert 'if allowModelDownload { ensureDownloaded(from: source, to: target) }' in engine
assert 'isShowingAgentChat = false' in chat.split('private func presentContinuousTranslation()', 1)[1].split('private func', 1)[0]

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
print("PASS: Native route, pink Dock icon, blue/pink contact marks, local files/voice guards.")
