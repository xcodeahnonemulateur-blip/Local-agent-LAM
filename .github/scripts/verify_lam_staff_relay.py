#!/usr/bin/env python3
"""Readiness check: neither endpoint can read or submit a report without credentials.

Cloudflare refuses some generic client signatures (such as the default
"Python-urllib/x.y" User-Agent) at the edge with HTTP 403 before the Worker
runs, so such a refusal never appears in the Worker's logs. Send an explicit
User-Agent and, on any unexpected answer, say whether the Worker or the edge
answered, without printing response bodies that could carry report data.
"""
import json
import os
import re
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener

PRODUCTION = "https://lam-bug-relay.yoelcohen069.workers.dev"
# Test override: only a local mock server may replace the production origin.
ORIGIN = os.environ.get("LAM_RELAY_TEST_ORIGIN") or PRODUCTION
if ORIGIN != PRODUCTION and not re.fullmatch(r"http://127\.0\.0\.1:\d{2,5}", ORIGIN):
    raise SystemExit("Origine de test refusée : seul 127.0.0.1 est accepté.")
USER_AGENT = "LAM-relay-readiness/1.1 (+https://github.com/xcodeahnonemulateur-blip/Local-agent-LAM)"
CHECKS = (
    ("/v1/reports", 401, "status", "invalid_proof", "Signalements"),
    ("/v1/staff/reports", 401, "code", "denied", "Staff"),
)

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

def origin_of_refusal(status, headers, raw):
    """Name who answered, from non-sensitive signals only."""
    text = raw[:200].decode("utf-8", "replace")
    edge_code = re.search(r"error code: (\d{4})", text)
    if edge_code:
        return f"périphérie Cloudflare, code {edge_code.group(1)} (le Worker n’a pas été exécuté)"
    if (headers.get("content-type") or "").startswith("application/json"):
        return "réponse JSON du Worker"
    return "origine non déterminée"

def main():
    opener = build_opener(NoRedirect())
    for path, want_status, key, want_code, name in CHECKS:
        request = Request(ORIGIN + path, data=b"{}", method="POST",
                          headers={"Content-Type": "application/json", "User-Agent": USER_AGENT})
        try:
            response = opener.open(request, timeout=12)
        except HTTPError as error:
            response = error
        except (URLError, TimeoutError, OSError):
            raise SystemExit(f"{name} : accès non vérifié.") from None
        with response:
            status = response.code
            raw = response.read(1024)
            headers = response.headers
            try:
                payload = json.loads(raw)
            except (ValueError, OSError):
                payload = None
        if status != want_status or not isinstance(payload, dict) or payload != {key: want_code}:
            ray = "présent" if headers.get("cf-ray") else "absent"
            raise SystemExit(f"{name} : protection ou disponibilité non confirmée (HTTP {status}, "
                             f"{origin_of_refusal(status, headers, raw)}, cf-ray {ray}).")
        print(f"{name} : actif et accès sans authentification refusé.")

if __name__ == "__main__":
    main()
