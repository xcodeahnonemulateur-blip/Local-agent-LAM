#!/usr/bin/env python3
"""Unsigned LAM QA: no accounts, no production data, no App Store upload."""
from PIL import Image
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
REPORT = Path(os.environ.get("LAM_SIM_ARTIFACTS", "ui-audit-artifacts")).resolve()
BASE = ROOT / ".maestro/qa1241"
APP_ID = "com.localagentllm.apple"

def patch():
    path = ROOT / "SarahIA/SarahIA/SarahIAApp.swift"
    text = path.read_text()
    old = """        if #available(iOS 16.2, *) {
            hostingController = UIHostingController(rootView: LAMAppLanguageRoot(LAMStudioIncomingHost(content: ContentView())))
        } else {
            hostingController = UIHostingController(rootView: LAMAppLanguageRoot(LAMStudioIncomingHost(content: LAMLegacyHomeView())))
        }"""
    new = """        let qaRequestsLegacy: Bool
        #if DEBUG && targetEnvironment(simulator)
        qaRequestsLegacy = UserDefaults.standard.bool(forKey: "lamQALegacy")
        #else
        qaRequestsLegacy = false
        #endif
        if #available(iOS 16.2, *), !qaRequestsLegacy {
            hostingController = UIHostingController(rootView: LAMAppLanguageRoot(LAMStudioIncomingHost(content: ContentView())))
        } else {
            hostingController = UIHostingController(rootView: LAMAppLanguageRoot(LAMStudioIncomingHost(content: LAMLegacyHomeView())))
        }"""
    if text.count(old) != 1:
        raise SystemExit("QA launch selector changed upstream; stop rather than testing the wrong interface.")
    path.write_text(text.replace(old, new))
    studio = ROOT / "SarahIA/SarahIA/Views/LAMAppStudioView.swift"
    content = studio.read_text()
    before = "        let p = StudioProject()\n        workspace.projects.append(p)"
    after = "        var p = StudioProject()\n        #if DEBUG && targetEnvironment(simulator)\n        var page = StudioScreen()\n        page.name = \"Détail QA 1241\"\n        page.bg = \"#153a78\"\n        var label = StudioLayer(kind: .text)\n        label.text = \"Destination QA 1241\"\n        label.color = \"#ffffff\"\n        page.elements = [label]\n        var link = StudioLayer(kind: .button)\n        link.text = \"Ouvrir détail QA\"\n        link.to = page.id\n        p.screens[0].bg = \"#6bd8b2\"\n        p.screens[0].elements = [link]\n        p.screens.append(page)\n        #endif\n        workspace.projects.append(p)"
    if content.count(before) != 1:
        raise SystemExit("Studio fixture anchor changed upstream.")
    studio.write_text(content.replace(before, after))

def run(command, *, timeout=120, check=True, **kwargs):
    print("+", " ".join(map(str, command)), flush=True)
    return subprocess.run(command, timeout=timeout, check=check, text=True, **kwargs)

def sim(*args, **kwargs):
    return run(["xcrun", "simctl", *args], **kwargs)

def data(key):
    return json.loads(sim("list", "-j", key, stdout=subprocess.PIPE).stdout)[key]

def version(runtime):
    return tuple(int(n) for n in re.findall(r"\d+", runtime.get("version", ""))[:3])

def select(name, candidates, runtimes, by_name, strategy, allow_any=False):
    for runtime in runtimes:
        devices = list(candidates)
        if allow_any:
            devices += [n for n in by_name if n.startswith("iPhone") and n not in devices]
        for device in devices:
            if device not in by_name:
                continue
            result = sim("create", f"LAM-QA-{name}", by_name[device], runtime["identifier"],
                         check=False, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20)
            udid = result.stdout.strip()
            if result.returncode == 0 and re.fullmatch(r"[0-9A-Fa-f-]{36}", udid):
                return udid, f"{device} · iOS {runtime.get('version')} · {strategy}"
    return None

