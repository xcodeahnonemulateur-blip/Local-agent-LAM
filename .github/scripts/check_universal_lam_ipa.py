#!/usr/bin/env python3
"""Check an exported LAM IPA before upload. This does not test device behavior."""
import argparse
import hashlib
from pathlib import PurePosixPath
import plistlib
import struct
import zipfile

ARM64 = 0x0100000C
BUILD_VERSION = 0x32
LEGACY_IPHONEOS = 0x25
PLATFORM_IOS = 2


def version(text):
    parts = tuple(int(part) for part in text.split("."))
    if not 1 <= len(parts) <= 3 or any(part < 0 for part in parts):
        raise ValueError(f"Invalid deployment version: {text}")
    return parts + (0,) * (3 - len(parts))


def encoded_version(value):
    return value >> 16, (value >> 8) & 255, value & 255


def arm64_ios_minimum(stream):
    magic = stream.read(4)
    if magic in (bytes.fromhex("cafebabe"), bytes.fromhex("cafebabf")):
        fat64 = magic == bytes.fromhex("cafebabf")
        count, = struct.unpack(">I", stream.read(4))
        if not 1 <= count <= 32:
            raise ValueError("Invalid universal binary slice count")
        offsets = []
        for _ in range(count):
            if fat64:
                cpu, subtype, offset, _, _, _ = struct.unpack(">IIQQII", stream.read(32))
            else:
                cpu, subtype, offset, _, _ = struct.unpack(">IIIII", stream.read(20))
            if cpu == ARM64 and subtype & 0xFFFFFF == 0:
                offsets.append(offset)
        if len(offsets) != 1:
            raise ValueError("Expected one ordinary ARM64 slice")
        stream.seek(offsets[0])
        magic = stream.read(4)
    if magic != bytes.fromhex("cffaedfe"):
        raise ValueError("Expected a 64-bit little-endian Mach-O executable")
    cpu, subtype, _, count, size, _, _ = struct.unpack("<7I", stream.read(28))
    if cpu != ARM64 or subtype & 0xFFFFFF != 0:
        raise ValueError("Expected ARM64, not an ARM64e-only or simulator build")
    if not 0 < size <= 1_048_576 or not 1 <= count <= size // 8:
        raise ValueError("Invalid Mach-O load command table")
    commands = stream.read(size)
    if len(commands) != size:
        raise ValueError("Truncated Mach-O load commands")
    offset, result = 0, None
    for _ in range(count):
        kind, length = struct.unpack_from("<II", commands, offset)
        if length < 8 or offset + length > size:
            raise ValueError("Invalid Mach-O load command")
        if kind == BUILD_VERSION:
            if length < 24:
                raise ValueError("Invalid Mach-O build version command")
            platform, minimum = struct.unpack_from("<II", commands, offset + 8)
            if platform != PLATFORM_IOS:
                raise ValueError("Expected an iOS device build")
            result = encoded_version(minimum)
        elif kind == LEGACY_IPHONEOS and result is None:
            if length < 16:
                raise ValueError("Invalid legacy version command")
            result = encoded_version(struct.unpack_from("<I", commands, offset + 8)[0])
        offset += length
    if result is None or offset != size:
        raise ValueError("No verifiable iOS deployment version")
    return result


