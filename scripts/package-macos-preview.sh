#!/usr/bin/env bash
# Build a desktop preview without a signing account, provisioning profile or notary credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
bash apple/scripts/require-siri-sdk.sh
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/desktop-preview.XXXXXX")
out="$PWD/dist/macos-preview"
mkdir -p "$out"

# The preview has no iCloud profile. Keep the desktop app's smart-card and camera entitlements.
entitlements="$work/Preview.entitlements"
cp apple/Apps/macOS/MoldSign.entitlements "$entitlements"
/usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.ubiquity-kvstore-identifier' "$entitlements"
xcodebuild -quiet -project apple/eSemnBun.xcodeproj -scheme eSemnBun-macOS-Desktop \
  -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$work/build" \
  ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64' CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-1}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_ENTITLEMENTS="$entitlements" build
app="$work/build/Build/Products/Release/eSemnBun.app"
# Xcode can add get-task-allow even for an ad hoc Release build. Keep only the intended entitlements.
codesign --force --options runtime --entitlements "$entitlements" --sign - "$app"
bash apple/scripts/verify-macos-distribution.sh desktop "$app"
codesign -d --entitlements :- "$app" 2>/dev/null > "$work/signed.plist"
python3 - "$work/signed.plist" <<'PYTHON'
import plistlib, sys
with open(sys.argv[1], "rb") as file:
    actual = plistlib.load(file)
if actual != {"com.apple.security.smartcard": True, "com.apple.security.device.camera": True}:
    sys.exit("Unexpected entitlements in the macOS preview")
PYTHON
verify_universal() {
  local archs
  archs=$(xcrun lipo -archs "$1")
  [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || {
    echo "Expected Apple silicon and Intel slices in $1, found $archs" >&2
    exit 1
  }
}
verify_universal "$app/Contents/MacOS/eSemnBun"
verify_universal "$app/Contents/Helpers/esemnbun-reader-watcher"
ditto -c -k --norsrc --keepParent "$app" "$out/eSemnBun-macOS.zip"

# Keep executable modes and the adjacent SwiftPM stamp resources when Actions zips the files.
build=(swift build --package-path swift/MoldSignKit -c release --product esemnbun --arch arm64 --arch x86_64)
"${build[@]}"
bin=$("${build[@]}" --show-bin-path)
bundle=MoldSign_MoldSignKit.bundle
test -s "$bin/$bundle/Contents/Resources/PDFStamp/LiberationSerif-Regular.ttf"
verify_universal "$bin/esemnbun"
codesign --force --options runtime --identifier md.esemnbun.cli --sign - "$bin/esemnbun"
codesign --verify --strict "$bin/esemnbun"
COPYFILE_DISABLE=1 tar -C "$bin" -czf "$out/esemnbun-cli-macOS.tar.gz" esemnbun "$bundle"
