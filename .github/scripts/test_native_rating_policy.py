"""Static regression guards for the native rating entry point (no App Store account)."""
from pathlib import Path

source = (Path(__file__).resolve().parents[2] / "SarahIA/SarahIA/ContentView.swift").read_text()
required = [
    "now - reviewFirstUse >= 14 * day",
    "now - reviewLastAttempt >= 180 * day",
    "version != reviewLastVersion",
    ".onChange(of: viewModel.isGeneratingResponse)",
    "guard !isGenerating else { return }",
    "Task.sleep(nanoseconds: 8_000_000_000)",
    "!Task.isCancelled",
    "let scene = reviewSceneIfIdle()",
    "!viewModel.isContinuousConversationActive",
    "!viewModel.isMicRunning",
    "!viewModel.isGeneratingResponse",
    "!LiveTranslationSession.shared.isActive",
    "root.presentedViewController == nil",
    "!window.hasReviewBlockingInput",
    "AppStore.requestReview(in: scene)",
    "SKStoreReviewController.requestReview(in: scene)"
]
for part in required:
    assert part in source, f"Native rating policy missing: {part}"
assert source.count("requestReview(in: scene)") == 2  # one current and one iOS 15-compatible path
print("Native rating policy source guards passed")
