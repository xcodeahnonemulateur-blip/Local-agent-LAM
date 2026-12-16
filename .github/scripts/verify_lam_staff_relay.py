#!/usr/bin/env python3
"""Readiness check: neither endpoint can read or submit a report without credentials."""
import json
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener

ORIGIN = "https://lam-bug-relay.yoelcohen069.workers.dev"
CHECKS = (
    ("/v1/reports", 401, "status", "invalid_proof", "Signalements"),
    ("/v1/staff/reports", 401, "code", "denied", "Staff"),
)

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

def main():
    opener = build_opener(NoRedirect())
    for path, want_status, key, want_code, name in CHECKS:
        request = Request(ORIGIN + path, data=b"{}", method="POST",
                          headers={"Content-Type": "application/json"})
        try:
            response = opener.open(request, timeout=12)
        except HTTPError as error:
            response = error
        except (URLError, TimeoutError, OSError):
            raise SystemExit(f"{name} : accès non vérifié.") from None
        with response:
            status = response.code
            try:
                payload = json.loads(response.read(1024))
            except (ValueError, OSError):
                payload = None
        if status != want_status or not isinstance(payload, dict) or payload != {key: want_code}:
            raise SystemExit(f"{name} : protection ou disponibilité non confirmée (HTTP {status}).")
        print(f"{name} : actif et accès sans authentification refusé.")

if __name__ == "__main__":
    main()
