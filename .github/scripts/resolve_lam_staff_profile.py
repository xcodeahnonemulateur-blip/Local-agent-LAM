#!/usr/bin/env python3
"""Read the renewed iPhone provisioning profile; never modify Apple resources."""
import base64
import datetime as dt
import hashlib
import os
import pathlib
import plistlib
import re
import subprocess
import sys

from resolve_lam_pack_activity_profile import Blocked, api

APP_ID = "com.localagentllm.apple"
PROFILE_NAME = "Local Agent LLM App Store"
PROFILE_ID = "4A7G2PAUW7"


def profile_matches(profile, team, identity, now):
    ent = profile.get("Entitlements", {})
    expiry = profile.get("ExpirationDate")
    return (
        team in profile.get("TeamIdentifier", ())
        and ent.get("com.apple.developer.team-identifier") == team
        and ent.get("application-identifier") == f"{team}.{APP_ID}"
        and ent.get("com.apple.developer.applesignin") == ["Default"]
        and not ent.get("get-task-allow")
        and bool(ent.get("beta-reports-active"))
        and not profile.get("ProvisionedDevices")
        and not profile.get("ProvisionsAllDevices")
        and isinstance(expiry, dt.datetime)
        and expiry.replace(tzinfo=dt.timezone.utc) > now
        and identity in {hashlib.sha1(cert).hexdigest().upper()
                         for cert in profile.get("DeveloperCertificates", ())}
    )


def main(destination, team, identity):
    if not re.fullmatch(r"[A-F0-9]{40}", identity) or not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise Blocked("L’identité de distribution ou l’équipe Apple n’est pas valide.")
    # Apple's identifier filter also returns extensions (…apple.watchkitapp, widgets):
    # keep only the exact app identifier.
    listed = api("GET", "/bundleIds", params={"filter[identifier]": APP_ID, "limit": 200})
    bundles = [b for b in listed if b.get("attributes", {}).get("identifier") == APP_ID]
    if len(bundles) != 1:
        raise Blocked(f"L’identifiant iPhone de LAM n’a pas été confirmé par Apple "
                      f"({len(bundles)} exact sur {len(listed)} listés).")
    bundle = bundles[0]["id"]
    profiles = api("GET", f"/bundleIds/{bundle}/profiles", params={"limit": 200})
    candidates = [p for p in profiles if p["id"] == PROFILE_ID]
    if len(candidates) != 1:
        raise Blocked("Le profil iPhone régénéré n’est pas accessible à cette clé Apple.")
    attrs = api("GET", f"/profiles/{PROFILE_ID}")["attributes"]
    if (attrs.get("name"), attrs.get("profileType"), attrs.get("profileState")) != (
        PROFILE_NAME, "IOS_APP_STORE", "ACTIVE"
    ):
        raise Blocked("Le profil iPhone régénéré n’est pas un profil App Store actif.")
    blob = base64.b64decode(attrs["profileContent"], validate=True)
    decoded = subprocess.run(
        ["/usr/bin/security", "cms", "-D"], input=blob, capture_output=True, check=True
    )
    if not profile_matches(plistlib.loads(decoded.stdout), team, identity, dt.datetime.now(dt.timezone.utc)):
        raise Blocked("Le profil iPhone ne correspond pas à LAM, au certificat ou à la connexion Apple.")
    try:
        # Keep downloaded signing material private and out of any Git tree.
        with destination.open("xb") as output:
            output.write(blob)
    except FileExistsError:
        raise Blocked("Un profil iPhone existe déjà dans cette compilation.") from None
    print("Profil App Store iPhone Staff récupéré et vérifié.")


if __name__ == "__main__":
    try:
        os.umask(0o077)
        main(pathlib.Path(sys.argv[1]), os.environ["APPLE_TEAM_ID"], os.environ["LAM_SIGN_IDENTITY"])
    except Blocked as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit("Préparation du profil iPhone impossible : " + type(error).__name__)
