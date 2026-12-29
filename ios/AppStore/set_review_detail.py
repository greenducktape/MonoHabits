"""Sets App Review contact + demo account on the current App Store version.
usage: python3 set_review_detail.py "+49 151 2345678"
Demo credentials are read from .review-account (local, git-ignored)."""
import re, sys
import asc

VERSION = "5dc1461a-4124-4011-bc80-860d1d8965d9"  # Otro 1.0
phone = sys.argv[1]
cred = open(".review-account").read()
attrs = {
    "contactFirstName": "Daniel", "contactLastName": "Lizardo", "contactEmail": "daniel@lizardo.co",
    "contactPhone": phone,
    "demoAccountName": re.search(r"email: (\S+)", cred).group(1),
    "demoAccountPassword": re.search(r"password: (\S+)", cred).group(1),
    "demoAccountRequired": True,
    "notes": ("Sign in with the demo account below. It contains seven habits and about a year of history, "
              "so every screen (Today, Year, habit stats, Wall) has data.\n\n"
              "- Tick a habit: tap it on Today, or use the home-screen widget.\n"
              "- Siri / Shortcuts: \"Mark Workout done in Otro\".\n"
              "- Account deletion: Settings → Danger zone → Delete account (asks for the password).\n"
              "- Password reset by email: login screen → Forgot password?\n\n"
              "The app talks to our own backend over HTTPS; no third-party analytics or ads."),
}
s, r = asc.call("GET", f"/v1/appStoreVersions/{VERSION}/appStoreReviewDetail")
existing = r.get("data") if isinstance(r, dict) else None
if existing:
    s, r = asc.call("PATCH", f"/v1/appStoreReviewDetails/{existing['id']}",
                    {"data": {"type": "appStoreReviewDetails", "id": existing["id"], "attributes": attrs}})
else:
    s, r = asc.call("POST", "/v1/appStoreReviewDetails", {"data": {"type": "appStoreReviewDetails", "attributes": attrs,
        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": VERSION}}}}})
print(s, "ok" if s in (200, 201) else r)
