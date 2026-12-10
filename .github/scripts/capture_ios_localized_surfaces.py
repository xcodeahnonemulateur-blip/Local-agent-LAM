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
    stopApp: true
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

def optional_sim(lifecycle, *args, timeout):
    try:
        response = sim(*args, timeout=timeout, check=False)
        if response.returncode:
            lifecycle.append(f"Optional {args[0]} returned {response.returncode}.")
    except (OSError, subprocess.TimeoutExpired) as err:
        lifecycle.append(f"Optional {args[0]} failed: {err}")


def require_installation(udid):
    response = sim("get_app_container", udid, APP_ID, "app", stdout=subprocess.PIPE, timeout=50)
    if not response.stdout.strip().endswith(".app"):
        raise RuntimeError("The installed simulator app is not ready.")


def prepare_device(udid, lifecycle):
    sim("boot", udid, timeout=120)
    sim("bootstatus", udid, "-b", timeout=420)
    sim("install", udid, os.environ["APP_PATH"], timeout=180)
    require_installation(udid)
    optional_sim(lifecycle, "ui", udid, "appearance", "dark", timeout=40)
    optional_sim(lifecycle, "status_bar", udid, "override", "--time", "9:41",
                 "--batteryState", "unplugged", "--batteryLevel", "100", timeout=40)


def main():
    OUT.mkdir(exist_ok=True)
    udid = model = ios = None
    results = {}
    lifecycle = []
    repaired = False
    try:
        udid, model, ios = make_device()
        try:
            prepare_device(udid, lifecycle)
        except (RuntimeError, subprocess.SubprocessError) as err:
            lifecycle.append(f"Initial setup failed: {err}")
            optional_sim(lifecycle, "shutdown", udid, timeout=60)
            repaired = True
            prepare_device(udid, lifecycle)
        with tempfile.TemporaryDirectory() as tmp:
            cases = Path(tmp)
            for loc, conf in LOCALES.items():
                target = OUT / loc
                target.mkdir(exist_ok=True)
                test = cases / f"case-{loc}.yaml"
                complete = loc == "fr-FR"
                test.write_text(flow(*conf, complete=complete), encoding="utf-8")
                try:
                    # Maestro launchApp(stopApp: true) handles relaunch; a second
                    # simctl terminate can hang before the first locale even starts.
                    try:
                        require_installation(udid)
                    except (RuntimeError, subprocess.SubprocessError) as err:
                        lifecycle.append(f"{loc} readiness failed: {err}")
                        if repaired:
                            raise
                        repaired = True
                        optional_sim(lifecycle, "shutdown", udid, timeout=60)
                        prepare_device(udid, lifecycle)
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
    except (RuntimeError, subprocess.SubprocessError) as err:
        lifecycle.append(f"Setup failed: {err}")
    finally:
        # Write partial results even when Simulator's own cleanup stops responding.
        report = {"model":model,"runtime":ios,"results":results,"lifecycle":lifecycle}
        (OUT/"report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
        if udid:
            optional_sim(lifecycle, "shutdown", udid, timeout=60)
            optional_sim(lifecycle, "delete", udid, timeout=60)
            (OUT/"report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
    if len(results) != len(LOCALES) or not all(v["success"] for v in results.values()):
        raise SystemExit("Some localized capture flows failed; inspect report.json. Nothing was uploaded to Apple.")

if __name__ == "__main__":
    main()
