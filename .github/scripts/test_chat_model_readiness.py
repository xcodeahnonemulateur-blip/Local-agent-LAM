"""Source regression guards: all local conversation paths select the same ready model."""
from pathlib import Path

root = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
downloader = (root / "Services" / "BackgroundModelDownloader.swift").read_text()
ai = (root / "Services" / "AIService.swift").read_text()
vm = (root / "ViewModels" / "ChatViewModel.swift").read_text()
ui = (root / "ContentView.swift").read_text()
resolver = downloader.split("static var readyConversationModelURL:")[1].split("static func requestConversationModelInstaller")[0]
assert resolver.index("SarahEnginePackInstaller.chatURL") < resolver.index("isLocalGGUFAllowed()")
assert resolver.count("hasGGUFHeader(") == 2
assert resolver.index("isLocalGGUFAllowed()") < resolver.index("return LegacyBundledModel.locate()")
assert "startQwenModelDownload()" not in resolver
assert "static var ready: Bool { chatURL != nil }" in ui
assert 'if bundledLiteChatURL != nil { return SarahPackCopy.text("0,5B · ultra-léger intégré") }' in ui
assert 'modelURL.lastPathComponent == LegacyBundledModel.basename + ".gguf"' in ai
assert "if compact { modelParams.n_gpu_layers = 0 }" in ai
code_generator = ai.split("public func generateLocalCodeDocument(")[1].split("public func generateSyncResponse(")[0]
assert "readyConversationModelURL" not in code_generator
chat_gate = ai.split("// Only genuine generative inference for conversation;")[1].split("/// Compréhension conversationnelle")[0]
assert "readyConversationModelURL" in chat_gate
assert "requestConversationModelInstaller()" in chat_gate
assert "startQwenModelDownload()" not in chat_gate
generator = ai.split("public func generateLocalAssistantResponse(")[1].split("public func generateLocalCodeDocument(")[0]
assert "guard let modelURL = BackgroundModelDownloader.readyConversationModelURL" in generator
bureau = vm.split("static func reply(to text: String, as agent: AgentType, history: String)")[1].split("/// ViewModel principal")[0]
assert "guard let modelURL = BackgroundModelDownloader.readyConversationModelURL" in bureau
assert "requestConversationModelInstaller()" in bureau
assert "SarahEngineInstallRequested" in downloader and "SarahEngineInstallRequested" in ui
assert "isRuntimeLinked" in chat_gate and "isRuntimeLinked" in bureau
pack_lookup = ui.split("private static func installed(_ asset: Asset)", 1)[1].split("static var chatURL", 1)[0]
assert 'asset.name.hasSuffix(".gguf")' in pack_lookup and "file.read(upToCount: 4)" in pack_lookup
assert "engine.refreshInstallationStatus()" in ui
print("Chat and Bureau shared model readiness checks passed")
