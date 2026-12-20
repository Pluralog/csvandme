#!/usr/bin/env python3
"""App Store Connect API client for CSVandMe releases (no dependencies beyond `cryptography`).

    python3 scripts/asc.py check                 # app, versions, builds
    python3 scripts/asc.py metadata              # texts from docs/APPSTORE.md, URLs, category, age rating
    python3 scripts/asc.py screenshots           # build/appstore/<lang>/*.png → screenshot sets
    python3 scripts/asc.py attach [build]        # attach a processed build to the editable version

Key: the team API key shared by all apps, outside the repository:
~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 plus ~/.appstoreconnect/asc.json {"key_id": …, "issuer_id": …}.
ASC_KEY_DIR / ASC_KEY_ID / ASC_ISSUER_ID override this. Nothing here submits for review — that stays a click in App Store Connect.
"""
import base64, hashlib, json, os, re, sys, time, urllib.error, urllib.request
from pathlib import Path

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

ROOT = Path(__file__).resolve().parent.parent
KEY_DIR = Path(os.environ.get("ASC_KEY_DIR", Path.home() / ".appstoreconnect"))
_CONF_FILE = KEY_DIR / "asc.json"
_CONF = json.loads(_CONF_FILE.read_text()) if _CONF_FILE.exists() else {}
KEY_ID = os.environ.get("ASC_KEY_ID", _CONF.get("key_id", ""))
ISSUER = os.environ.get("ASC_ISSUER_ID", _CONF.get("issuer_id", ""))
BUNDLE_ID = "de.pluralog.csvandme"
API = "https://api.appstoreconnect.apple.com"
# card folder / section of docs/APPSTORE.md → App Store locale (English = the primary locale en-GB)
LOCALES = {"en": ("English (U.S.)", "en-GB"), "de": ("German", "de-DE"),
           "fr": ("French", "fr-FR"), "es": ("Spanish (Spain)", "es-ES")}
SUBTITLE = "Advanced CSV Editor & Viewer"   # brand tagline, never translated (CLAUDE.md)
PRIVACY_URL = "https://github.com/Pluralog/csvandme/blob/main/docs/PRIVACY.md"
SUPPORT_URL = "https://github.com/Pluralog/csvandme/issues"
COPYRIGHT = "© 2026 Pluralog"


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def key_file() -> Path:
    for p in (KEY_DIR / "private_keys" / f"AuthKey_{KEY_ID}.p8", KEY_DIR / f"AuthKey_{KEY_ID}.p8"):
        if p.exists():
            return p
    raise SystemExit(f"No key AuthKey_{KEY_ID}.p8 in {KEY_DIR}")


def token() -> str:
    if not (KEY_ID and ISSUER):
        raise SystemExit(f"key_id / issuer_id missing ({_CONF_FILE})")
    key = serialization.load_pem_private_key(key_file().read_bytes(), None)
    head = b64(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())
    now = int(time.time())
    body = b64(json.dumps({"iss": ISSUER, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}).encode())
    der = key.sign(f"{head}.{body}".encode(), ec.ECDSA(hashes.SHA256()))
    r, s = decode_dss_signature(der)
    return f"{head}.{body}.{b64(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"


_tok = None


def call(method: str, path: str, body=None, ok_errors=()):
    global _tok
    _tok = _tok or token()
    url = path if path.startswith("http") else API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": f"Bearer {_tok}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        err = json.loads(e.read() or b"{}")
        codes = [x.get("code", "") for x in err.get("errors", [])]
        if any(c in ok_errors for c in codes):
            return {"_error": err}
        raise SystemExit(f"{method} {path} → HTTP {e.code}\n{json.dumps(err, indent=2, ensure_ascii=False)}")


def app():
    apps = call("GET", f"/v1/apps?filter[bundleId]={BUNDLE_ID}")["data"]
    if not apps:
        raise SystemExit(f"no app with bundle ID {BUNDLE_ID} in App Store Connect")
    return apps[0]


