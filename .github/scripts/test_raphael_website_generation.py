#!/usr/bin/env python3
"""Verify the real website brief and release path; optionally execute Swift matching."""
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
viewmodel = (root / "ViewModels/ChatViewModel.swift").read_text()
chat = (root / "Views/ChatScreenView.swift").read_text()
engine = (root / "Services/VAICodeEngine.swift").read_text()
inference = (root / "Services/AIService.swift").read_text()

assert "WebsiteBuildRequest(instruction: text, isRefinement: isRefinement)" in viewmodel
assert "instruction: request?.instruction" in viewmodel
assert "DEMANDE ORIGINALE DE L'UTILISATEUR" in viewmodel
assert "buildAndTestWebsite(prompt: prompt, refinesExisting: isRefinement)" in viewmodel
assert "VAICodeEngine.shared.resetCurrentWebProject()" not in viewmodel.split("public func completeWebsiteBrief(", 1)[1].split("private func realWebsitePrompt", 1)[0]
assert "viewModel.websiteBuildRequest?.isRefinement == true ? viewModel.websiteDraft : nil" in chat
assert "let previousProject = refinesExisting ? lastProject : nil" in engine
assert "existing: previousProject, revision: revision" in engine
assert "self.comparableWebsiteHTML(checked.html) == priorHTML" in engine
assert engine.index("completion(.failure(SarahRealWebsiteGenerationError.unchangedWebsite))") < engine.index("persistPassing(checked)")
assert "self.persistAgenticProject(project)" in engine
assert "case .failure(let error): completion(.failure(error)); return" in engine
assert 'QwenLocalCodeRuntime.shared.generate(' in inference.split("func generateLocalCodeDocument", 1)[1].split("func generateSyncResponse", 1)[0]
print("Website prompt preservation, new/refine separation, duplicate rejection and local model routing passed.")

swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift required for production website classifier (source wiring passed).")
brief = chat.split("public struct WebsiteBrief {", 1)[1].split("/// Parcours de création", 1)[0]
cases = '''
precondition(WebsiteBrief.shouldOpenBuilder(for: "Fais-moi un site pour le club de foot"))
precondition(WebsiteBrief.shouldOpenBuilder(for: "Crée un autre site en repartant de zéro"))
precondition(WebsiteBrief.isRefinementRequest("Modifie ce site et ajoute les horaires le dimanche"))
precondition(!WebsiteBrief.isRefinementRequest("Refais le site, mais c’est un nouveau site pour un autre client"))
precondition(!WebsiteBrief.isRefinementRequest("Crée un nouveau site pour mon portfolio"))
print("Swift website intent cases passed.")
'''
with tempfile.TemporaryDirectory() as work:
    src = Path(work) / "WebsiteIntent.swift"
    src.write_text("import Foundation\npublic struct WebsiteBrief {" + brief + "\n" + cases)
    subprocess.run([swift, str(src)], check=True)
