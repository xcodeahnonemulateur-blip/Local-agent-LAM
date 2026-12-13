#!/usr/bin/env python3
"""Unsigned LAM test: compact route, iPad and screenshots. No accounts or model downloads."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
REPORT = Path(os.environ.get("LAM_SIM_ARTIFACTS", "ui-device-results")).resolve()
BASE = ROOT / ".maestro/qa1236"


def patch():
    path = ROOT / "SarahIA/SarahIA/SarahIAApp.swift"
    text = path.read_text()
    old = "        if #available(iOS 16.2, *) {\n            hostingController = UIHostingController(rootView: LAMAppLanguageRoot(ContentView()))"
    new = """        let qaRequestsCompact: Bool
        #if DEBUG && targetEnvironment(simulator)
        qaRequestsCompact = UserDefaults.standard.bool(forKey: "lamQACompact")
        #else
        qaRequestsCompact = false
        #endif
        if #available(iOS 16.2, *), !qaRequestsCompact {
            hostingController = UIHostingController(rootView: LAMAppLanguageRoot(ContentView()))"""
    assert text.count(old) == 1, "The app's entry route changed; do not test the wrong interface."
    path.write_text(text.replace(old, new))


def cmd(*args, timeout=100, check=True, **kwargs):
    return subprocess.run(args, timeout=timeout, check=check, text=True, **kwargs)


def sim(*args, **kwargs):
    return cmd("xcrun", "simctl", *args, **kwargs)


def devices():
    result = json.loads(sim("list", "devices", "available", "-j", capture_output=True).stdout)
    flatten = [(runtime, d) for runtime, entries in result["devices"].items()
               if ".iOS-" in runtime for d in entries if d.get("isAvailable")]
    return sorted(flatten, key=lambda x: tuple(int(n) for n in re.findall(r"\d+", x[0])), reverse=True)


def choose(group, pool):
    if group == "compact":
        for name in ("iPhone 7", "iPhone SE (3rd generation)", "iPhone SE (2nd generation)"):
            for runtime, d in pool:
                if d["name"] == name:
                    return runtime, d
        return None
    for runtime, d in pool:
        if d["name"].startswith("iPad"):
            return runtime, d
    return None


def create_compact_if_possible(exact_only=False):
    inputs = json.loads(sim("list", "devicetypes", "-j", capture_output=True).stdout)
    runtimes = json.loads(sim("list", "runtimes", "-j", capture_output=True).stdout)["runtimes"]
    types = {x["name"]: x["identifier"] for x in inputs["devicetypes"]}
    allowed = [r for r in runtimes if ".iOS-" in r["identifier"] and r.get("isAvailable")]
    models = ("iPhone 7",) if exact_only else ("iPhone 7", "iPhone SE (3rd generation)", "iPhone SE (2nd generation)")
    for model in models:
        if model not in types:
            continue
        for runtime in reversed(allowed):
            if model == "iPhone 7" and not runtime["version"].startswith("15."):
                continue
            outcome = sim("create", "LAM compact QA", types[model], runtime["identifier"],
                          check=False, capture_output=True, timeout=30)
            uuid = outcome.stdout.strip()
            if outcome.returncode == 0 and re.fullmatch(r"[a-fA-F0-9-]{36}", uuid):
                return runtime["identifier"], {"name": model, "udid": uuid, "state": "Shutdown"}
    return None


def audit():
    REPORT.mkdir(parents=True, exist_ok=True)
    pool = devices()
    report = ["# Audit iPhone et iPad LAM", "",
              "App LAM compilée pour simulateur. Le scénario compact force le vrai écran iOS 15 sur un SE si iOS 15 n'est pas disponible.",
              "Pas de test d’inférence ML Kit, de micro Watch, ni d’appareil physique.", ""]
    failures = 0
    matrix = {
        "iPad": ROOT / ".maestro/ipad-translate-live.yaml",
        "compact": BASE / "compact-toolbar.yaml",
    }
    if os.environ.get("LAM_QA_IPAD_ONLY") == "1":
        matrix.pop("compact")
    compact_settings = os.environ.get("LAM_QA_COMPACT_SETTINGS_ONLY") == "1"
    if compact_settings:
        matrix = {"compact": BASE / "compact-settings.yaml"}
        # Try to boot an exact model even when the runner does not precreate it.
        exact = choose("compact", [entry for entry in pool if entry[1]["name"] == "iPhone 7" and ".iOS-15-" in entry[0]])
        if exact is None:
            exact = create_compact_if_possible(exact_only=True)
        if exact is not None:
            pool.insert(0, exact)
    for group, flow in matrix.items():
        dest = REPORT / group
        dest.mkdir(exist_ok=True)
        if not flow.is_file():
            raise SystemExit(f"Scénario manquant: {flow}")
        candidate = choose(group, pool) or (create_compact_if_possible() if group == "compact" else None)
        if candidate is None:
            report.append(f"- {group}: non exécuté (modèle de simulateur indisponible).")
            failures += 1
            continue
        runtime, device = candidate
        udid = device["udid"]
        description = f'{device["name"]} / {runtime.split(".")[-1]}'
        try:
            if device["state"] != "Booted":
                sim("boot", udid, timeout=80)
            sim("bootstatus", udid, "-b", timeout=480)
            sim("ui", udid, "appearance", "dark", check=False)
            if group == "iPad":
                with (dest / "runner.log").open("w") as log:
                    result = cmd("bash", str(ROOT / ".github/scripts/run_lam_ipad_qa.sh"), udid,
                                 os.environ["APP_PATH"], str(dest), timeout=480, check=False,
                                 stdout=log, stderr=subprocess.STDOUT)
            else:
                sim("install", udid, os.environ["APP_PATH"], timeout=180)
                with (dest / "run.log").open("w") as log:
                    result = cmd("maestro", "--device", udid, "test", "--format", "junit",
                                 "--output", str(dest / "junit.xml"), "--test-output-dir", str(dest),
                                 "--debug-output", str(dest), str(flow), timeout=900 if compact_settings else 480,
                                 check=False, stdout=log, stderr=subprocess.STDOUT)
            report.append(f"- {group} ({description}) : {'PASSÉ' if result.returncode == 0 else 'ÉCHEC / À LIRE'}.")
            failures += int(result.returncode != 0)
            if result.returncode:
                sim("io", udid, "screenshot", str(dest / "echec.png"), check=False)
        except (OSError, subprocess.SubprocessError) as error:
            report.append(f"- {group} ({description}) : non terminé ({type(error).__name__}).")
            failures += 1
        finally:
            sim("shutdown", udid, timeout=120, check=False)
    summary = "\n".join(report) + "\n"
    (REPORT / "rapport.md").write_text(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
            out.write(summary)
    print(summary)
    return int(bool(failures))


if __name__ == "__main__":
    if sys.argv[1:] == ["patch"]:
        patch()
    elif sys.argv[1:] == ["test"]:
        raise SystemExit(audit())
    else:
        raise SystemExit("use patch | test")
