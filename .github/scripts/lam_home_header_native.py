#!/usr/bin/env python3
"""Measure production SwiftUI header positions from real iOS Simulator accessibility trees."""
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import time

BUNDLE = "com.localagentllm.apple"
ROOT = Path(__file__).resolve().parents[2]
ARTIFACT = Path(os.environ.get("LAM_HEADER_ARTIFACTS", "home-header-native")).resolve()
# Dark, fresh, portrait device. Match the PNG width to the calibrated model/scale
# before comparing its actual accessibility points. Unsupported profiles are never passes.
PRO = {
    "iPhone 11 Pro": (375, 3), "iPhone 11 Pro Max": (414, 3),
    "iPhone 12 Pro": (390, 3), "iPhone 12 Pro Max": (428, 3),
    "iPhone 13 Pro": (390, 3), "iPhone 13 Pro Max": (428, 3),
    "iPhone 14 Pro": (393, 3), "iPhone 14 Pro Max": (430, 3),
    "iPhone 15 Pro": (393, 3), "iPhone 15 Pro Max": (430, 3),
    "iPhone 16 Pro": (402, 3), "iPhone 16 Pro Max": (440, 3),
    "iPhone 17 Pro": (402, 3), "iPhone 17 Pro Max": (440, 3),
}
COMPACT = {
    "iPhone 7": (375, 2), "iPhone 8": (375, 2),
    "iPhone SE (2nd generation)": (375, 2),
    "iPhone SE (3rd generation)": (375, 2),
}
BOUNDS = re.compile(r"^\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]$")


def run(*cmd, timeout=60, check=True, **kwargs):
    return subprocess.run(cmd, check=check, timeout=timeout, text=True, **kwargs)


def sim(*cmd, **kwargs):
    return run("xcrun", "simctl", *cmd, **kwargs)


def sim_json(kind):
    return json.loads(sim("list", kind, "-j", capture_output=True).stdout)


def version(value):
    return tuple(int(s) for s in re.findall(r"\d+", value)[:3])


def png_size(file):
    header = file.read_bytes()[:24]
    if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise ValueError("Invalid screenshot PNG")
    return struct.unpack(">II", header[16:24])


def nodes(root):
    if not isinstance(root, dict):
        return
    yield root
    for child in root.get("children") or []:
        yield from nodes(child)


def matching_rect(tree, resource_id):
    hits = []
    for node in nodes(tree):
        attrs = node.get("attributes") or {}
        if attrs.get("resource-id") != resource_id:
            continue
        match = BOUNDS.fullmatch(attrs.get("bounds") or "")
        if match:
            bounds = tuple(map(int, match.groups()))
            if bounds[2] > bounds[0] and bounds[3] > bounds[1]:
                hits.append(bounds)
    if len(set(hits)) != 1:
        raise ValueError(f"{resource_id}: expected one actual control frame, got {hits}")
    return hits[0]


def verify(tree, prefix, width):
    menu = matching_rect(tree, prefix + ".menu.button")
    vision = matching_rect(tree, prefix + ".mode.vision")
    chat = matching_rect(tree, prefix + ".mode.chat")
    left, right = sorted((vision, chat))
    used = (left[0] + right[2]) / 2
    metrics = {"menu": menu, "vision": vision, "chat": chat, "pair_center": used,
               "screen_center": width / 2, "center_error_points": used - width / 2}
    assert abs(menu[0] - 12) <= 2, f"menu is not against its leading inset: {metrics}"
    assert abs(used - width / 2) <= 2, f"mode pair is not centered: {metrics}"
    assert min(min(x[2] - x[0], x[3] - x[1]) for x in (menu, vision, chat)) >= 43, (
        f"control hit area is below 44 pt (1 pt rounding allowed): {metrics}")
    assert left[0] - menu[2] >= 6 and right[0] - left[2] >= 6, f"overlap: {metrics}"
    assert right[2] <= width - 12 and all(abs(x[1] - menu[1]) <= 2 for x in (vision, chat)), (
        f"outside one visible row: {metrics}")
    return metrics


