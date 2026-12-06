#!/usr/bin/env python3
"""Configure pinned GGML source scripts *before compilation* for iOS 15.5.

This opt-in experiment does not rewrite a binary or claim iPhone 7 support.
The resulting frameworks still need a clean Xcode build and physical tests.
"""
import argparse
import hashlib
from pathlib import Path
import re

PINS = {
    "llama-v0.4.1": "0764172147091a8b8b2e03134d0496fbe11bfa9aa1945962701d1605287e731b",
    "whisper-v1.9.4": "da19bce95895d70352a4a82c44e02d87e4939a66cf47352f5b735bc9f77174fd",
}
NEW = b"IOS_MIN_OS_VERSION=15.5"


def configured(script, expected_checksum):
    if hashlib.sha256(script).hexdigest() != expected_checksum:
        raise ValueError("Upstream script is not the reviewed pinned revision")
    updated, count = re.subn(rb"(?m)^IOS_MIN_OS_VERSION=16\.4$", NEW, script)
    if count != 1:
        raise ValueError("Expected exactly one pinned iOS target declaration")
    return updated


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runtime", choices=PINS)
    parser.add_argument("source_script", type=Path)
    parser.add_argument("output_script", type=Path,
                        help="Sibling build script (keeps upstream relative paths intact)")
    args = parser.parse_args()
    if args.source_script.resolve().parent != args.output_script.resolve().parent:
        parser.error("Use a sibling output so upstream paths are unchanged")
    try:
        output = configured(args.source_script.read_bytes(), PINS[args.runtime])
        with args.output_script.open("xb") as file:
            file.write(output)
    except (ValueError, OSError) as exc:
        parser.exit(1, f"Could not configure iOS 15 build: {exc}\n")


if __name__ == "__main__":
    main()
