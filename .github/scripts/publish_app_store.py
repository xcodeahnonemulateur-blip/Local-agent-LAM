#!/usr/bin/env python3
"""Publication de Local Agent LAM sur l'App Store, sans Mac et sans navigateur.

Utilise l'API officielle App Store Connect avec la clé déjà enregistrée dans les secrets GitHub.
Étapes, toutes rejouables sans danger :
  1. attendre que le build TestFlight soit traité par Apple ;
  2. déclarer « aucun chiffrement non exempté » si Apple pose encore la question ;
  3. créer (ou réutiliser) la version App Store et la publier automatiquement après validation ;
  4. rattacher le build et écrire le texte « Nouveautés » ;
  5. soumettre à la vérification d'Apple (uniquement si CONFIRM == "PUBLIER").

Apple vérifie toujours chaque version avant sa sortie : rien ici ne contourne cette vérification.
"""
import base64
import json
import os
import sys
import time

import jwt
import requests

API = "https://api.appstoreconnect.apple.com/v1"
APP_ID = os.environ.get("APP_ID", "6836798813")
VERSION = os.environ["VERSION"].strip()
BUILD = os.environ.get("BUILD", "").strip()
WHATS_NEW = os.environ.get("WHATS_NEW", "").strip() or "Améliorations et corrections."
LIVE = os.environ.get("CONFIRM", "").strip() == "PUBLIER"
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}


def token():
    key = os.environ["APP_STORE_CONNECT_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key = base64.b64decode(key).decode("utf-8")
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": os.environ["APP_STORE_CONNECT_KEY_ID"], "typ": "JWT"},
    )


def call(method, path, body=None, params=None):
    response = requests.request(
        method, API + path, params=params, json=body, timeout=60,
        headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"},
    )
    if response.status_code >= 400:
        print(f"::error::{method} {path} -> {response.status_code}\n{response.text[:2000]}")
        sys.exit(1)
    return response.json() if response.content else {}


def write(method, path, body):
    """Écriture : seulement en mode réel. En mode essai, on affiche ce qui serait fait."""
    if not LIVE:
        print(f"   [essai] {method} {path}")
        return {"data": {"id": "essai"}}
    return call(method, path, body)


def step(text):
    print("\n▶ " + text, flush=True)


def summary(text):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(text + "\n")
    print(text)


print("Mode :", "PUBLICATION RÉELLE" if LIVE else "ESSAI (rien n'est modifié ni soumis)")

# 1. Le build
step(f"Recherche du build {BUILD or '(le plus récent)'} de la version {VERSION}")
params = {"filter[app]": APP_ID, "filter[preReleaseVersion.version]": VERSION, "sort": "-uploadedDate", "limit": 1}
if BUILD:
    params["filter[version]"] = BUILD
build = None
for attempt in range(40):  # jusqu'à ~40 minutes si le build vient d'être envoyé
    data = call("GET", "/builds", params=params)["data"]
    if data:
        build = data[0]
        state = build["attributes"].get("processingState")
        print(f"   build {build['attributes'].get('version')} : {state}")
        if state == "VALID":
            break
        if state in ("FAILED", "INVALID"):
            print("::error::Apple a refusé ce build (traitement échoué).")
            sys.exit(1)
    else:
        print("   pas encore visible chez Apple…")
    time.sleep(60)
else:
    print("::error::Le build n'est pas prêt après 40 minutes.")
    sys.exit(1)
build_id = build["id"]
build_number = build["attributes"].get("version")

# 2. Chiffrement
step("Déclaration de chiffrement")
if build["attributes"].get("usesNonExemptEncryption") is None:
    write("PATCH", f"/builds/{build_id}", {"data": {"type": "builds", "id": build_id,
          "attributes": {"usesNonExemptEncryption": False}}})
    print("   déclarée : aucun chiffrement non exempté (l'app n'utilise que le chiffrement d'Apple)")
else:
    print("   déjà réglée :", build["attributes"].get("usesNonExemptEncryption"))

# 3. La version App Store
step(f"Version App Store {VERSION}")
versions = call("GET", f"/apps/{APP_ID}/appStoreVersions", params={"filter[platform]": "IOS", "limit": 20})["data"]


def state_of(v):
    a = v["attributes"]
    return a.get("appStoreState") or a.get("appVersionState") or ""


target = next((v for v in versions if v["attributes"].get("versionString") == VERSION), None)
if target and state_of(target) not in EDITABLE:
    print(f"::error::La version {VERSION} existe déjà dans l'état {state_of(target)} : rien à soumettre.")
    sys.exit(1)
if not target:
    editable = next((v for v in versions if state_of(v) in EDITABLE), None)
    if editable:
        print(f"   réutilise la version en préparation {editable['attributes'].get('versionString')} -> {VERSION}")
        write("PATCH", f"/appStoreVersions/{editable['id']}", {"data": {"type": "appStoreVersions", "id": editable["id"],
              "attributes": {"versionString": VERSION}}})
        target = editable
    else:
        print("   création de la version")
        created = write("POST", "/appStoreVersions", {"data": {"type": "appStoreVersions",
                        "attributes": {"platform": "IOS", "versionString": VERSION, "releaseType": "AFTER_APPROVAL"},
                        "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}}}})
        target = created["data"]
version_id = target["id"]
write("PATCH", f"/appStoreVersions/{version_id}", {"data": {"type": "appStoreVersions", "id": version_id,
      "attributes": {"releaseType": "AFTER_APPROVAL"}}})
print("   publication automatique dès qu'Apple valide : oui")

# 4. Build et nouveautés
step(f"Rattacher le build {build_number}")
write("PATCH", f"/appStoreVersions/{version_id}/relationships/build", {"data": {"type": "builds", "id": build_id}})

step("Texte « Nouveautés »")
if version_id != "essai":
    for loc in call("GET", f"/appStoreVersions/{version_id}/appStoreVersionLocalizations")["data"]:
        write("PATCH", f"/appStoreVersionLocalizations/{loc['id']}", {"data": {"type": "appStoreVersionLocalizations",
              "id": loc["id"], "attributes": {"whatsNew": WHATS_NEW}}})
        print(f"   {loc['attributes'].get('locale')} : {WHATS_NEW[:80]}")

# 5. Soumission
step("Soumission à la vérification d'Apple")
if not LIVE:
    summary(f"✅ Essai réussi : la version {VERSION} (build {build_number}) peut être publiée. "
            "Relancez avec confirm = PUBLIER pour la soumettre réellement.")
    sys.exit(0)
drafts = call("GET", "/reviewSubmissions", params={"filter[app]": APP_ID, "filter[platform]": "IOS",
              "filter[state]": "READY_FOR_REVIEW"})["data"]
submission_id = drafts[0]["id"] if drafts else call("POST", "/reviewSubmissions", {"data": {"type": "reviewSubmissions",
    "attributes": {"platform": "IOS"}, "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}}}})["data"]["id"]
items = call("GET", f"/reviewSubmissions/{submission_id}/items")["data"]
if not items:
    call("POST", "/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
        "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": submission_id}},
        "appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}})
call("PATCH", f"/reviewSubmissions/{submission_id}", {"data": {"type": "reviewSubmissions", "id": submission_id,
     "attributes": {"submitted": True}}})
summary(f"🚀 Version {VERSION} (build {build_number}) soumise à Apple. "
        "Elle sera publiée automatiquement sur l'App Store dès qu'Apple l'aura validée.")
