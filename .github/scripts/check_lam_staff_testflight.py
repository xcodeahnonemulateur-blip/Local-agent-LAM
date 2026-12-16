"""Fail closed if anything can grant the Staff build to another tester."""
import json
import os
import re
import sys
import urllib.request

BASE = "https://api.appstoreconnect.apple.com/v1"

APP = "6836798813"
IDENTIFIER = re.compile(r"[A-Za-z0-9_-]{1,100}\Z")
MAIL = re.compile(r"[^\s@]+@[^\s@]+\Z")


def get_id(record):
    value = record.get("id")
    if not isinstance(value, str) or not IDENTIFIER.fullmatch(value):
        raise ValueError("invalid Apple relationship")
    return value


def items(read, path):
    response = read(path)
    if response.get("links",{}).get("next"):
        raise ValueError("Apple audience result is paginated")
    data = response["data"]
    if not isinstance(data,list):
        raise ValueError("invalid Apple audience list")
    return data


def only_owner(read, owner, build=None):
    if not MAIL.fullmatch(owner) or len(owner)>254:
        raise ValueError("missing owner allowlist")
    owner = owner.casefold()
    groups = items(read, f"/apps/{APP}/betaGroups?limit=200")
    assigned = set()
    if build is not None:
        assigned = {get_id(g) for g in items(read,f"/builds/{build}/betaGroups?limit=200")}
        if not assigned.issubset({get_id(g) for g in groups}):
            raise ValueError("unrecognized build group")
    reachable = set()
    def check_testers(rows):
        for tester in rows:
            address = tester["attributes"].get("email")
            if not isinstance(address,str) or address.casefold() != owner:
                raise ValueError("test audience is not limited to owner")
            reachable.add(get_id(tester))
    for group in groups:
        gid=get_id(group)
        attrs=group["attributes"]
        internal=attrs.get("isInternalGroup")
        auto=attrs.get("hasAccessToAllBuilds")
        if type(internal) is not bool or type(auto) is not bool:
            raise ValueError("incomplete distribution settings")
        if gid in assigned and not internal:
            raise ValueError("external group assigned to Staff")
        if internal and (auto or gid in assigned):
            check_testers(items(read,f"/betaGroups/{gid}/betaTesters?limit=200"))
    if build is not None:
        check_testers(items(read,f"/builds/{build}/individualTesters?limit=200"))
    if len(reachable)>1:
        raise ValueError("multiple tester records")
    return bool(reachable)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*_args,**_kwargs):
        return None


def live_read(path):
    import base64
    import time
    import jwt
    key=os.environ["APP_STORE_CONNECT_PRIVATE_KEY"]
    if "BEGIN PRIVATE KEY" not in key:
        key=base64.b64decode(key).decode()
    now=int(time.time())
    token=jwt.encode(
        {"iss":os.environ["APP_STORE_CONNECT_ISSUER_ID"],"iat":now,"exp":now+600,"aud":"appstoreconnect-v1"},
        key,algorithm="ES256",headers={"kid":os.environ["APP_STORE_CONNECT_KEY_ID"],"typ":"JWT"}
    )
    req=urllib.request.Request(BASE+path,headers={"Authorization":"Bearer "+token})
    with urllib.request.build_opener(NoRedirect()).open(req,timeout=30) as reply:
        return json.load(reply)


if __name__=="__main__":
    try:
        build=sys.argv[1] if len(sys.argv)>1 else None
        if build is not None and not IDENTIFIER.fullmatch(build):
            raise ValueError("invalid build ID")
        assigned=only_owner(live_read,os.environ["LAM_STAFF_OWNER_TESTFLIGHT_EMAIL"],build)
        if build is not None and not assigned:
            raise ValueError("owner has not been assigned")
        print("Audience TestFlight vérifiée : aucun autre compte.")
    except Exception as error:
        # Never log returned records, tester emails, or credentials.
        suffix=str(error) if type(error) is ValueError else type(error).__name__
        # JSON parsing and type errors must not echo any Apple response.
        if not re.fullmatch(r"[a-z ]{5,75}",suffix):
            suffix="état Apple non confirmé"
        sys.exit("Distribution Staff arrêtée : "+suffix)
