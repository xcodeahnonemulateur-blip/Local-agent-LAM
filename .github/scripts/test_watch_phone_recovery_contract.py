#!/usr/bin/env python3
"""Source contract checks for Watch↔iPhone Translate Live recovery."""
from pathlib import Path
import re
r=Path(__file__).resolve().parents[2] / "SarahIA"
watch=(r/"SarahiaWatch/SarahiaWatchApp.swift").read_text()
services=r/"SarahIA/Services"
bridge=(services/"SarahWatchBridge.swift").read_text()
live=(services/"LiveTranslationSession.swift").read_text()
assert '"type": "watch.resume"' in watch and 'type == "watch.resume"' in bridge
for k in ("requestedAt","sessionStartedAt","stoppedAt","terminal"):
    assert f'"{k}"' in watch and f'"{k}"' in bridge,k
assert 'case temporarilyUnavailable = 0' in live
assert 'case consumed = 1' in live and 'case resumeRequired = 2' in live
assert 'var reply = Data([receipt.rawValue])' in bridge
assert 'reply.append(json)' in bridge and 'let status = reply?.first' in watch
assert 'Data(reply.dropFirst())' in watch and 'updatedAt > max(lastTranscriptAt, languageChangeFloor)' in watch
queued=bridge.split('func session(_ session: WCSession, didReceiveUserInfo',1)[1].split('func session(',1)[0]
assert 'type == "watch.resume"' in queued and 'scheduleLocalLaunchNotice' in queued
assert 'sessionAt > self.suppressedLaunchAt' in queued
assert 'settings.notificationCenterSetting == .enabled' in bridge
assert 'if status == 1' in watch and 'self.backlog.insert(contentsOf: chunks, at: 0)' in watch
assert 'guard sessionAt > suppressedLaunchAt' in bridge
assert 'guard isActive, microphoneSource == .watch else { return .resumeRequired }' in live
assert re.search(r'isResume\s*&&\s*live\.isActive',bridge)
assert 'session.activate(options: [])' in watch
start=live.split("public func start() {",1)[1].split("public func startPhone(",1)[0]
assert "self.startupEpoch == epoch, self.awaitingWatchStart" in start
stop=live.split("public func stop(notifyWatch: Bool)",1)[1].split("public func clearTranscript",1)[0]
assert stop.index("awaitingWatchStart = false") < stop.index("guard isActive")
assert stop.index("SarahWatchBridge.shared.requestStop()") < stop.index("guard isActive")
assert 'self.start(mode: "translate", phoneRequestedAt: message["requestedAt"] as? Double)' in watch
assert "phoneRequestedAt.map { Date(timeIntervalSince1970: $0) } ?? Date()" in watch
watch_start=live.split("public func startFromWatch()",1)[1].split("func ingestWatchPCM",1)[0]
assert "microphoneSource = .watch" in watch_start
assert "pipeline.startPipeline" in watch_start
assert "setCategory(.playback" in watch_start
for phone_capture in ("requestMicrophonePermission", "startAudioEngine(", "startPhone(", "inputNode"):
    assert phone_capture not in watch_start, phone_capture
print("PASS: matching resume/stop epoch, no delayed restart after Stop, packet status, retry buffer and no cross-device mic takeover.")
