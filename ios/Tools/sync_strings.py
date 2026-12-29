"""Rebuilds Shared/Localizable.xcstrings (en → de, es) from a build's extracted strings.

usage:
  xcodebuild ... -derivedDataPath /tmp/dd build      # SWIFT_EMIT_LOC_STRINGS=YES is set
  python3 Tools/sync_strings.py /tmp/dd
New English strings without a translation are listed; add them to Tools/translations.py.
"""
import glob, json, os, re, sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from translations import T  # noqa: E402

dd = sys.argv[1] if len(sys.argv) > 1 else "/tmp/dd"
keys = set()
for f in glob.glob(os.path.join(dd, "Build/Intermediates.noindex/**/*.stringsdata"), recursive=True):
    for e in json.load(open(f)).get("tables", {}).get("Localizable", []):
        keys.add(e["key"])
if not keys:
    sys.exit(f"No .stringsdata under {dd}; build first.")

symbols_only = lambda k: not re.search(r"[A-Za-z]", re.sub(r"%(lld|@|%)", "", k))
strings, missing = {}, []
for k in sorted(keys):
    if symbols_only(k):
        strings[k] = {"shouldTranslate": False}
    elif T.get(k, ("", ""))[0]:
        de, es = T[k]
        strings[k] = {"localizations": {
            "de": {"stringUnit": {"state": "translated", "value": de}},
            "es": {"stringUnit": {"state": "translated", "value": es}},
        }}
    else:
        missing.append(k)
        strings[k] = {}
out = os.path.join(here, "..", "Shared", "Localizable.xcstrings")
json.dump({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, open(out, "w"), ensure_ascii=False, indent=2)
print(f"{len(strings)} strings written; untranslated: {missing}")
