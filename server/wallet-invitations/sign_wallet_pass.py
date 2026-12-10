#!/usr/bin/env python3
"""Internal Wallet ticket signer, not a public registration or payment endpoint."""
from __future__ import annotations

import argparse
import base64
import binascii
import datetime as dt
import hashlib
import io
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile


TOKEN = re.compile(r"[A-Za-z0-9_-]{43,128}\Z")
SERIAL = re.compile(r"[A-Za-z0-9_-]{12,96}\Z")
PASS_TYPE = re.compile(r"pass\.[A-Za-z0-9.-]{3,195}\Z")
TEAM = re.compile(r"[A-Z0-9]{10}\Z")
ICON_FILES = {"icon.png": 29, "icon@2x.png": 58, "icon@3x.png": 87}
PNG = b"\x89PNG\r\n\x1a\n"


def value(claims, key, maximum, optional=False):
    val = claims.get(key, "") if optional else claims[key]
    if not isinstance(val, str):
        raise ValueError(f"{key}: string required")
    val = val.strip()
    if (not optional and not val) or len(val) > maximum or any(ord(c) < 32 or ord(c) == 127 for c in val):
        raise ValueError(f"{key}: invalid value")
    return val


def pass_document(claims, pass_type, team, issuer):
    """The calling process must supply trusted database claims, never unsigned HTTP input."""
    allowed = {"kind", "status", "event", "starts_at", "venue", "serial", "qr_token"}
    if not isinstance(claims, dict) or set(claims) - allowed:
        raise ValueError("unexpected ticket fields")
    if (claims.get("kind"), claims.get("status")) not in (("free", "registered"), ("paid", "payment_verified")):
        raise ValueError("requires confirmed registration or verified payment")
    if not PASS_TYPE.fullmatch(pass_type) or not TEAM.fullmatch(team):
        raise ValueError("invalid signing identity")

    issuer = value({"issuer": issuer}, "issuer", 80)
    name = value(claims, "event", 120)
    venue = value(claims, "venue", 160, optional=True)
    start_text = value(claims, "starts_at", 48)
    starts = dt.datetime.fromisoformat(start_text.replace("Z", "+00:00"))
    if starts.utcoffset() is None or not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d)?(?:Z|[+-]\d\d:\d\d)", start_text):
        raise ValueError("starts_at requires ISO date/time and time zone")
    start_iso = starts.isoformat(timespec="seconds")
    serial = value(claims, "serial", 96)
    token = value(claims, "qr_token", 128)
    if not SERIAL.fullmatch(serial) or not TOKEN.fullmatch(token) or serial == token:
        raise ValueError("requires distinct serial and opaque admission token")
    try:
        token_bytes = base64.urlsafe_b64decode(token + '=' * (-len(token) % 4))
    except binascii.Error as exc:
        raise ValueError("invalid token encoding") from exc
    if len(token_bytes) < 32 or base64.urlsafe_b64encode(token_bytes).decode().rstrip('=') != token:
        raise ValueError("token must encode at least 32 bytes as unpadded base64url")

    fields = [{
        "key": "date", "label": "DATE",
        "value": start_iso, "dateStyle": "PKDateStyleMedium", "timeStyle": "PKDateStyleShort",
    }]
    if venue:
        fields.append({"key": "venue", "label": "LIEU", "value": venue})
    return {
        "formatVersion": 1,
        "description": "Billet · " + name,
        "organizationName": issuer,
        "logoText": issuer,
        "passTypeIdentifier": pass_type,
        "teamIdentifier": team,
        "serialNumber": serial,
        "foregroundColor": "rgb(255,255,255)",
        "backgroundColor": "rgb(36,28,49)",
        "labelColor": "rgb(229,212,239)",
        "sharingProhibited": True,
        "eventTicket": {
            "primaryFields": [{"key": "event", "label": "ÉVÉNEMENT", "value": name}],
            "secondaryFields": fields,
        },
        "barcodes": [{"format": "PKBarcodeFormatQR", "message": token, "messageEncoding": "iso-8859-1"}],
    }