def editable_version(app_id: str):
    vs = call("GET", f"/v1/apps/{app_id}/appStoreVersions?filter[platform]=MAC_OS")["data"]
    for v in vs:
        if v["attributes"]["appStoreState"] in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED",
                                                 "METADATA_REJECTED", "INVALID_BINARY"):
            return v
    raise SystemExit("no editable macOS version (create one in App Store Connect)")


def editable_app_info(app_id: str):
    infos = call("GET", f"/v1/apps/{app_id}/appInfos")["data"]
    for i in infos:
        if i["attributes"].get("appStoreState", i["attributes"].get("state")) not in ("READY_FOR_SALE", "READY_FOR_DISTRIBUTION"):
            return i
    return infos[0]


def store_texts() -> dict:
    """Per locale: promotional text, keywords, description — from docs/APPSTORE.md."""
    md = (ROOT / "docs/APPSTORE.md").read_text()
    out = {}
    for lang, (section, loc) in LOCALES.items():
        part = md.split(f"\n## {section}\n", 1)[1].split("\n---\n", 1)[0]
        fields = re.findall(r"\*\*([^*]+)\*\*\n(.*?)(?=\n\*\*[^*]+\*\*\n|\Z)", part, re.S)
        vals = [v.strip() for _, v in fields]
        # order in every section: promotional text, keywords, description, what's new
        out[loc] = {"promotionalText": vals[0], "keywords": vals[1], "description": vals[2]}
    return out


def cmd_check():
    a = app()
    print("app:", a["id"], a["attributes"]["name"], a["attributes"]["bundleId"], a["attributes"]["primaryLocale"])
    v = call("GET", f"/v1/apps/{a['id']}/appStoreVersions")["data"]
    for x in v:
        print("version:", x["id"], x["attributes"]["platform"], x["attributes"]["versionString"], x["attributes"]["appStoreState"])
    b = call("GET", f"/v1/builds?filter[app]={a['id']}&limit=10")["data"]
    for x in b:
        print("build:", x["id"], x["attributes"]["version"], x["attributes"]["processingState"])
    for k, t in store_texts().items():
        print(k, {f: len(t[f]) for f in t})


