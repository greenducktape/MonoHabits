#!/bin/zsh
# Archive the app and upload it to App Store Connect (lands in TestFlight).
#
# usage: ios/AppStore/upload.sh            # uses the Apple account signed in to Xcode
#        ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_PATH=~/…/AuthKey_XXXX.p8 ios/AppStore/upload.sh
#
# Requires the app record to exist in App Store Connect (bundle id com.daniellizardo.monohabits).
# Without ASC_* env vars, ~/.appstoreconnect/config.env is used if present (API key never expires,
# unlike Xcode's account session).
set -euo pipefail

cd "$(dirname "$0")/.."            # ios/
PROJECT=MonoHabits.xcodeproj
PBX=$PROJECT/project.pbxproj
OUT=${TMPDIR:-/tmp}/monohabits-release
rm -rf "$OUT" && mkdir -p "$OUT"

# Every upload needs a new build number: bump CURRENT_PROJECT_VERSION in all configs.
BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION = ' $PBX | sed -E 's/.*= ([0-9]+);/\1/')
NEXT=$((BUILD + 1))
sed -i '' "s/CURRENT_PROJECT_VERSION = $BUILD;/CURRENT_PROJECT_VERSION = $NEXT;/g" $PBX
VERSION=$(grep -m1 'MARKETING_VERSION = ' $PBX | sed -E 's/.*= (.+);/\1/')
echo "→ Version $VERSION ($NEXT)"

AUTH=()
if [[ -z "${ASC_KEY_ID:-}" && -f ~/.appstoreconnect/config.env ]]; then
  set -a; source ~/.appstoreconnect/config.env; set +a
fi
if [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  AUTH=(-authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "${ASC_KEY_PATH/#\~/$HOME}")
fi

echo "→ Archiving…"
xcodebuild -project $PROJECT -scheme MonoHabits -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/MonoHabits.xcarchive" \
  -allowProvisioningUpdates "${AUTH[@]}" archive | grep -E "error|ARCHIVE" || true
[[ -d "$OUT/MonoHabits.xcarchive" ]] || { echo "Archive failed"; exit 1; }

# Same options as Config/ExportOptions.plist, but uploading instead of exporting.
sed 's#<string>export</string>#<string>upload</string>#' Config/ExportOptions.plist > "$OUT/ExportOptions.plist"

echo "→ Uploading to App Store Connect…"
LOG="$OUT/export.log"
xcodebuild -exportArchive -archivePath "$OUT/MonoHabits.xcarchive" -exportPath "$OUT/export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates "${AUTH[@]}" > "$LOG" 2>&1 || true
tail -5 "$LOG"
if ! grep -q "EXPORT SUCCEEDED" "$LOG"; then
  echo "✗ Upload FAILED (build number $NEXT is used up; the next run takes $((NEXT + 1)))." >&2
  exit 1
fi

echo "Done. Build $VERSION ($NEXT) appears in App Store Connect → TestFlight after processing (~10–30 min)."
echo "Commit the build-number bump: git commit -am 'Build $NEXT'"