def verify(archive, *, oldest, model=None, digest=None):
    names = archive.namelist()
    if len(names) != len(set(names)):
        raise ValueError("IPA contains duplicate ZIP entries")
    candidates = [p for p in names if len(PurePosixPath(p).parts) == 3
                  and p.startswith("Payload/") and p.endswith(".app/Info.plist")]
    if len(candidates) != 1:
        raise ValueError("Expected exactly one top-level iOS application")
    info_name = candidates[0]
    app = info_name.rsplit("/", 1)[0]
    info = plistlib.loads(archive.read(info_name))
    if info.get("CFBundleIdentifier") != "com.localagentllm.apple":
        raise ValueError("Unexpected iOS bundle identifier")
    if version(info["MinimumOSVersion"]) > oldest:
        raise ValueError("IPA advertises a newer version of iOS than the iPhone 7 runs")
    executable = info["CFBundleExecutable"]
    if not executable or PurePosixPath(executable).name != executable:
        raise ValueError("Invalid host executable name")
    executable_paths = [f"{app}/{executable}"]
    for entry in names:
        if not entry.startswith(app + "/Frameworks/"):
            continue
        rel = PurePosixPath(entry[len(app) + 1:])
        if len(rel.parts) == 3 and rel.parts[1].endswith(".framework") and rel.name == "Info.plist":
            framework = plistlib.loads(archive.read(entry))
            binary = framework["CFBundleExecutable"]
            if not binary or PurePosixPath(binary).name != binary:
                raise ValueError(f"Invalid framework binary name in {entry}")
            executable_paths.append(str(PurePosixPath(entry).with_name(binary)))
        elif len(rel.parts) == 2 and rel.suffix == ".dylib":
            executable_paths.append(entry)
    for binary in executable_paths:
        try:
            with archive.open(binary) as stream:
                minimum = arm64_ios_minimum(stream)
            if minimum > oldest:
                raise ValueError(f"iOS {'.'.join(map(str, minimum))} minimum exceeds the device OS")
        except (ValueError, KeyError, struct.error) as error:
            raise ValueError(f"{binary}: {error}") from error
    watch_infos = [p for p in names if p.startswith(app + "/Watch/")
                   and p.endswith(".app/Info.plist") and len(PurePosixPath(p[len(app)+1:]).parts) == 3]
    if len(watch_infos) != 1:
        raise ValueError("Missing or duplicate embedded Apple Watch companion")
    watch = plistlib.loads(archive.read(watch_infos[0]))
    if (watch.get("WKCompanionAppBundleIdentifier") != info["CFBundleIdentifier"]
            or watch.get("CFBundleVersion") != info.get("CFBundleVersion")
            or watch.get("CFBundleShortVersionString") != info.get("CFBundleShortVersionString")):
        raise ValueError("Apple Watch companion is not paired with the same app/build/version")
    if model is None:
        for path in names:
            lower = path.lower()
            if lower.endswith((".gguf", ".safetensors")) or (
                lower.endswith(".bin") and ("/whispermodels/" in lower or "/ggml-" in lower)
            ):
                raise ValueError(f"Unexpected embedded weights: {path}")
        return info["CFBundleVersion"], len(executable_paths)

    # Compatibility with archived workflows that explicitly request a signed model.
    relative = PurePosixPath(model)
    if relative.is_absolute() or ".." in relative.parts or relative.suffix != ".gguf":
        raise ValueError("The bundled model must be a relative GGUF resource path")
    checksum = hashlib.sha256()
    model_name = f"{app}/{relative}"
    if model_name not in names:
        raise ValueError("The model is not embedded in the exported IPA")
    with archive.open(model_name) as f:
        header = f.read(4)
        if header != b"GGUF":
            raise ValueError("Bundled model is not a GGUF (possibly a Git LFS pointer)")
        checksum.update(header)
        for block in iter(lambda: f.read(1_048_576), b""):
            checksum.update(block)
    if checksum.hexdigest() != digest.lower():
        raise ValueError("Bundled model SHA-256 does not match the reviewed model")
    return info["CFBundleVersion"], len(executable_paths)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    parser.add_argument("--oldest", default="15.8.8", help="Actual iOS version of the target iPhone 7")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--model", help="Historical build with an embedded model")
    mode.add_argument("--pack-only", action="store_true", help="Reject embedded language and voice models")
    parser.add_argument("--model-sha256")
    args = parser.parse_args()
    try:
        if not args.pack_only:
            if not args.model_sha256 or len(args.model_sha256) != 64:
                raise ValueError("Expected a full SHA-256 checksum")
            int(args.model_sha256, 16)
        with zipfile.ZipFile(args.ipa) as archive:
            build, executable_count = verify(archive, oldest=version(args.oldest),
                                             model=args.model, digest=args.model_sha256)
    except (ValueError, KeyError, OSError, struct.error, zipfile.BadZipFile) as error:
        parser.exit(1, f"LAM release blocked: {error}\n")
    print(f"LAM build {build}: one host, {executable_count} ARM64 iOS binaries checked, model policy and Watch verified.")
    print("Installation, speed, translation, microphone, and Apple review still require separate verification.")


if __name__ == "__main__":
    main()
