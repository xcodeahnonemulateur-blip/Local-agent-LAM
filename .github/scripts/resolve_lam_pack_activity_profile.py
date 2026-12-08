#!/usr/bin/env python3
"""Resolve the Sarah Pack Activity App Store profile in the authorized CI run."""
import base64
import datetime as dt
import hashlib
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import json

import jwt

WIDGET = "com.localagentllm.apple.packactivity"
APP = "6836798813"
BASE = "https://api.appstoreconnect.apple.com/v1"


class Blocked(RuntimeError):
    pass


def api(method, path, *, params=None, payload=None):
    key = os.environ["APP_STORE_CONNECT_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key = base64.b64decode(key).decode()
    now = int(time.time())
    token = jwt.encode(
        {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"], "iat": now,
         "exp": now + 600, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256",
        headers={"kid": os.environ["APP_STORE_CONNECT_KEY_ID"], "typ": "JWT"},
    )
    url = BASE + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(
        url, data=json.dumps(payload).encode() if payload is not None else None,
        method=method,
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as reply:
            return json.load(reply)["data"]
    except urllib.error.HTTPError as error:
        # Never echo HTTP response bodies or credentials into CI logs.
        raise Blocked(f"Apple n’a pas autorisé ou accepté {method} {path.split('/')[1]} (HTTP {error.code}).") from None


def verify(blob, destination, identity, team):
    destination.write_bytes(blob)
    decoded = subprocess.run(
        ["/usr/bin/security", "cms", "-D", "-i", str(destination)],
        capture_output=True, check=True,
    )
    profile = plistlib.loads(decoded.stdout)
    entitlements = profile["Entitlements"]
    fingerprint = {hashlib.sha1(cert).hexdigest().upper() for cert in profile["DeveloperCertificates"]}
    expiry = profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc)
    return (
        team in profile.get("TeamIdentifier", [])
        and entitlements.get("com.apple.developer.team-identifier") == team
        and entitlements.get("application-identifier", "").partition(".")[2] == WIDGET
        and not entitlements.get("get-task-allow")
        and bool(entitlements.get("beta-reports-active"))
        and not profile.get("ProvisionedDevices")
        and not profile.get("ProvisionsAllDevices")
        and expiry > dt.datetime.now(dt.timezone.utc)
        and identity in fingerprint
    )


def main(destination, identity, team, build):
    if not re.fullmatch(r"[A-F0-9]{40}", identity) or not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise Blocked("L’identité de distribution ou l’équipe Apple n’est pas valide.")
    if api("GET", "/builds", params={"filter[app]": APP, "filter[version]": build, "limit": 1}):
        raise Blocked("Le numéro de build est déjà présent dans App Store Connect.")
    provided = os.environ.get("APPLE_PACK_ACTIVITY_PROFILE_BASE64")
    if provided:
        if not verify(base64.b64decode(provided), destination, identity, team):
            raise Blocked("Le profil GitHub de l’extension n’est pas un profil App Store valide pour ce certificat.")
        print("Profil App Store du widget fourni et vérifié.")
        return

    bundles = api("GET", "/bundleIds", params={"filter[identifier]": WIDGET, "limit": 2})
    if len(bundles) > 1:
        raise Blocked("Plusieurs identifiants Apple correspondent au widget.")
    bundle = bundles[0] if bundles else None
    if bundle:
        # The relationship endpoint supports no filtering on some API versions.
        profiles = api("GET", f"/bundleIds/{bundle['id']}/profiles", params={"limit": 200})
        for item in profiles:
            attrs = item["attributes"]
            if attrs.get("profileType") == "IOS_APP_STORE" and attrs.get("profileState") == "ACTIVE":
                content = attrs.get("profileContent") or api("GET", f"/profiles/{item['id']}")["attributes"]["profileContent"]
                if verify(base64.b64decode(content), destination, identity, team):
                    print("Profil App Store existant du widget réutilisé et vérifié.")
                    return

    # Only the existing Apple Distribution certificate may be used. Do not
    # issue, rotate or revoke another certificate or modify unrelated App IDs.
    certificates = api("GET", "/certificates", params={"limit": 200})
    matching = [
        item for item in certificates
        if item["attributes"].get("certificateContent")
        and hashlib.sha1(base64.b64decode(item["attributes"]["certificateContent"])).hexdigest().upper() == identity
    ]
    if len(matching) != 1:
        raise Blocked("Le certificat de distribution existant n’a pas pu être identifié chez Apple.")
    if bundle is None:
        bundle = api("POST", "/bundleIds", payload={"data": {
            "type": "bundleIds",
            "attributes": {"identifier": WIDGET, "name": "LAM Sarah Engine Activity", "platform": "IOS"},
        }})
    item = api("POST", "/profiles", payload={"data": {
        "type": "profiles",
        "attributes": {"name": f"LAM Sarah Engine Activity App Store {build}", "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": matching[0]["id"]}]},
        },
    }})
    attrs = item["attributes"]
    content = attrs.get("profileContent") or api("GET", f"/profiles/{item['id']}")["attributes"]["profileContent"]
    if not verify(base64.b64decode(content), destination, identity, team):
        raise Blocked("Le nouveau profil Apple ne correspond pas au widget, à l’équipe ou au certificat.")
    print("Profil App Store du widget créé et vérifié avec le certificat existant.")


if __name__ == "__main__":
    try:
        os.umask(0o077)
        main(pathlib.Path(sys.argv[1]), os.environ["LAM_SIGN_IDENTITY"], os.environ["APPLE_TEAM_ID"], sys.argv[2])
    except Blocked as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit("Préparation du profil du widget impossible : " + type(error).__name__)
