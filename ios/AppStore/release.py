"""Gets a build out: TestFlight group + App Store version + submission.

usage (from ios/AppStore):
  python3 release.py 7            # build number
  python3 release.py 7 --submit   # also send version 1.0 to App Review

Does, in order (each step skips itself if already done):
  1. waits until the build has finished processing
  2. sets export compliance (no non-exempt encryption)
  3. adds the build to the external TestFlight group "Friends" and submits it to Beta Review
     (testers in that group get the invite once Apple approves)
  4. attaches the build to App Store version 1.0
  5. with --submit: submits version 1.0 for App Review
App Privacy can't be set by API — do it once on the website.
"""
import sys, time
import asc

APP = "6852735189"
BUILD_NUMBER = sys.argv[1] if len(sys.argv) > 1 else sys.exit(__doc__)
SUBMIT = "--submit" in sys.argv


def get(path):
    s, r = asc.call("GET", path)
    if s != 200:
        sys.exit(f"GET {path} → {s}: {r}")
    return r


def step(msg):
    print(f"→ {msg}", flush=True)


# 1. Build
step(f"Looking for build {BUILD_NUMBER}…")
build = None
for _ in range(60):
    r = get(f"/v1/builds?filter[app]={APP}&filter[version]={BUILD_NUMBER}&fields[builds]=version,processingState,usesNonExemptEncryption")
    if r["data"]:
        build = r["data"][0]
        state = build["attributes"]["processingState"]
        if state == "VALID":
            break
        print(f"  processing ({state})… waiting 30 s", flush=True)
    else:
        print("  not visible yet… waiting 30 s", flush=True)
    time.sleep(30)
else:
    sys.exit("Build didn't finish processing in 30 min.")
BID = build["id"]
print(f"  build {BUILD_NUMBER} is ready ({BID})")

# 2. Export compliance
if build["attributes"].get("usesNonExemptEncryption") is None:
    step("Setting export compliance (standard HTTPS only)…")
    s, r = asc.call("PATCH", f"/v1/builds/{BID}", {"data": {"type": "builds", "id": BID, "attributes": {"usesNonExemptEncryption": False}}})
    print("  ok" if s == 200 else f"  {s}: {r}")

# 3. TestFlight group "Friends" + Beta Review
groups = get(f"/v1/apps/{APP}/betaGroups?fields[betaGroups]=name,isInternalGroup")["data"]
friends = next((g for g in groups if g["attributes"]["name"] == "Friends"), None)
if friends:
    in_group = [b["id"] for b in get(f"/v1/betaGroups/{friends['id']}/builds?fields[builds]=version")["data"]]
    if BID not in in_group:
        step("Adding build to TestFlight group Friends…")
        s, r = asc.call("POST", f"/v1/betaGroups/{friends['id']}/relationships/builds", {"data": [{"type": "builds", "id": BID}]})
        print("  ok" if s in (200, 204) else f"  {s}: {r}")
    subs = get(f"/v1/betaAppReviewSubmissions?filter[build]={BID}")["data"]
    if not subs:
        step("Submitting build to TestFlight Beta Review…")
        s, r = asc.call("POST", "/v1/betaAppReviewSubmissions", {"data": {"type": "betaAppReviewSubmissions",
                        "relationships": {"build": {"data": {"type": "builds", "id": BID}}}}})
        print("  ok — testers get the invite after approval" if s == 201 else f"  {s}: {r}")
    else:
        print(f"  Beta Review: {subs[0]['attributes'].get('betaReviewState')}")
else:
    print("  (no TestFlight group named Friends — skipped)")

# 4. Attach to App Store version 1.0
versions = get(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&fields[appStoreVersions]=versionString,appStoreState")["data"]
version = next((v for v in versions if v["attributes"]["versionString"] == "1.0"), None)
if not version:
    sys.exit("No App Store version 1.0 found.")
VID = version["id"]
step(f"Attaching build to version 1.0 (state {version['attributes']['appStoreState']})…")
s, r = asc.call("PATCH", f"/v1/appStoreVersions/{VID}/relationships/build", {"data": {"type": "builds", "id": BID}})
print("  ok" if s in (200, 204) else f"  {s}: {r}")

# 5. Submit for App Review
if SUBMIT:
    step("Submitting version 1.0 for App Review…")
    s, r = asc.call("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
                    "relationships": {"app": {"data": {"type": "apps", "id": APP}}}}})
    if s != 201:
        sys.exit(f"  couldn't create submission: {s}: {r}")
    sub = r["data"]["id"]
    s, r = asc.call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems",
                    "relationships": {"reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub}},
                                      "appStoreVersion": {"data": {"type": "appStoreVersions", "id": VID}}}}})
    if s != 201:
        sys.exit(f"  couldn't add version: {s}: {r}\n  (usually: App Privacy not published, or screenshots missing)")
    s, r = asc.call("PATCH", f"/v1/reviewSubmissions/{sub}", {"data": {"type": "reviewSubmissions", "id": sub, "attributes": {"submitted": True}}})
    print("  submitted ✓ — Apple usually reviews within 1–3 days" if s == 200 else f"  {s}: {r}")
else:
    print("\nReady. Run again with --submit to send version 1.0 to App Review.")
