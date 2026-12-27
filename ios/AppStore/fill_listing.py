"""Fill the App Store Connect listing from listing.json (idempotent).

usage: source ~/.appstoreconnect/env && python3 fill_listing.py [build-number]

Sets: localized name/subtitle/privacy URL, description/keywords/promo/support URL,
copyright, categories, content rights, age rating (all "none"), App Review contact +
demo account (from the git-ignored .review-account file) and attaches the build.
Not possible via API (do on the web): App Privacy questionnaire, pricing/availability
if not set, screenshots are handled separately.
"""
from __future__ import annotations

import json, os, re, sys
from asc import call

HERE = os.path.dirname(os.path.abspath(__file__))
L = json.load(open(os.path.join(HERE, "listing.json")))
BUNDLE = "com.daniellizardo.monohabits"


def ok(status, res, what):
    if status >= 300:
        errs = res.get("errors", res) if isinstance(res, dict) else res
        print(f"  ✗ {what}: {status} {json.dumps(errs, ensure_ascii=False)[:600]}")
        return False
    print(f"  ✓ {what}")
    return True


s, r = call("GET", f"/v1/apps?filter[bundleId]={BUNDLE}")
APP = r["data"][0]["id"]
s, r = call("GET", f"/v1/apps/{APP}/appStoreVersions?filter[appStoreState]=PREPARE_FOR_SUBMISSION,DEVELOPER_REJECTED,REJECTED,METADATA_REJECTED")
VER = r["data"][0]["id"]
s, r = call("GET", f"/v1/apps/{APP}/appInfos")
INFO = next(i["id"] for i in r["data"] if i["attributes"]["state"] != "READY_FOR_DISTRIBUTION")
print(f"app {APP} · version {VER} · appInfo {INFO}")

# --- App info: categories, content rights
print("App info")
ok(*call("PATCH", f"/v1/appInfos/{INFO}", {"data": {"type": "appInfos", "id": INFO, "relationships": {
    "primaryCategory": {"data": {"type": "appCategories", "id": L["primaryCategory"]}},
    "secondaryCategory": {"data": {"type": "appCategories", "id": L["secondaryCategory"]}},
}}}), "categories")
ok(*call("PATCH", f"/v1/apps/{APP}", {"data": {"type": "apps", "id": APP, "attributes": {
    "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"}}}), "content rights")

# --- Localized app info (name, subtitle, privacy URL)
s, r = call("GET", f"/v1/appInfos/{INFO}/appInfoLocalizations")
existing = {x["attributes"]["locale"]: x["id"] for x in r["data"]}
for loc, t in L["locales"].items():
    attrs = {"name": t["name"], "subtitle": t["subtitle"], "privacyPolicyUrl": L["privacyPolicyUrl"]}
    if loc in existing:
        ok(*call("PATCH", f"/v1/appInfoLocalizations/{existing[loc]}", {"data": {
            "type": "appInfoLocalizations", "id": existing[loc], "attributes": attrs}}), f"app info {loc}")
    else:
        ok(*call("POST", "/v1/appInfoLocalizations", {"data": {"type": "appInfoLocalizations",
            "attributes": {"locale": loc, **attrs},
            "relationships": {"appInfo": {"data": {"type": "appInfos", "id": INFO}}}}}), f"app info {loc} (new)")

# --- Version: copyright + localized texts
print("Version 1.0")
ok(*call("PATCH", f"/v1/appStoreVersions/{VER}", {"data": {"type": "appStoreVersions", "id": VER,
    "attributes": {"copyright": L["copyright"]}}}), "copyright")
