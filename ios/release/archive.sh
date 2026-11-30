#!/bin/bash
set -euo pipefail
umask 077

if [[ $# != 1 ]]; then
  echo "Usage: bash ios/release/archive.sh NEW_PRIVATE_OUTPUT_DIRECTORY" >&2
  exit 2
fi

: "${LABELPRINT_BUILD_NUMBER:?Choose a build number greater than the last published build}"
: "${LABELPRINT_SIGNING_TEAM:?Set the Apple Developer team ID}"
: "${LABELPRINT_SIGNING_IDENTITY:?Set the Apple Distribution certificate SHA-1 fingerprint}"
: "${LABELPRINT_SIGNING_KEYCHAIN:?Set the temporary signing keychain path}"
: "${LABELPRINT_APP_PROFILE:?Set the Ad Hoc profile name for the app}"
: "${LABELPRINT_APP_PROFILE_UUID:?Set the Ad Hoc profile UUID for the app}"
: "${LABELPRINT_SHARE_PROFILE:?Set the Ad Hoc profile name for the share extension}"
: "${LABELPRINT_SHARE_PROFILE_UUID:?Set the Ad Hoc profile UUID for the share extension}"

if [[ ! "$LABELPRINT_BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
  echo "The build number must be a positive integer." >&2
  exit 2
fi

ios_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
output_parent=$(cd "$(dirname "$1")" && pwd -P)
output_dir="$output_parent/$(basename "$1")"
case "$output_dir/" in
  "$(dirname "$ios_dir")/"*)
    echo "Use an output directory outside the source checkout." >&2
    exit 2
    ;;
esac
mkdir "$output_dir"

# Isolate project generation from the simulator build.
source_dir="$output_dir/source"
mkdir "$source_dir"
for entry in project.yml prepare-app-icon.sh App Icon Shared ShareExtension ShareResources UITests; do
  ditto "$ios_dir/$entry" "$source_dir/$entry"
done
(cd "$source_dir" && xcodegen generate --quiet)

{
  printf 'DEVELOPMENT_TEAM[sdk=iphoneos*] = %s\n' "$LABELPRINT_SIGNING_TEAM"
  printf 'CODE_SIGN_STYLE[sdk=iphoneos*] = Manual\n'
  printf 'CODE_SIGN_IDENTITY[sdk=iphoneos*] = %s\n' "$LABELPRINT_SIGNING_IDENTITY"
  printf 'OTHER_CODE_SIGN_FLAGS[sdk=iphoneos*] = --keychain "%s"\n' "$LABELPRINT_SIGNING_KEYCHAIN"
  printf 'CURRENT_PROJECT_VERSION[sdk=iphoneos*] = %s\n' "$LABELPRINT_BUILD_NUMBER"
  printf 'LABELPRINT_APP_PROFILE[sdk=iphoneos*] = %s\n' "$LABELPRINT_APP_PROFILE"
  printf 'LABELPRINT_SHARE_PROFILE[sdk=iphoneos*] = %s\n' "$LABELPRINT_SHARE_PROFILE"
} > "$output_dir/signing.xcconfig"

python3 - "$output_dir" <<'PY'
import os
from pathlib import Path
import plistlib
import sys

with (Path(sys.argv[1]) / "export-options.plist").open("wb") as output:
    plistlib.dump({
        "method": "release-testing",
        "destination": "export",
        "signingStyle": "manual",
        "signingCertificate": os.environ["LABELPRINT_SIGNING_IDENTITY"],
        "teamID": os.environ["LABELPRINT_SIGNING_TEAM"],
        "manageAppVersionAndBuildNumber": False,
        "provisioningProfiles": {
            "com.nerdswhofish.labelprint": os.environ["LABELPRINT_APP_PROFILE"],
            "com.nerdswhofish.labelprint.share": os.environ["LABELPRINT_SHARE_PROFILE"],
        },
    }, output)
PY

if ! xcodebuild archive -project "$source_dir/LabelPrint.xcodeproj" -scheme LabelPrint \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$output_dir/derived" -archivePath "$output_dir/LabelPrint.xcarchive" \
  -xcconfig "$output_dir/signing.xcconfig" > "$output_dir/archive.log" 2>&1; then
  echo "Archive failed. See the private archive.log." >&2
  exit 1
fi

if ! xcodebuild -exportArchive -archivePath "$output_dir/LabelPrint.xcarchive" \
  -exportPath "$output_dir/export" -exportOptionsPlist "$output_dir/export-options.plist" \
  > "$output_dir/export.log" 2>&1; then
  echo "Export failed. See the private export.log." >&2
  exit 1
fi

ipa="$output_dir/export/LabelPrint.ipa"
ditto -x -k "$ipa" "$output_dir/verification"
python3 "$ios_dir/release/verify.py" "$output_dir/verification/Payload/LabelPrint.app"
shasum -a 256 "$ipa"
