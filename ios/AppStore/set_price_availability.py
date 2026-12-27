"""Make the app free and available everywhere except mainland China (needs an ICP filing).

usage: source ~/.appstoreconnect/env && python3 set_price_availability.py
"""
from __future__ import annotations

import json
from asc import call

APP = "6852735189"
EXCLUDE = {"CHN"}

# Free price point (US base territory); skipped if a schedule already exists.
s, r = call("GET", f"/v1/apps/{APP}/appPriceSchedule")
if s == 200:
    print("price: already set")
else:
    s, r = call("GET", f"/v1/apps/{APP}/appPricePoints?filter[territory]=USA&limit=200&fields[appPricePoints]=customerPrice")
    free = next(p for p in r["data"] if float(p["attributes"]["customerPrice"]) == 0.0)
    s, r = call("POST", "/v1/appPriceSchedules", {
        "data": {"type": "appPriceSchedules", "relationships": {
            "app": {"data": {"type": "apps", "id": APP}},
            "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
            "manualPrices": {"data": [{"type": "appPrices", "id": "${price}"}]}}},
        "included": [{"type": "appPrices", "id": "${price}", "attributes": {"startDate": None},
                      "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": free["id"]}}}}]})
    print("price free:", s, "" if s < 300 else json.dumps(r)[:500])

# Availability
s, r = call("GET", "/v1/territories?limit=200")
territories = [t["id"] for t in r["data"]]  # Apple wants every territory listed
refs = [{"type": "territoryAvailabilities", "id": f"${{t-{t}}}"} for t in territories]
included = [{"type": "territoryAvailabilities", "id": f"${{t-{t}}}", "attributes": {"available": t not in EXCLUDE},
             "relationships": {"territory": {"data": {"type": "territories", "id": t}}}} for t in territories]
s, r = call("POST", "/v2/appAvailabilities", {
    "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True},
             "relationships": {"app": {"data": {"type": "apps", "id": APP}},
                               "territoryAvailabilities": {"data": refs}}},
    "included": included})
print(f"availability ({len(territories) - len(EXCLUDE)} of {len(territories)} territories):", s, "" if s < 300 else json.dumps(r)[:500])
