#!/usr/bin/env bash
# Build release APK + AAB into dist/android/ as eSemnBun-<version>.apk / .aab  (AND-10, UX-12)
# The standard and Huawei APKs share application ID md.esemnbun.app and the embedded browser.
# The separately marked AppGallery edition goes to dist/android/appgallery/ as
# eSemnBun-<version>-appgallery.apk: same application ID, version code and signing key, for Huawei only.
#
# Signing (optional, all four together) — the upload key never goes into the repo:
#   ANDROID_KEYSTORE  ANDROID_KEYSTORE_PASSWORD  ANDROID_KEY_ALIAS  ANDROID_KEY_PASSWORD
# Without them the APK is signed with the local debug keystore (sideload testing only) and the AAB is unsigned;
# those two keep a -debugsigned / -unsigned suffix so they are never mistaken for release artifacts.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist/android"
python3 "$ROOT/scripts/ci/android_build_policy.py" --verify-wrapper
rm -rf "$OUT" && mkdir -p "$OUT"
cd "$ROOT/android"
VER="$(sed -n 's/^ *versionName *= *"\(.*\)".*/\1/p' app/build.gradle.kts | head -1)"
NAME="eSemnBun-${VER:?versionName not found in app/build.gradle.kts}"

echo "▸ Gradle release build"
"$ROOT/scripts/gradle-ci.sh" --quiet :app:assembleRelease :app:bundleRelease
echo "▸ Gradle release build, AppGallery edition"
"$ROOT/scripts/gradle-ci.sh" --quiet -PappGallery=true :app:assembleRelease

APK_IN="$(ls app/build/outputs/apk/release/*.apk | head -1)"
AAB_IN="$(ls app/build/outputs/bundle/release/*.aab | head -1)"
GALLERY_BUILD="app/build/appgallery/outputs"
GALLERY_IN="$(ls "$GALLERY_BUILD"/apk/release/*.apk | head -1)"
GALLERY="$OUT/appgallery"
mkdir -p "$GALLERY/optimization"
# Fail before signing if the actual AAB lacks the selected AGP/R8 optimization.
python3 "$ROOT/scripts/ci/android_build_policy.py" --aab "$AAB_IN"
# Check the destination marker, browser code and eID resources before signing either edition.
python3 "$ROOT/scripts/android_edition.py" --expect standard "$APK_IN"
python3 "$ROOT/scripts/android_edition.py" --expect standard "$AAB_IN"
python3 "$ROOT/scripts/android_edition.py" --expect appgallery "$GALLERY_IN"
BT="$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/* | sort -V | tail -1)"

if [[ -n "${ANDROID_KEYSTORE:-}" ]]; then
  KS=(--ks "$ANDROID_KEYSTORE" --ks-pass "env:ANDROID_KEYSTORE_PASSWORD" --ks-key-alias "$ANDROID_KEY_ALIAS" --key-pass "env:ANDROID_KEY_PASSWORD")
  "$BT/zipalign" -f -p 4 "$APK_IN" "$OUT/$NAME-aligned.apk"
  "$BT/apksigner" sign "${KS[@]}" --out "$OUT/$NAME.apk" "$OUT/$NAME-aligned.apk"
  rm "$OUT/$NAME-aligned.apk"
  "$BT/zipalign" -f -p 4 "$GALLERY_IN" "$GALLERY/$NAME-aligned.apk"
  "$BT/apksigner" sign "${KS[@]}" --out "$GALLERY/$NAME-appgallery.apk" "$GALLERY/$NAME-aligned.apk"
  rm "$GALLERY/$NAME-aligned.apk"
  jarsigner -keystore "$ANDROID_KEYSTORE" -storepass:env ANDROID_KEYSTORE_PASSWORD -keypass:env ANDROID_KEY_PASSWORD \
    -signedjar "$OUT/$NAME.aab" "$AAB_IN" "$ANDROID_KEY_ALIAS" >/dev/null
else
  echo "▸ No release key: signing the APK with the debug keystore (testing only)"
  "$BT/zipalign" -f -p 4 "$APK_IN" "$OUT/$NAME-aligned.apk"
  "$BT/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --ks-key-alias androiddebugkey \
    --key-pass pass:android --out "$OUT/$NAME-debugsigned.apk" "$OUT/$NAME-aligned.apk"
  rm "$OUT/$NAME-aligned.apk"
  "$BT/zipalign" -f -p 4 "$GALLERY_IN" "$GALLERY/$NAME-aligned.apk"
  "$BT/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --ks-key-alias androiddebugkey \
    --key-pass pass:android --out "$GALLERY/$NAME-appgallery-debugsigned.apk" "$GALLERY/$NAME-aligned.apk"
  rm "$GALLERY/$NAME-aligned.apk"
  cp "$AAB_IN" "$OUT/$NAME-unsigned.aab"
fi
# Retain retracing/build evidence with the exact signed AAB. Only APK/AAB files
# are public Release assets; optimization evidence remains in Actions artifacts.
mkdir -p "$OUT/optimization"
cp app/build/outputs/mapping/release/mapping.txt "$OUT/optimization/"
cp app/build/outputs/mapping/release/configuration.txt "$OUT/optimization/"
FINAL_AAB=("$OUT"/*.aab)
python3 "$ROOT/scripts/android_edition.py" --expect standard "${FINAL_AAB[0]}"
python3 "$ROOT/scripts/ci/android_build_policy.py" --aab "${FINAL_AAB[0]}" > "$OUT/optimization/build-policy.json"
cat "$OUT/optimization/build-policy.json"
# The AppGallery edition is optimized on its own, so its stack traces need its own mapping.
cp "$GALLERY_BUILD/mapping/release/mapping.txt" "$GALLERY_BUILD/mapping/release/configuration.txt" "$GALLERY/optimization/"
"$BT/apksigner" verify --print-certs "$OUT"/*.apk | head -3
"$BT/apksigner" verify --print-certs "$GALLERY"/*.apk | head -3
python3 "$ROOT/scripts/android_edition.py" --expect standard "$OUT"/*.apk
python3 "$ROOT/scripts/android_edition.py" --expect appgallery "$GALLERY"/*.apk
echo "✔ $(ls "$OUT")"
echo "✔ appgallery: $(ls "$GALLERY")"