s, r = call("GET", f"/v1/appStoreVersions/{VER}/appStoreVersionLocalizations")
existing = {x["attributes"]["locale"]: x["id"] for x in r["data"]}
for loc, t in L["locales"].items():
    attrs = {"description": t["description"], "keywords": t["keywords"],
             "promotionalText": t["promotionalText"], "supportUrl": L["supportUrl"]}
    if loc in existing:
        ok(*call("PATCH", f"/v1/appStoreVersionLocalizations/{existing[loc]}", {"data": {
            "type": "appStoreVersionLocalizations", "id": existing[loc], "attributes": attrs}}), f"texts {loc}")
    else:
        ok(*call("POST", "/v1/appStoreVersionLocalizations", {"data": {"type": "appStoreVersionLocalizations",
            "attributes": {"locale": loc, **attrs},
            "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": VER}}}}}), f"texts {loc} (new)")

# --- Age rating: nothing objectionable. Apple keeps adding/retyping questions, so start
# from "NONE"/False guesses and correct each field from the API's type errors.
print("Age rating")
s, r = call("GET", f"/v1/appInfos/{INFO}/ageRatingDeclaration")
if s < 300 and r.get("data"):
    decl = r["data"]
    attrs = {k: (False if isinstance(v, bool) else "NONE") for k, v in decl["attributes"].items()
             if k not in ("kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride", "developerAgeRatingInfoUrl", "gracRatingClassificationNumber")}
    for _ in range(6):
        s, res = call("PATCH", f"/v1/ageRatingDeclarations/{decl['id']}", {"data": {
            "type": "ageRatingDeclarations", "id": decl["id"], "attributes": attrs}})
        if s < 300:
            break
        fixed = False
        for e in res.get("errors", []):
            field = e.get("source", {}).get("pointer", "").rsplit("/", 1)[-1]
            d = e.get("detail", "")
            if field in attrs and "Expected a BOOLEAN" in d:
                attrs[field] = False; fixed = True
            elif field in attrs and ("got BOOLEAN" in d or "enum" in d.lower() or "Expected a STRING" in d):
                attrs[field] = "NONE"; fixed = True
            elif field in attrs and ("not allowed" in d.lower() or "unknown" in d.lower() or "uri" in d.lower()):
                attrs.pop(field); fixed = True
        if not fixed:
            break
    ok(s, res, "age rating 4+")
else:
    ok(s, r, "age rating (read)")

# --- App Review details (demo account from local, git-ignored file)
print("App Review")
cred_path = os.path.join(HERE, ".review-account")
cred = open(cred_path).read() if os.path.exists(cred_path) else ""
demo_user = (re.search(r"email: (\S+)", cred) or [None, None])[1]
demo_pw = (re.search(r"password: (\S+)", cred) or [None, None])[1]
rv = L["review"]
attrs = {"contactFirstName": rv["contactFirstName"], "contactLastName": rv["contactLastName"],
         "contactEmail": rv["contactEmail"], "notes": rv["notes"],
         "demoAccountRequired": bool(demo_user), "demoAccountName": demo_user, "demoAccountPassword": demo_pw}
if os.environ.get("REVIEW_PHONE"):
    attrs["contactPhone"] = os.environ["REVIEW_PHONE"]
s, r = call("GET", f"/v1/appStoreVersions/{VER}/appStoreReviewDetail")
if s < 300 and r.get("data"):
    rid = r["data"]["id"]
    ok(*call("PATCH", f"/v1/appStoreReviewDetails/{rid}", {"data": {"type": "appStoreReviewDetails", "id": rid,
        "attributes": attrs}}), "review contact + demo account")
else:
    ok(*call("POST", "/v1/appStoreReviewDetails", {"data": {"type": "appStoreReviewDetails", "attributes": attrs,
        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": VER}}}}}),
       "review contact + demo account (new)")

# --- Attach build
print("Build")
want = sys.argv[1] if len(sys.argv) > 1 else None
s, r = call("GET", f"/v1/builds?filter[app]={APP}&filter[processingState]=VALID&sort=-uploadedDate&limit=10")
builds = [b for b in r["data"] if want is None or b["attributes"]["version"] == want]
if builds:
    b = builds[0]
    ok(*call("PATCH", f"/v1/appStoreVersions/{VER}/relationships/build", {"data": {"type": "builds", "id": b["id"]}}),
       f"build {b['attributes']['version']} attached")
else:
    print("  … no processed build yet")
