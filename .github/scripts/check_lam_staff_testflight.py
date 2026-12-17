"""Fail closed if anything can grant the Staff build to another tester."""
import json
import os
import re
import sys
import urllib.request

BASE = "https://api.appstoreconnect.apple.com/v1"

APP = "6836798813"
IDENTIFIER = re.compile(r"[A-Za-z0-9_-]{1,100}\Z")
OWNER_TESTER_ID = "e19699f0-fa82-4f08-b98c-373a8e7b5a37"
# Internal group "LAM Staff — propriétaire": manual distribution, owner only.
STAFF_GROUP_ID = "7d4ec512-8cc5-4b9f-8e8e-b1978dce6fa1"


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
    if not IDENTIFIER.fullmatch(owner):
        raise ValueError("missing owner allowlist")
    groups = items(read, f"/apps/{APP}/betaGroups?limit=200")
    assigned = set()
    if build is not None:
        # /builds/{id}/betaGroups answers 403 with this key: read each group's builds.
        assigned = {get_id(g) for g in groups
                    if build in {get_id(b) for b in items(read,f"/betaGroups/{get_id(g)}/builds?limit=200")}}
    reachable = set()
    def check_testers(rows):
        for tester in rows:
            tester_id=get_id(tester)
            if tester_id != owner:
                raise ValueError("test audience is not limited to owner")
            reachable.add(tester_id)
    for group in groups:
        gid=get_id(group)
        attrs=group["attributes"]
        internal=attrs.get("isInternalGroup")
        auto=attrs.get("hasAccessToAllBuilds")
        if type(internal) is not bool or (internal and type(auto) is not bool):
            raise ValueError("incomplete distribution settings")
        if gid in assigned and not internal:
            raise ValueError("external group assigned to Staff")
        if internal and auto and items(read,f"/betaGroups/{gid}/betaTesters?limit=200"):
            # An automatic internal group receives every new build: it must have no tester.
            raise ValueError("automatic group would receive the build")
        if internal and (auto or gid in assigned):
            check_testers(items(read,f"/betaGroups/{gid}/betaTesters?limit=200"))
    if build is not None:
        check_testers(items(read,f"/builds/{build}/individualTesters?limit=200"))
    if len(reachable)>1:
        raise ValueError("multiple tester records")
    return bool(reachable)


def staff_group_ready(read, group=STAFF_GROUP_ID, owner=OWNER_TESTER_ID):
    """The target group must be internal, manual and contain only the owner."""
    groups={get_id(g):g for g in items(read, f"/apps/{APP}/betaGroups?limit=200")}
    attrs=groups.get(group,{}).get("attributes",{})
    if attrs.get("isInternalGroup") is not True or attrs.get("hasAccessToAllBuilds") is not False:
        raise ValueError("staff group is not internal and manual")
    if [get_id(t) for t in items(read,f"/betaGroups/{group}/betaTesters?limit=200")] != [owner]:
        raise ValueError("staff group is not limited to owner")
    return True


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
        assigned=only_owner(live_read,OWNER_TESTER_ID,build)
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