def patch_checkout():
    # Simulator-only setup. Don't touch the header or changing/tap actions; merely
    # skip Downloads onboarding and provide the actual legacy home without an iOS 15 runtime.
    path = ROOT / "SarahIA/SarahIA/SarahIAApp.swift"
    source = path.read_text()
    old = (
        "        let isNormalLaunch = connectionOptions.urlContexts.isEmpty &&\n"
        "            connectionOptions.notificationResponse == nil &&\n"
        "            connectionOptions.userActivities.isEmpty &&\n"
        "            connectionOptions.shortcutItem == nil\n"
        "        let existingInstallation = SessionTimeoutManager.shared.hadLaunchedBeforeCurrentProcess\n"
        "        if #available(iOS 16.2, *) {"
    )
    new = (
        "        let headerQA: Bool\n"
        "        let headerQALegacy: Bool\n"
        "        #if DEBUG && targetEnvironment(simulator)\n"
        "        headerQA = ProcessInfo.processInfo.arguments.contains(\"--lam-header-qa\")\n"
        "        headerQALegacy = headerQA && ProcessInfo.processInfo.arguments.contains(\"--lam-header-qa-legacy\")\n"
        "        #else\n"
        "        headerQA = false\n"
        "        headerQALegacy = false\n"
        "        #endif\n"
        "        let isNormalLaunch = !headerQA && connectionOptions.urlContexts.isEmpty &&\n"
        "            connectionOptions.notificationResponse == nil &&\n"
        "            connectionOptions.userActivities.isEmpty &&\n"
        "            connectionOptions.shortcutItem == nil\n"
        "        let existingInstallation = SessionTimeoutManager.shared.hadLaunchedBeforeCurrentProcess\n"
        "        if #available(iOS 16.2, *), !headerQALegacy {"
    )
    if source.count(old) != 1:
        raise SystemExit("Scene routing changed; refusing an ambiguous simulator fixture")
    path.write_text(source.replace(old, new))


def candidates():
    runtime_data = sim_json("runtimes")["runtimes"]
    runtimes = sorted(
        (r for r in runtime_data if ".iOS-" in r["identifier"] and r.get("isAvailable") and version(r["version"]) >= (15, 5)),
        key=lambda r: version(r["version"]), reverse=True,
    )
    types = {x["name"]: x["identifier"] for x in sim_json("devicetypes")["devicetypes"]}
    devices = {}
    for model in (*PRO, *COMPACT):
        device_id = types.get(model)
        if not device_id:
            continue
        devices[model] = [
            (device_id, runtime) for runtime in runtimes if not runtime.get("supportedDeviceTypes") or any(
                entry.get("identifier") == device_id for entry in runtime["supportedDeviceTypes"]
            )
        ]
    (ARTIFACT / "inventory.json").write_text(json.dumps({
        "runtimes": runtime_data, "types": types,
        "eligible": {k: [r["version"] for _, r in v] for k, v in devices.items()},
    }, indent=2))
    return devices


def create_device(model, options):
    errors = []
    for device_id, runtime in options:
        result = sim("create", "LAM-header-QA-" + model, device_id, runtime["identifier"],
                     capture_output=True, check=False, timeout=30)
        value = result.stdout.strip()
        if result.returncode == 0 and re.fullmatch(r"[a-fA-F0-9-]{36}", value):
            return value, runtime
        errors.append(f'{runtime["version"]}: {result.stderr.strip()}')
    raise ValueError(f"{model} could not create a simulator: {errors}")


def hierarchy(udid, prefix, out):
    last_error = "not sampled"
    for attempt in range(2):
        data = run("maestro", "--no-ansi", "--device", udid, "hierarchy", timeout=245,
                   check=False, capture_output=True)
        (out / f"hierarchy-{attempt}.stdout").write_text(data.stdout)
        (out / f"hierarchy-{attempt}.stderr").write_text(data.stderr)
        try:
            if data.returncode:
                raise ValueError(f"Maestro hierarchy exited {data.returncode}")
            tree = json.loads(data.stdout)
            matching_rect(tree, prefix + ".mode.vision")
            return tree
        except ValueError as exc:
            last_error = str(exc)
            time.sleep(2)
    raise ValueError(last_error)


def interactions(udid, prefix, folder):
    flow = folder / "header.yaml"
    flow.write_text("\n".join([
        "appId: " + BUNDLE,
        "---",
        "- tapOn:",
        '    id: "' + prefix + '.mode.vision"',
        "- assertVisible:",
        '    id: "' + prefix + '.vision.bureau"',
        "- tapOn:",
        '    id: "' + prefix + '.mode.chat"',
        "- assertNotVisible:",
        '    id: "' + prefix + '.vision.bureau"',
        "- tapOn:",
        '    id: "' + prefix + '.menu.button"',
        "- assertVisible:",
        '    id: "' + prefix + ('.sidebar"' if prefix == "sarah" else '.drawer"'),
        "",
    ]))
    with (folder / "interactions.log").open("w") as log:
        run("maestro", "--no-ansi", "--device", udid, "test",
            "--format", "junit", "--output", str(folder / "junit.xml"), str(flow),
            timeout=245, stdout=log, stderr=subprocess.STDOUT)


