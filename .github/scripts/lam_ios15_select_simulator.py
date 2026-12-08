#!/usr/bin/env python3
"""Boot a genuine 4.7-inch iOS 15 simulator; never silently use iOS 16+."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

EXACT_NAME = "iPhone 7"
FALLBACK_NAMES = ("iPhone 8", "iPhone SE (2nd generation)", "iPhone SE (3rd generation)")


def select(runtimes, devices):
    compatible = []
    for runtime in runtimes:
        version = tuple(int(n) for n in re.findall(r"\d+", runtime.get("version", "")))
        if ("SimRuntime.iOS-" in runtime.get("identifier", "") and runtime.get("isAvailable") and
                version < (16,) and version >= (15, 5)):
            compatible.append((version, runtime))
    for name in (EXACT_NAME, *FALLBACK_NAMES):
        device = next((d for d in devices if d.get("name") == name), None)
        if device is not None:
            for _, runtime in sorted(compatible, key=lambda pair: pair[0], reverse=True):
                yield name, device["identifier"], runtime


def sim(*args, **kwargs):
    return subprocess.run(["xcrun", "simctl", *args], text=True, **kwargs)


def main():
    directory = Path(os.environ.get("LAM_SIM_ARTIFACTS", "ios15-sim-artifacts"))
    directory.mkdir(exist_ok=True, parents=True)
    inventories = {}
    for kind in ("runtimes", "devicetypes"):
        output = sim("list", kind, "--json", check=True, capture_output=True, timeout=60).stdout
        (directory / (kind + ".json")).write_text(output)
        inventories[kind] = json.loads(output)[kind]
    candidates = list(select(inventories["runtimes"], inventories["devicetypes"]))
    if not candidates:
        print("No iOS 15.5+ / 4.7-inch simulator available", file=sys.stderr)
        return 2
    for name, device_id, runtime in candidates:
        label = f"{name} / iOS {runtime['version']}"
        print(f"Trying {label} ({device_id}, {runtime['identifier']})", flush=True)
        created = sim("create", "LAM-iOS15-smoke", device_id, runtime["identifier"],
                      capture_output=True, timeout=45)
        if created.returncode:
            print(created.stderr, file=sys.stderr)
            continue
        udid = created.stdout.strip()
        if bool(re.fullmatch(r"[a-fA-F0-9-]{36}", udid)) is False:
            raise RuntimeError(f"Unexpected simctl create output: {udid!r}")
        try:
            sim("boot", udid, check=True, timeout=60)
            sim("bootstatus", udid, "-b", check=True, timeout=240)
        except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as err:
            print(err, file=sys.stderr)
            sim("delete", udid, check=False, timeout=60)
            continue
        status = "exact" if name == EXACT_NAME else "fallback_same_screen_size"
        result = {"device_name": name, "device_type": device_id, "os": runtime["version"],
                  "runtime": runtime["identifier"], "udid": udid, "kind": status}
        (directory / "selection.json").write_text(json.dumps(result, indent=2) + "\n")
        with open(os.environ["GITHUB_ENV"], "a") as f:
            f.write(f"SIM_UDID={udid}\nSIM_KIND={status}\n")
        print(f"Selected {label}; {status}", flush=True)
        return 0
    return 3


if __name__ == "__main__":
    sys.exit(main())
