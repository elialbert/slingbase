#!/usr/bin/env bash
# Archive slingbase (Release), export a signed .ipa, and with --upload send it
# to TestFlight. Run on the Mac mini; the coordinator uploads, workers don't.
#
#   scripts/testflight.sh             build/testflight/export/*.ipa, no upload
#   scripts/testflight.sh --upload    the same, then upload to App Store Connect
#
# The App Store Connect API key comes from ~/.appstoreconnect/key.env
# (ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID) unless they're already set; it is
# never in the repo. BUILD_NUMBER defaults to the UTC time, yyyymmddHHMM.
# Signing needs Sara's GUI session, so the archive and export go through
# guirun and buildq.
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=0
for arg in "$@"; do
  case "$arg" in
    --upload) UPLOAD=1 ;;
    *) echo "usage: scripts/testflight.sh [--upload]" >&2; exit 64 ;;
  esac
done

if [ -z "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ] && [ -f "$HOME/.appstoreconnect/key.env" ]; then
  set -a; . "$HOME/.appstoreconnect/key.env"; set +a
fi
if [ -z "${ASC_KEY_PATH:-}" ] || [ -z "${ASC_KEY_ID:-}" ] || [ -z "${ASC_ISSUER_ID:-}" ]; then
  echo "error: set ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID (or make ~/.appstoreconnect/key.env)" >&2
  exit 64
fi
[ -f "$ASC_KEY_PATH" ] || { echo "error: no API key at $ASC_KEY_PATH" >&2; exit 66; }
key="$(cd "$(dirname "$ASC_KEY_PATH")" && pwd)/$(basename "$ASC_KEY_PATH")"
AUTH=(-authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")

BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
OUT="$PWD/build/testflight"
ARCHIVE="$OUT/Slingbase.xcarchive"
rm -rf "$OUT"
mkdir -p "$OUT"

xcodegen generate --quiet
echo "[testflight] archiving build $BUILD_NUMBER"
guirun buildq xcodebuild archive \
  -project Slingbase.xcodeproj -scheme Slingbase -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE" \
  -derivedDataPath "$PWD/build/DerivedData-release" \
  -jobs 4 \
  -allowProvisioningUpdates "${AUTH[@]}" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER"

export_archive() { # <options plist> <output dir>
  guirun xcodebuild -exportArchive -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$1" -exportPath "$2" \
    -allowProvisioningUpdates "${AUTH[@]}"
}

export_archive "$PWD/scripts/ExportOptions.plist" "$OUT/export"
ipa="$(find "$OUT/export" -name '*.ipa' -print -quit)"
[ -n "$ipa" ] || { echo "error: export produced no .ipa" >&2; exit 1; }
echo "[testflight] signed .ipa: $ipa (build $BUILD_NUMBER)"

if [ "$UPLOAD" -eq 0 ]; then
  echo "[testflight] not uploaded (pass --upload)"
  exit 0
fi

cp scripts/ExportOptions.plist "$OUT/UploadOptions.plist"
/usr/libexec/PlistBuddy -c "Set :destination upload" "$OUT/UploadOptions.plist"
export_archive "$OUT/UploadOptions.plist" "$OUT/upload"
echo "[testflight] uploaded build $BUILD_NUMBER; App Store Connect processes it before TestFlight offers it"