def audit_device(model, opts, app, force_legacy=False, deadline=None):
    if deadline and time.monotonic() > deadline:
        return {"model": model, "forced_legacy": force_legacy, "status": "not_run", "detail": "time budget"}
    folder = ARTIFACT / (re.sub(r"[^a-zA-Z0-9-]+", "-", model) + ("-legacy-ui" if force_legacy else ""))
    folder.mkdir(exist_ok=True)
    udid = None
    outcome = {"model": model, "forced_legacy": force_legacy}
    try:
        try:
            udid, runtime = create_device(model, opts)
        except (ValueError, subprocess.SubprocessError) as error:
            return {**outcome, "status": "unavailable", "detail": str(error)}
        outcome["ios"] = runtime["version"]
        legacy = force_legacy or version(runtime["version"]) < (16, 2)
        prefix = "legacy" if legacy else "sarah"
        outcome["interface"] = prefix
        sim("boot", udid, timeout=55)
        sim("bootstatus", udid, "-b", timeout=270)
        sim("ui", udid, "appearance", "dark", check=False)
        sim("install", udid, app, timeout=130)
        args = ["--lam-header-qa"] + (["--lam-header-qa-legacy"] if force_legacy else [])
        sim("launch", udid, BUNDLE, *args, timeout=65)
        # Native Startup view resolves asynchronously; never confuse it for the header.
        time.sleep(8)
        tree = hierarchy(udid, prefix, folder)
        shot = folder / "portrait.png"
        sim("io", udid, "screenshot", str(shot), timeout=30)
        width, height = png_size(shot)
        logical, scale = (PRO | COMPACT)[model]
        if width != logical * scale or height <= width:
            raise ValueError(f"unexpected native portrait viewport {width}x{height} for {model}")
        outcome["logical_width"] = width / scale
        outcome["frames"] = verify(tree, prefix, width / scale)
        interactions(udid, prefix, folder)
        outcome["status"] = "passed"
    except (ValueError, AssertionError, OSError, subprocess.SubprocessError) as error:
        outcome.update(status="failed", detail=str(error))
    finally:
        if udid:
            for command in ("shutdown", "delete"):
                try:
                    sim(command, udid, check=False, timeout=45)
                except subprocess.TimeoutExpired:
                    pass
    return outcome


def audit():
    ARTIFACT.mkdir(exist_ok=True)
    app = Path(os.environ["IOS_APP"])
    if not (app / "SarahIA").is_file() or not (app / "Info.plist").is_file():
        raise SystemExit("Expected one native iOS Simulator build")
    devices = candidates()
    eligible = [name for name in PRO if devices.get(name)]
    fallback_compact = next((name for name in COMPACT if devices.get(name)), None)
    if not eligible and not fallback_compact:
        raise SystemExit("No supported iPhone simulator profile found on the runner")
    # Newest and oldest compatible Pro first. Then cover every distinct installed
    # logical width once. Legacy runs on the smallest profile we can boot.
    newest = eligible[-1] if eligible else None
    oldest = eligible[0] if eligible else fallback_compact
    wanted = list(dict.fromkeys(x for x in (newest, oldest) if x))
    widths = {PRO.get(name, COMPACT.get(name))[0] for name in wanted}
    for model in reversed(eligible):
        if PRO[model][0] not in widths:
            wanted.append(model)
            widths.add(PRO[model][0])
    deadline = time.monotonic() + 55 * 60
    reports = []
    pending = list(wanted)
    while pending:
        model = pending.pop(0)
        outcome = audit_device(model, devices[model], str(app), deadline=deadline)
        reports.append(outcome)
        if outcome["status"] == "unavailable":
            if model == oldest:
                alternative = next((m for m in eligible if m not in wanted), fallback_compact)
                if alternative and alternative not in wanted:
                    oldest = alternative
                    wanted.append(alternative)
                    pending.insert(0, alternative)
            continue
    compact = fallback_compact or min(wanted, key=lambda x: (PRO | COMPACT)[x][0])
    if not any(row["status"] == "passed" and row.get("interface") == "legacy" for row in reports):
        reports.append(audit_device(compact, devices[compact], str(app), force_legacy=True, deadline=deadline))
    present = {row["model"] for row in reports if not row["forced_legacy"]}
    for model in PRO:
        if model not in present:
            reports.append({"model": model, "status": "not_run", "detail": (
                "same width as a selected profile; device itself not tested" if devices.get(model) else
                "no compatible installed runtime/device profile")})
    (ARTIFACT / "results.json").write_text(json.dumps(reports, indent=2, ensure_ascii=False))
    summary = "\n".join([
        "### LAM iPhone : en-tête natif en portrait",
        "Binaire simulateur unique ; moteur de voix désactivé pour ce contrôle d’interface ; aucun appareil physique.",
        "| Profil | Système | Interface | Résultat |", "| --- | --- | --- | --- |",
        *[f"| {row['model']} | {row.get('ios','—')} | {row.get('interface','—')} | {row['status']} |" for row in reports],
    ])
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
            out.write(summary + "\n")
    passed = [row for row in reports if row["status"] == "passed"]
    return int(
        not passed
        or any(row["status"] == "failed" for row in reports)
        or ("iPhone 17 Pro Max" in eligible and not any(
            row["model"] == "iPhone 17 Pro Max" and not row["forced_legacy"] for row in passed
        ))
        or not any(row["model"] == oldest for row in passed)
        or not any(row.get("interface") == "legacy" for row in passed)
    )


if __name__ == "__main__":
    if sys.argv[1:] == ["patch"]:
        patch_checkout()
    elif sys.argv[1:] == ["test"]:
        raise SystemExit(audit())
    else:
        raise SystemExit("choose patch or test")
