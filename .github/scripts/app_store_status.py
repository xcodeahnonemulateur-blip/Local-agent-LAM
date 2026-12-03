#!/usr/bin/env python3
"""État de Local Agent LAM chez Apple, en lecture seule (rien n'est modifié).

Affiche : les versions App Store et leur état (en attente, en vérification, acceptée, refusée, en ligne),
les soumissions à la vérification d'Apple et les derniers builds TestFlight.
Le résumé est écrit dans le récapitulatif GitHub pour qu'un assistant IA puisse le relire et répondre au propriétaire.
"""
import base64
import os
import time

import jwt
import requests

API = "https://api.appstoreconnect.apple.com/v1"
APP_ID = os.environ.get("APP_ID", "6836798813")

FR = {
    "READY_FOR_SALE": "✅ En ligne sur l'App Store",
    "READY_FOR_DISTRIBUTION": "✅ En ligne sur l'App Store",
    "PENDING_DEVELOPER_RELEASE": "✅ Acceptée par Apple, en attente de publication manuelle",
    "PENDING_APPLE_RELEASE": "✅ Acceptée par Apple, publication en cours",
    "PROCESSING_FOR_DISTRIBUTION": "✅ Acceptée, Apple prépare la mise en ligne",
    "WAITING_FOR_REVIEW": "⏳ Envoyée, en attente de vérification par Apple",
    "IN_REVIEW": "🔎 En cours de vérification par Apple",
    "REJECTED": "❌ Refusée par Apple",
    "METADATA_REJECTED": "❌ Refusée (fiche App Store à corriger)",
    "DEVELOPER_REJECTED": "↩️ Retirée de la vérification",
    "INVALID_BINARY": "❌ Build invalide",
    "PREPARE_FOR_SUBMISSION": "📝 En préparation, pas encore envoyée",
    "ACCEPTED": "✅ Acceptée par Apple",
    "WAITING_FOR_EXPORT_COMPLIANCE": "⚠️ En attente de la déclaration de chiffrement",
}


def token():
    key = os.environ["APP_STORE_CONNECT_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key = base64.b64decode(key).decode("utf-8")
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": os.environ["APP_STORE_CONNECT_KEY_ID"], "typ": "JWT"},
    )


def get(path, params=None):
    r = requests.get(API + path, params=params, timeout=60, headers={"Authorization": "Bearer " + token()})
    r.raise_for_status()
    return r.json()


lines = ["## État de Local Agent LAM chez Apple", ""]

lines.append("### Versions App Store")
versions = get(f"/apps/{APP_ID}/appStoreVersions", {"filter[platform]": "IOS", "limit": 5})["data"]
for v in versions:
    a = v["attributes"]
    state = a.get("appStoreState") or a.get("appVersionState") or "?"
    lines.append(f"- **{a.get('versionString')}** : {FR.get(state, state)}")
if not versions:
    lines.append("- aucune")

lines.append("")
lines.append("### Soumissions à la vérification d'Apple")
subs = get("/reviewSubmissions", {"filter[app]": APP_ID, "filter[platform]": "IOS", "limit": 3})["data"]
for s in subs:
    a = s["attributes"]
    state = a.get("state", "?")
    lines.append(f"- {a.get('submittedDate', 'non envoyée')[:16].replace('T', ' ')} : {FR.get(state, state)}")
if not subs:
    lines.append("- aucune")

lines.append("")
lines.append("### Derniers builds TestFlight")
builds = get("/builds", {"filter[app]": APP_ID, "sort": "-uploadedDate", "limit": 5, "include": "preReleaseVersion"})
versions_by_id = {i["id"]: i["attributes"].get("version") for i in builds.get("included", []) if i["type"] == "preReleaseVersions"}
for b in builds["data"]:
    a = b["attributes"]
    pre = (b.get("relationships", {}).get("preReleaseVersion", {}).get("data") or {}).get("id")
    encryption = a.get("usesNonExemptEncryption")
    encryption_text = "chiffrement déclaré" if encryption is not None else "⚠️ chiffrement à déclarer"
    lines.append(f"- {versions_by_id.get(pre, '?')} (build {a.get('version')}) : {a.get('processingState')}, "
                 f"{'expiré' if a.get('expired') else 'disponible'}, {encryption_text}")

text = "\n".join(lines)
print(text)
summary = os.environ.get("GITHUB_STEP_SUMMARY")
if summary:
    with open(summary, "a", encoding="utf-8") as f:
        f.write(text + "\n")
