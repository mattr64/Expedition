#!/bin/zsh
# Archives Expedition and uploads it to TestFlight using the App Store Connect API key.
# The build number is bumped automatically by App Store Connect.
# The key file itself lives outside the project, in ~/.appstoreconnect/private_keys/.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# KEY_ID and ISSUER_ID are kept beside the key, outside the project.
source "$HOME/.appstoreconnect/ids.sh"
KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8"
AUTH=(-authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID" -allowProvisioningUpdates)

xcodegen generate
rm -rf build/Expedition.xcarchive build/export

echo "Archiving…"
xcodebuild -project Expedition.xcodeproj -scheme Expedition -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/Expedition.xcarchive "${AUTH[@]}" archive \
  | grep -E "error|ARCHIVE (SUCCEEDED|FAILED)"

echo "Uploading to TestFlight…"
xcodebuild -exportArchive -archivePath build/Expedition.xcarchive \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath build/export "${AUTH[@]}" \
  | grep -E "error|Upload succeeded|EXPORT (SUCCEEDED|FAILED)"
