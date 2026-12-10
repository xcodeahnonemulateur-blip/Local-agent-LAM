"""Capture actual localized SwiftUI screens, no Apple upload."""
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile

APP_ID = "com.localagentllm.apple"
LOCALES = {
    "fr-FR": ("fr", "fr_FR", "Chat", "Vision", "Apps", "Réglages", "À propos"),
    "en-US": ("en-US", "en_US", "Chat", "Vision", "Apps", "Settings", "About"),
    "he": ("he", "he_IL", "שיחה", "תצוגה", "יישומים", "הגדרות", "אודות"),
    "es-ES": ("es-ES", "es_ES", "Chat", "Visión", "Apps", "Ajustes", "Acerca de"),
    "ur": ("ur", "ur_PK", "گفتگو", "ویژن", "ایپس", "ترتیبات", "تعارف"),
}
NAMES = ("01-chat", "02-vision", "03-sidebar", "04-settings-top", "05-settings-bottom")
ACCEPTED_69 = {(1320,2868), (1290,2796), (1260,2736)}
OUT = Path("localized-captures").resolve()

def run(*args, **kwargs):
    print("+", *args, flush=True)
    return subprocess.run(list(map(str,args)), check=kwargs.pop("check", True), text=True, **kwargs)

def sim(*args, **kwargs):
    return run("xcrun", "simctl", *args, **kwargs)

def inventory(key):
    return json.loads(sim("list", "-j", key, stdout=subprocess.PIPE, timeout=40).stdout)[key]

def version(runtime):
    return tuple(map(int,re.findall(r"\d+",runtime["version"])))

def make_device():
    types = {x["name"]: x["identifier"] for x in inventory("devicetypes")}
    runtimes = sorted(
        (x for x in inventory("runtimes") if x.get("isAvailable") and ".iOS-" in x["identifier"] and x["version"].startswith("26.")),
        key=version, reverse=True,
    )
    for runtime in runtimes:
        for name in ("iPhone 17 Pro Max", "iPhone 16 Pro Max", "iPhone 16 Plus", "iPhone 15 Pro Max", "iPhone 14 Pro Max"):
            if name in types:
                p = sim("create", "LAM-localized-store-" + os.environ.get("GITHUB_RUN_ID","local"), types[name], runtime["identifier"],
                        stdout=subprocess.PIPE, timeout=60, check=False)
                if p.returncode == 0:
                    return p.stdout.strip(), name, runtime["version"]
    raise RuntimeError("No compatible iOS 26 runtime and eligible 6.9-inch iPhone found.")

def pattern(v):
    return json.dumps("^" + v + "$", ensure_ascii=False)

def flow(language, locale, chat, vision, apps, settings, about, *, complete):
    # Labels, not only identifiers, verify that the build really picked the intended language.
    # The installer is outside the translated surfaces and is dismissed if present.
    plan = f"""appId: {APP_ID}
---
- launchApp:
    permissions:
      all: deny
    arguments:
      AppleLanguages: "({language})"
      AppleLocale: "{locale}"
- waitForAnimationToEnd:
    timeout: 5000
- runFlow:
    when:
      visible:
        id: lam.engine.installer
    commands:
      - tapOn: "^Fermer$"
- runFlow:
    when:
      notVisible:
        id: sarah.menu.button
    commands:
      - extendedWaitUntil:
          visible: "^Fermer$"
          timeout: 90000
      - tapOn: "^Fermer$"
- extendedWaitUntil:
    visible:
      id: sarah.menu.button
    timeout: 45000
- assertVisible: {pattern(chat)}
- assertVisible: {pattern(vision)}
- assertVisible:
    id: sarah.composer.field
- takeScreenshot: 01-chat
- tapOn:
    id: sarah.mode.vision
- extendedWaitUntil:
    visible:
      id: sarah.vision.bureau
    timeout: 20000
- waitForAnimationToEnd:
    timeout: 3500
- takeScreenshot: 02-vision
- tapOn:
    id: sarah.mode.chat
- tapOn:
    id: sarah.menu.button
- assertVisible: {pattern(apps)}
- takeScreenshot: 03-sidebar
- tapOn: {pattern(settings)}
- extendedWaitUntil:
    visible: {pattern(settings)}
    timeout: 16000
- takeScreenshot: 04-settings-top
- swipe:
    direction: UP
    duration: 500
- scrollUntilVisible:
    element:
      text: {pattern(about)}
    direction: DOWN
    timeout: 9000
- takeScreenshot: 05-settings-bottom
"""
    if not complete:
        # The first run already supplied Chat, Vision and sidebar in this locale.
        first = plan.index("- takeScreenshot: 01-chat")
        last = plan.index("- tapOn:\n    id: sarah.menu.button", first)
        plan = plan[:first] + plan[last:]
        plan = plan.replace("- takeScreenshot: 03-sidebar\n", "")
    return plan

def verify_png(path):
    head = path.read_bytes()[:24]
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError(f"Bad PNG: {path.name}")
    width, height = struct.unpack(">II",head[16:24])
    if (width,height) not in ACCEPTED_69:
        raise RuntimeError(f"Unexpected size {width}×{height}: {path.name}")
    return width,height

def main():
    OUT.mkdir(exist_ok=True)
    udid, model, ios = make_device()
    results = {}
    try:
        sim("boot", udid, timeout=120)
        sim("bootstatus", udid, "-b", timeout=420)
        sim("ui", udid, "appearance", "dark", timeout=60)
        sim("status_bar", udid, "override", "--time", "9:41", "--batteryState", "unplugged", "--batteryLevel", "100", timeout=60, check=False)
        sim("install", udid, os.environ["APP_PATH"], timeout=180)
        with tempfile.TemporaryDirectory() as tmp:
            cases = Path(tmp)
            for loc, conf in LOCALES.items():
                target = OUT / loc
                target.mkdir(exist_ok=True)
                test = cases / f"case-{loc}.yaml"
                complete = loc == "fr-FR"
                test.write_text(flow(*conf, complete=complete), encoding="utf-8")
                sim("terminate", udid, APP_ID, timeout=35, check=False)
                try:
                    run("maestro", "--device", udid, "test", "--test-output-dir", target,
                        "--debug-output", target / "diagnostics", test, timeout=550)
                    images = list(target.rglob("*.png"))
                    verified = {}
                    for expected in (NAMES if complete else NAMES[-2:]):
                        matches = [p for p in images if p.name == expected+".png"]
                        if len(matches) != 1:
                            raise RuntimeError(f"Missing/ambiguous capture: {expected}")
                        raw = matches[0]
                        wh = verify_png(raw)
                        jpg = target / (expected + ".jpg")
                        run("sips", "-s", "format", "jpeg", "-s", "formatOptions", "best", raw, "--out", jpg, timeout=30)
                        verified[jpg.name] = wh
                    if (target/"04-settings-top.jpg").read_bytes() == (target/"05-settings-bottom.jpg").read_bytes():
                        raise RuntimeError("Settings top and bottom did not change.")
                    results[loc] = {"success":True,"screens":verified}
                except (RuntimeError, subprocess.SubprocessError) as err:
                    results[loc] = {"success":False,"error": str(err)}
    finally:
        sim("shutdown", udid, timeout=60, check=False)
        sim("delete", udid, timeout=60, check=False)
        (OUT/"report.json").write_text(json.dumps({"model":model,"runtime":ios,"results":results}, ensure_ascii=False, indent=2))
    if len(results) != len(LOCALES) or not all(v["success"] for v in results.values()):
        raise SystemExit("Some localized capture flows failed; inspect report.json. Nothing was uploaded to Apple.")

if __name__ == "__main__":
    main()