def measure(target, name, rgb):
    path = next((p for p in target.rglob("*.png") if p.stem == name), None)
    if path is None:
        raise RuntimeError(f"{name}: capture absente")
    im = Image.open(path).convert("RGB")
    pixels = im.load()
    def bounds(y):
        vals = [x for x in range(im.width) if max(abs(a - b) for a,b in zip(pixels[x,y],rgb)) <= 12]
        return (min(vals), max(vals), len(vals)) if vals else None
    ys = [y for y in range(im.height) if (b := bounds(y)) and b[2] >= .30 * im.width]
    if not ys:
        raise RuntimeError(f"{name}: fond de la maquette introuvable")
    a,b = ys[0],ys[-1]
    left,right,filled = bounds((a+b)//2)
    assert abs((left+right)/2 - im.width/2) < im.width*.017, f"{name}: bord droit asymétrique ({left}, {right})"
    assert filled >= (right-left)*.96, f"{name}: fond interrompu"
    top = bounds(a + int(.041 * (b-a)))
    assert top and top[2] >= filled*.57, f"{name}: fond en haut non confirmé"
    return im.height, a,b,right-left+1

def outcome(xml):
    if not xml.exists():
        return "aucun rapport JUnit"
    try:
        cases = list(ET.parse(xml).iter("testcase"))
        failures = sum(case.find("failure") is not None or case.find("error") is not None for case in cases)
        return f"{len(cases)} scénario(s), {failures} erreur(s)"
    except ET.ParseError:
        return "rapport JUnit incomplet"

def test():
    REPORT.mkdir(parents=True, exist_ok=True)
    devices = {d["name"]: d["identifier"] for d in data("devicetypes") if d["name"].startswith("iPhone")}
    ios = sorted([d for d in data("runtimes") if ".iOS-" in d["identifier"] and d.get("isAvailable")],
                 key=version, reverse=True)
    modern = [d for d in ios if version(d) >= (16, 2)]
    old = [d for d in ios if version(d)[:1] == (15,) and version(d) >= (15, 5)]
    bundle = Path(os.environ["APP_PATH"])
    model_status = " ; ".join(f"{label} : {'fichier vérifié présent' if (bundle / file).is_file() else 'indisponible'}" for label, file in [
        ("Qwen", "LegacyModels/qwen2.5-0.5b-instruct-q2_k.gguf"), ("Whisper", "WhisperModels/ggml-base.bin")])
    report = ["# Audit ciblé Studio de LAM 1241", "",
              "Test d'un binaire simulateur ; aucun appareil physique ni App Store Connect.",
              model_status + ". Aucun test d’inférence ou reconnaissance audio ; ML Kit non validé.",
              "Raphaël : sortie synthétique locale, pas une validation du moteur IA.",
              "Aucun test physique micro/Watch, pincement à deux doigts ou transfert en arrière-plan.", ""]
    failures = 0

    for size in ("standard", "compact"):
        choice = None
        if size == "compact" and old:
            choice = select(size, ["iPhone 7"], old, devices, "vrai runtime iOS 15 dans Simulator")
        if choice is None:
            selection = ["iPhone 14", "iPhone 15", "iPhone 16", "iPhone 17"] if size == "standard" else [
                "iPhone SE (3rd generation)", "iPhone SE (2nd generation)"]
            choice = select(size, selection, modern, devices,
                            "interface moderne" if size == "standard" else "interface iOS 15 forcée, OS récent",
                            allow_any=size == "standard")
        if choice is None:
            report += [f"- {size} : **non exécuté**, aucun format compatible sur ce Mac."]
            failures += 1
            continue
        udid, description = choice
        report += ["", f"## {size} — {description}"]
        try:
            sim("boot", udid, check=False, timeout=45)
            sim("bootstatus", udid, "-b", timeout=480)
            sim("ui", udid, "appearance", "dark", check=False)
            sim("install", udid, os.environ["APP_PATH"], timeout=180)
            flows = [("studio", "studio.yaml")]
            group = REPORT / size
            group.mkdir(exist_ok=True)
            for label, flow in flows:
                target = group / label
                target.mkdir(exist_ok=True)
                xml = target / "junit.xml"
                prefix = "legacy" if size == "compact" else "sarah"
                cmd = ["maestro", "--device", udid, "test",
                       "--format", "junit", "--output", str(xml),
                       "--debug-output", str(target), "--test-output-dir", str(target),
                       "-e", f"QA_LEGACY={'true' if size == 'compact' else 'false'}",
                       "-e", f"QA_PREFIX={prefix}", str(BASE / flow)]
                try:
                    with (target / "run.log").open("w") as log:
                        r = run(cmd, timeout=470, check=False, stdout=log, stderr=subprocess.STDOUT)
                    status = r.returncode
                    if status:
                        print((target / "run.log").read_text(errors="replace")[-2200:], flush=True)
                except subprocess.TimeoutExpired:
                    status = 124
                if not status:
                    try:
                        h,a,b,w = measure(target, "01-view", (107,216,178))
                        _,_,_,dw = measure(target, "02-destination", (21,58,120))
                        assert abs(dw-w) <= max(4, w*.025), "largeur différente après navigation"
                        report.append(f"- Fond : largeur centrée {w}px ; page liée {dw}px ; fond détecté en haut.")
                        start = f"50%,{100*(b-.012*(b-a))/h:.2f}%"
                        end = f"50%,{100*(b-.32*(b-a))/h:.2f}%"
                        home = ["maestro", "--device", udid, "test", "--debug-output", str(target / "home"), "-e", f"HOME_START={start}", "-e", f"HOME_END={end}", str(BASE / "home.yaml")]
                        result = run(home,timeout=140,check=False)
                        report.append(f"- Geste Accueil et réouverture : {'PASSÉ' if not result.returncode else 'NON VALIDÉ'}")
                        status = result.returncode
                    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
                        report.append(f"- Contrôle des captures/geste : {error}")
                        status = 1
                if status:
                    failures += 1
                    sim("io", udid, "screenshot", str(target / "echec.png"), check=False)
                report.append(f"- {label} : {'ÉCHEC / À LIRE' if status else 'PASSÉ'} ({outcome(xml)}).")
        except (OSError, subprocess.SubprocessError) as error:
            failures += 1
            report.append(f"- **Non exécuté** : installation/démarrage impossible ({type(error).__name__}).")
        finally:
            sim("shutdown", udid, timeout=60, check=False)
            sim("delete", udid, timeout=60, check=False)
    report.append(f"\n{failures} échec(s) ou parcours non exécuté(s).")
    summary = "\n".join(report) + "\n"
    (REPORT / "rapport.md").write_text(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
            out.write(summary)
    print(summary)
    return int(bool(failures))

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in {"patch", "test"}:
        raise SystemExit("usage: lam_qa_1235.py patch|test")
    if sys.argv[1] == "patch":
        patch()
    else:
        raise SystemExit(test())