def json_bytes(doc):
    return json.dumps(doc, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def hashed_manifest(entries):
    # Wallet requires SHA-1 for the per-file manifest; OpenSSL signs with SHA-256.
    allowed = {*ICON_FILES, "pass.json"}
    if "pass.json" not in entries or "icon.png" not in entries or set(entries) - allowed:
        raise ValueError("invalid pass bundle members")
    return json_bytes({k: hashlib.sha1(v).hexdigest() for k, v in sorted(entries.items())})


def make_archive(entries, manifest, signature):
    with io.BytesIO() as buf:
        with ZipFile(buf, "w", ZIP_DEFLATED) as archive:
            for name, data in (*sorted(entries.items()), ("manifest.json", manifest), ("signature", signature)):
                archive.writestr(name, data)
        return buf.getvalue()


def bounded_file(file, limit):
    with Path(file).open("rb") as stream:
        data = stream.read(limit + 1)
    if not data or len(data) > limit:
        raise ValueError("empty or oversized input file")
    return data


def icon_assets(folder):
    result = {}
    for file, size in ICON_FILES.items():
        path = folder / file
        if not path.exists() and file != "icon.png":
            continue
        data = bounded_file(path, 256_000)
        if len(data) < 33 or not data.startswith(PNG) or data[12:16] != b"IHDR" or struct.unpack(">II", data[16:24]) != (size, size):
            raise ValueError(f"{file}: expected {size}×{size} PNG")
        result[file] = data
    return result


def openssl(*args):
    try:
        return subprocess.run(["openssl", *map(str, args)], check=True, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, timeout=15).stdout
    except (subprocess.SubprocessError, OSError) as exc:
        # Keep key paths, OpenSSL diagnostics, and any supplied data out of public logs.
        raise RuntimeError("signature operation failed; check signing files and certificate chain") from exc


def sign_manifest(manifest, document, certificate, key, intermediate):
    subject = openssl("x509", "-in", certificate, "-noout", "-subject", "-nameopt", "sep_multiline,sname")
    fields = {tuple(part.strip() for part in line.split("=", 1)) for line in subject.decode().splitlines() if "=" in line}
    if ("UID", document["passTypeIdentifier"]) not in fields or ("OU", document["teamIdentifier"]) not in fields:
        raise ValueError("certificate does not match the Pass Type ID and Apple Team ID")
    # Provision this specific Apple WWDR intermediate through trusted deployment configuration.
    openssl("verify", "-partial_chain", "-trusted", intermediate, certificate)
    with tempfile.TemporaryDirectory(prefix="wallet-sign-") as directory:
        folder = Path(directory)
        content = folder / "manifest.json"
        signature_path = folder / "signature"
        content.write_bytes(manifest)
        args = ["smime", "-binary", "-sign", "-in", content, "-signer", certificate,
                "-inkey", key, "-certfile", intermediate, "-md", "sha256", "-outform", "DER", "-out", signature_path]
        if "WALLET_KEY_PASSPHRASE" in os.environ:
            args += ["-passin", "env:WALLET_KEY_PASSPHRASE"]
        else:
            args += ["-passin", "pass:"]
        openssl(*args)
        if openssl("smime", "-verify", "-binary", "-inform", "DER", "-in", signature_path,
                   "-content", content, "-noverify") != manifest:
            raise ValueError("generated signature did not verify")
        return bounded_file(signature_path, 64_000)


def run(argv=None):
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--claims", type=Path, required=True, help="trusted issuance record JSON from the organiser backend")
    cli.add_argument("--icons", type=Path, required=True, help="folder with organiser icon PNGs")
    cli.add_argument("--output", type=Path, required=True, help="new .pkpass path, never overwritten")
    args = cli.parse_args(argv)
    try:
        if args.output.suffix.lower() != ".pkpass":
            raise ValueError("output must end in .pkpass")
        claims = json.loads(bounded_file(args.claims, 8192))
        document = pass_document(claims, os.environ["WALLET_PASS_TYPE_ID"], os.environ["WALLET_TEAM_ID"], os.environ["WALLET_ISSUER"])
        entries = {"pass.json": json_bytes(document), **icon_assets(args.icons)}
        manifest = hashed_manifest(entries)
        signature = sign_manifest(manifest, document, os.environ["WALLET_CERT_PEM"],
                                  os.environ["WALLET_KEY_PEM"], os.environ["WALLET_WWDR_PEM"])
        archive = make_archive(entries, manifest, signature)
        # Write with a restrictive mode before an atomic, no-overwrite publication.
        with tempfile.TemporaryDirectory(prefix=".wallet-pass-", dir=args.output.parent) as tmp:
            output = Path(tmp) / "ticket.pkpass"
            fd = os.open(output, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            with os.fdopen(fd, "wb") as stream:
                stream.write(archive)
            os.link(output, args.output)
    except (OSError, KeyError, TypeError, ValueError, RuntimeError) as exc:
        cli.exit(1, f"Wallet signer: {exc}\n" if isinstance(exc, (ValueError, RuntimeError)) and not isinstance(exc, json.JSONDecodeError)
                 else "Wallet signer: invalid input, missing configuration, or inaccessible output\n")


if __name__ == "__main__":
    run()
