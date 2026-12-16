#!/usr/bin/env python3
"""Source contracts plus portable Swift execution if swift is installed."""
import pathlib, shutil, subprocess, sys, tempfile
p = pathlib.Path(sys.argv[1]) if len(sys.argv)>1 else pathlib.Path("SarahIA/SarahIA/Services/AIService.swift")
source = p.read_text()
entry = source.split("public func generateLocalAssistantResponse(",1)[1].split("/// Génération de code issue exclusivement",1)[0]
assert entry.count("generate(using: compact, allowFallback: false)") == 1
assert entry.count("generate(using: modelURL, allowFallback: true)") == 1
assert "if allowFallback, case let .failure(error) = result" in entry
assert "compact.standardizedFileURL != url.standardizedFileURL" in entry
assert "case 1002, 1003, 1005: return true" in entry
assert 'guard runtimeError.domain == "SarahQwenRuntime" else { return false }' in entry
assert "compact = LegacyBundledModel.locate()" in entry
assert "completion(result.flatMap" in entry
assert "startQwenModelDownload()" not in entry
print("Conversation fallback guards passed (one retry, signed bundle, same URL rejected, purpose bounded).")
if swift := shutil.which("swift"):
    swift_body = "public func generateLocalAssistantResponse(" + entry
    fixture = """import Foundation
enum BackgroundModelDownloader { static var readyConversationModelURL: URL? }
enum LegacyBundledModel { static var candidate: URL?; static func locate() -> URL? { candidate } }
enum SarahEnginePackInstaller { static let tier = "Lite" }
enum SarahChatPolicy {
    static let systemPrompt = "test"
    static func isExplicitCodingRequest(_ s: String)->Bool {false}
    static func looksLikeUnrequestedCode(_ s: String)->Bool {false}
}
class SemanticMemoryIndex {
    static let shared = SemanticMemoryIndex()
    func findRelevantContext(query: String) -> String? {nil}
}
class QwenLocalCodeRuntime {
    static let shared = QwenLocalCodeRuntime()
    var planned: [Result<String,Error>] = []
    var urls: [URL] = []
    func generate(modelURL:URL, system:String,user:String,maxTokens:Int,completion:@escaping(Result<String,Error>)->Void) {
       urls.append(modelURL); completion(planned.removeFirst())
    }
}
final class TestHost {
 struct Exchange {let userText:String;let assistantResponse:String}
 func getRecentExchanges() -> [Exchange] {[]}
""" + swift_body + """
}
let main = URL(fileURLWithPath:"/pack.gguf")
let small = URL(fileURLWithPath:"/bundled.gguf")
let engine = QwenLocalCodeRuntime.shared
func failure(_ code:Int,_ domain:String="SarahQwenRuntime")->Result<String,Error>{.failure(NSError(domain:domain,code:code))}
func test(_ preferred:URL?, _ compact:URL?, _ planned:[Result<String,Error>], _ expected:[URL], _ code:Int?) {
    BackgroundModelDownloader.readyConversationModelURL=preferred
    LegacyBundledModel.candidate=compact
    engine.urls=[];engine.planned=planned
    var callback=0
    TestHost().generateLocalAssistantResponse(prompt:"question") { result in
        callback += 1
        switch result {
        case .success(let value): precondition(code == nil && value=="ok")
        case .failure(let e): precondition((e as NSError).code==code)
        }
    }
    precondition(callback == 1 && engine.urls == expected && engine.planned.isEmpty)
}
for n in [1002,1003,1005] {test(main,small,[failure(n),.success("ok")],[main,small],nil)}
test(main,small,[failure(1002),failure(1005)],[main,small],1005)
test(main,small,[failure(1002,"another")],[main],1002)
test(main,small,[failure(1007)],[main],1007)
test(main,nil,[failure(1002)],[main],1002)
test(small,small,[failure(1002)],[small],1002)
test(main,small,[.success("ok")],[main],nil)
test(nil,nil,[],[],425)
print("10 Swift fixture cases passed.")
"""
    with tempfile.TemporaryDirectory() as tmp:
        f=pathlib.Path(tmp)/"main.swift"
        f.write_text(fixture)
        subprocess.run([swift,str(f)],check=True,timeout=60)
else:
    print("Swift runtime fixtures not executed (no Swift compiler in this environment).")
