"""Run Create App's pure Swift merge tests without Xcode or a TestFlight build."""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
VIEW = ROOT / "SarahIA/SarahIA/Views/LAMAppStudioView.swift"

CASES = r'''
private func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError(label) }
}
private func execute(_ raw: String, on project: StudioProject) throws -> StudioProject {
    try StudioAgentEdits.applying(StudioAgentEdits.plan(raw), to: project, screenID: project.screens[0].id)
}
private func runSuite() throws {
    var base = StudioProject()
    base.screens.append(StudioScreen(name: "Traduction"))
    let first = base.screens[0].id, second = base.screens[1].id
    var manual = base
    manual.screens[1].name = "Hébreu"
    let add = try execute(##"[{"op":"layer+","kind":"button","text":"Continuer","dest":2}]"##, on: base)
    let merge = StudioProjectMerge()
    let both = merge.apply(base: base, agent: add, user: manual)
    check(!merge.hasConflicts && both.screens[0].elements[0].to == second && both.screens[1].name == "Hébreu",
          "non-overlapping screen edits")
    var later = both
    later.name = "Nom de Yoel"
    let undone = merge.apply(base: both, agent: manual, user: later)
    check(!merge.hasConflicts && undone.screens[0].elements.isEmpty && undone.screens[1].name == "Hébreu" && undone.name == "Nom de Yoel",
          "undo leaves earlier and later manual changes intact")
    var userLayer = add
    userLayer.screens[0].elements[0].text = "Mon bouton"
    let agentLayer = try execute(##"[{"op":"layer","i":1,"text":"Autre","color":"#121212"}]"##, on: add)
    let layerResult = merge.apply(base: add, agent: agentLayer, user: userLayer)
    check(merge.hasConflicts && layerResult.screens[0].elements[0].text == "Mon bouton"
        && layerResult.screens[0].elements[0].color == "#121212", "conflict only for the same field")
    var reorder = add
    reorder.screens.swapAt(0, 1)
    let reordered = merge.apply(base: add, agent: agentLayer, user: reorder)
    check(reordered.screens[0].id == second && reordered.screens[1].id == first &&
          reordered.screens[1].elements[0].text == "Autre", "address stable screen IDs")
    var userDelete = add
    userDelete.screens[0].elements = []
    let notResurrected = merge.apply(base: add, agent: agentLayer, user: userDelete)
    check(merge.hasConflicts && notResurrected.screens[0].elements.isEmpty, "user-deleted layer is not restored")
    let removeScreen = try execute(##"[{"op":"screen-","s":2}]"##, on: add)
    let actualRemoval = merge.apply(base: add, agent: removeScreen, user: add)
    check(!merge.hasConflicts && actualRemoval.screens.count == 1 && actualRemoval.screens[0].elements[0].to.isEmpty,
          "agent deletion removes inbound links")
    var protectScreen = add
    protectScreen.screens[1].name = "Nouveau nom"
    let protected = merge.apply(base: add, agent: removeScreen, user: protectScreen)
    check(merge.hasConflicts && protected.screens.count == 2 && protected.screens[0].elements[0].to == second,
          "manual screen edit preserves the screen and its links")
    var protectedUndo = both
    protectedUndo.screens[0].elements[0].text = "J’ai modifié le bouton"
    let undoLeavesUserLayer = merge.apply(base: both, agent: manual, user: protectedUndo)
    check(merge.hasConflicts && undoLeavesUserLayer.screens[0].elements[0].text == "J’ai modifié le bouton",
          "undo does not delete a button edited by the user")
    let fixture = ##"{"schema":"lam-studio-1","id":"fixture","name":"Démo Traduction","screens":[{"id":"accueil","name":"Accueil","w":390,"h":740,"bg":"#F5EFFA","elements":[{"id":"bouton","kind":"button","x":28,"y":110,"w":180,"h":48,"text":"Continuer","color":"#9A4971","ink":"#FFFFFF","font":22,"to":"traduction"}]},{"id":"traduction","name":"Traduction","w":390,"h":740,"bg":"#FFFFFF","elements":[{"id":"titre","kind":"text","x":28,"y":90,"w":330,"h":74,"text":"איפה רחוב פאווה?","color":"#222233","ink":"#222233","font":28,"to":""}]}]}"##
    let decoded = try JSONDecoder().decode(StudioProject.self, from: Data(fixture.utf8))
    let roundtripData = try JSONEncoder().encode(decoded)
    let roundtrip = try JSONDecoder().decode(StudioProject.self, from: roundtripData)
    check(roundtrip == decoded && decoded.screens[0].elements[0].to == decoded.screens[1].id &&
          decoded.screens[1].elements[0].text == "איפה רחוב פאווה?", "editable Hebrew JSON fixture round trip")
}
try runSuite()
print("9 Swift cases passed")
'''


def main():
    source = VIEW.read_text(encoding="utf-8")
    models = source[source.index("private struct StudioProject:"):source.index("private struct StudioJSONDocument:")]
    core = source[source.index("/// Les sorties"):source.index("@MainActor\nprivate final class StudioWorkspace")]
    with tempfile.TemporaryDirectory() as working_dir:
        script = Path(working_dir) / "main.swift"
        script.write_text("import Foundation\n\n" + models + core + CASES, encoding="utf-8")
        frontend = os.environ.get("SWIFT_FRONTEND")
        swift = [frontend, "-interpret"] if frontend else ["swift"]
        subprocess.run([*swift, "-module-cache-path", str(script.parent / "cache"), str(script)], check=True)


if __name__ == "__main__":
    main()
