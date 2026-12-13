#!/usr/bin/env bash
# Run only against an Xcode-built, unsigned Simulator .app and a real iPad simulator.
set -euo pipefail

if [[ $# != 3 ]]; then
    echo "Usage: bash $0 <iPad simulator UDID> <SarahIA.app> <output dir>" >&2
    exit 2
fi
if [[ "$(uname -s)" != Darwin ]]; then
    echo "Xcode's iPad Simulator requires macOS." >&2
    exit 2
fi
command -v xcrun >/dev/null
command -v maestro >/dev/null
command -v python3 >/dev/null
UDID="$1"
APP="$(cd "$2" && pwd)"
OUTPUT="$(mkdir -p "$3" && cd "$3" && pwd)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Fail before installation if an iPhone or iPhone-only compatibility build was selected.
xcrun simctl list -j devices available > "$OUTPUT/ipad-simulator.json"
python3 - "$UDID" "$APP/Info.plist" "$OUTPUT/ipad-simulator.json" <<'PY'
import json
import plistlib
import sys
from pathlib import Path

udid, plist, inventory = sys.argv[1:]
devices = json.loads(Path(inventory).read_text())["devices"]
device = next((d for ds in devices.values() for d in ds if d["udid"] == udid), None)
if not device or not device.get("isAvailable") or ".iPad" not in device.get("deviceTypeIdentifier", ""):
    raise SystemExit("Select an available native iPad simulator UDID.")
with Path(plist).open("rb") as source:
    info = plistlib.load(source)
if info.get("CFBundleIdentifier") != "com.localagentllm.apple":
    raise SystemExit("Expected the real Local Agent LAM app bundle.")
if 2 not in info.get("UIDeviceFamily", ()):
    raise SystemExit("This is an iPhone-only build, not a native iPad build.")
if "iPhoneSimulator" not in info.get("CFBundleSupportedPlatforms", ()):
    raise SystemExit("A device IPA cannot run in the iPad Simulator.")
print(f"Verified iPad simulator: {device['name']} ({udid})")
PY

# "bootstatus -b" boots this simulator if it is not already running.
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
for shot in ipad-chat-portrait ipad-chat-landscape ipad-translate-portrait ipad-translate-landscape; do
    if [[ -e "$OUTPUT/$shot.png" ]]; then
        echo "Choose a fresh QA output directory (existing $shot.png)." >&2
        exit 2
    fi
done
maestro --device "$UDID" test --test-output-dir "$OUTPUT" "$ROOT/.maestro/ipad-translate-live.yaml" \
    2>&1 | tee "$OUTPUT/ipad-maestro.log"

# Confirm the captured screens actually changed orientation; do not report
# landscape success if the rotating app remained portrait.
python3 - "$OUTPUT" <<'PY'
import struct
import sys
from pathlib import Path

out = Path(sys.argv[1])
for area in ("chat", "translate"):
    for rotation in ("portrait", "landscape"):
        png = out / f"ipad-{area}-{rotation}.png"
        with png.open("rb") as image:
            header = image.read(24)
        if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
            raise SystemExit(f"Invalid simulator screenshot: {png}")
        width, height = struct.unpack(">II", header[16:24])
        if width == height or (width > height) != (rotation == "landscape"):
            raise SystemExit(f"Wrong capture orientation: {png} ({width}x{height})")
        print(f"{png.name}: {width}x{height}")
PY