def cmd_metadata():
    a = app()
    call("PATCH", f"/v1/apps/{a['id']}", {"data": {"type": "apps", "id": a["id"], "attributes": {
        "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"}}})
    info = editable_app_info(a["id"])
    call("PATCH", f"/v1/appInfos/{info['id']}", {"data": {"type": "appInfos", "id": info["id"], "relationships": {
        "primaryCategory": {"data": {"type": "appCategories", "id": "PRODUCTIVITY"}},
        "secondaryCategory": {"data": {"type": "appCategories", "id": "DEVELOPER_TOOLS"}}}}})
    print("categories: Productivity / Developer Tools")
    # app info localizations: name, subtitle, privacy policy
    have = {x["attributes"]["locale"]: x for x in call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]}
    for _, loc in LOCALES.values():
        attrs = {"name": "CSVandMe", "subtitle": SUBTITLE, "privacyPolicyUrl": PRIVACY_URL}
        if loc in have:
            call("PATCH", f"/v1/appInfoLocalizations/{have[loc]['id']}", {"data": {
                "type": "appInfoLocalizations", "id": have[loc]["id"], "attributes": attrs}})
        else:
            call("POST", "/v1/appInfoLocalizations", {"data": {"type": "appInfoLocalizations",
                 "attributes": {"locale": loc, **attrs},
                 "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}})
        print("app info:", loc)
    # version: copyright + localizations
    v = editable_version(a["id"])
    call("PATCH", f"/v1/appStoreVersions/{v['id']}", {"data": {"type": "appStoreVersions", "id": v["id"],
         "attributes": {"copyright": COPYRIGHT}}})
    have = {x["attributes"]["locale"]: x for x in
            call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]}
    for loc, t in store_texts().items():
        attrs = {**t, "supportUrl": SUPPORT_URL}
        if loc in have:
            call("PATCH", f"/v1/appStoreVersionLocalizations/{have[loc]['id']}", {"data": {
                "type": "appStoreVersionLocalizations", "id": have[loc]["id"], "attributes": attrs}})
        else:
            call("POST", "/v1/appStoreVersionLocalizations", {"data": {"type": "appStoreVersionLocalizations",
                 "attributes": {"locale": loc, **attrs},
                 "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
        print("version texts:", loc)
    # age rating: nothing of it applies → 4+
    decl = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
    attrs = {}
    for k in decl["attributes"]:
        if k in ("kidsAgeBand", "ageRatingOverride", "koreaAgeRatingOverride", "ageRatingOverrideV2",
                 "developerAgeRatingInfoUrl"):
            continue
        attrs[k] = None
    print("age rating fields:", ", ".join(sorted(attrs)))
    return decl


def cmd_age_rating(values: dict):
    a = app()
    info = editable_app_info(a["id"])
    decl = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
    call("PATCH", f"/v1/ageRatingDeclarations/{decl['id']}", {"data": {
        "type": "ageRatingDeclarations", "id": decl["id"], "attributes": values}})
    print("age rating set")


def cmd_screenshots():
    a = app()
    v = editable_version(a["id"])
    locs = {x["attributes"]["locale"]: x for x in
            call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]}
    for lang, (_, loc) in LOCALES.items():
        files = sorted((ROOT / "build/appstore" / lang).glob("*.png"))
        if not files or loc not in locs:
            print("skip", loc); continue
        sets = call("GET", f"/v1/appStoreVersionLocalizations/{locs[loc]['id']}/appScreenshotSets")["data"]
        s = next((x for x in sets if x["attributes"]["screenshotDisplayType"] == "APP_DESKTOP"), None)
        if s:  # replace what is there
            for old in call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots")["data"]:
                call("DELETE", f"/v1/appScreenshots/{old['id']}")
        else:
            s = call("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                     "attributes": {"screenshotDisplayType": "APP_DESKTOP"},
                     "relationships": {"appStoreVersionLocalization": {"data": {
                         "type": "appStoreVersionLocalizations", "id": locs[loc]["id"]}}}}})["data"]
        for f in files:
            blob = f.read_bytes()
            shot = call("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots",
                        "attributes": {"fileName": f"{lang}-{f.name}", "fileSize": len(blob)},
                        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": s["id"]}}}}})["data"]
            for op in shot["attributes"]["uploadOperations"]:
                part = blob[op["offset"]:op["offset"] + op["length"]]
                req = urllib.request.Request(op["url"], data=part, method=op["method"],
                                             headers={h["name"]: h["value"] for h in op["requestHeaders"]})
                urllib.request.urlopen(req).read()
            call("PATCH", f"/v1/appScreenshots/{shot['id']}", {"data": {"type": "appScreenshots", "id": shot["id"],
                 "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(blob).hexdigest()}}})
            print(loc, f.name)


def cmd_attach(build_version=None):
    a = app()
    v = editable_version(a["id"])
    builds = call("GET", f"/v1/builds?filter[app]={a['id']}&filter[processingState]=VALID&sort=-uploadedDate&limit=20")["data"]
    if build_version:
        builds = [b for b in builds if b["attributes"]["version"] == build_version]
    if not builds:
        raise SystemExit("no processed build yet (processing takes 5–30 min after the upload)")
    b = builds[0]
    call("PATCH", f"/v1/appStoreVersions/{v['id']}/relationships/build", {"data": {"type": "builds", "id": b["id"]}})
    print("attached build", b["attributes"]["version"], "to version", v["attributes"]["versionString"])


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "check"
    if cmd == "check": cmd_check()
    elif cmd == "metadata": cmd_metadata()
    elif cmd == "age-rating": cmd_age_rating(json.loads(sys.argv[2]))
    elif cmd == "screenshots": cmd_screenshots()
    elif cmd == "attach": cmd_attach(sys.argv[2] if len(sys.argv) > 2 else None)
    elif cmd == "app-id": print(app()["id"])
    else: raise SystemExit(__doc__)
