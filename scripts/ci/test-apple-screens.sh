#!/usr/bin/env bash
# Compile actual SwiftUI screens into isolated logic-test bundles. No installed application or UI automation.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
out=${1:?Dedicated build directory required}
platform=${2:?macOS or iOS required}
mkdir -p "$out"
out=$(cd "$out" && pwd)
cd "$repo"
case "$platform" in
    macOS) deployment=15.0; destination='platform=macOS';;
    iOS)
        deployment=17.0
        device=${MSIGN_UNIT_DEVICE:-}
        if [[ -z $device ]]; then
            xcrun simctl list devices available -j > "$out/devices.json"
            xcrun simctl list runtimes -j > "$out/runtimes.json"
            python3 scripts/ci/select_apple_ui_targets.py "$out/devices.json" "$out/runtimes.json" \
                "$(xcrun --sdk iphonesimulator --show-sdk-version)" > "$out/targets.tsv"
            device=$(awk -F '\t' '$1 == "iPhone" { print $2 }' "$out/targets.tsv")
        fi
        [[ $device =~ ^[0-9A-Fa-f-]{36}$ ]] || exit 2
        if xcrun simctl list devices | grep -F "($device) (Shutdown)" >/dev/null; then
            trap 'xcrun simctl shutdown "$device" 2>/dev/null || true' EXIT
        fi
        destination="platform=iOS Simulator,id=$device";;
    *) exit 2;;
esac
name=ScreenTests$platform
cat > "$out/$name.yml" <<SPEC
name: $name
packages:
  MoldSignKit:
    path: "$repo/swift/MoldSignKit"
targets:
  $name:
    type: bundle.unit-test
    platform: $platform
    deploymentTarget: "$deployment"
    sources:
      - path: "$repo/apple/Apps/Shared"
        includes: ["**/*.swift", "Resources/Localizable.xcstrings", "Resources/TokenArtwork.xcassets"]
      - path: "$repo/apple/Apps/$platform"
        includes: ["**/*.swift"]
      - path: "$repo/apple/Tests/ScreenIntegration"
    dependencies:
      - package: MoldSignKit
    settings:
      base:
        SWIFT_VERSION: "5.0"
        PRODUCT_BUNDLE_IDENTIFIER: md.esemnbun.qa.$name
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_ACTIVE_COMPILATION_CONDITIONS: DEBUG
        ENABLE_USER_SCRIPT_SANDBOXING: YES
schemes:
SPEC
write_scheme() {
    cat >> "$out/$name.yml" <<SPEC
  $1:
    build:
      targets:
        $name: [test]
    test:
      targets: [$name]
      gatherCoverageData: true
      environmentVariables:
        MSIGN_QA_NO_HARDWARE: "1"
        MSIGN_DEMO_PREFERENCES_SUITE: md.esemnbun.qa.$name-$(uuidgen)
SPEC
    if [[ $1 == "$name" ]]; then
        echo '        MSIGN_DEMO_CARDS: "2"' >> "$out/$name.yml"
    fi
}
write_scheme "$name"
write_scheme "$name-offline"
xcodegen generate --spec "$out/$name.yml"
build="$out/$name-build"
run_suite() {
    local scheme=$1 binary
    shift
    xcodebuild -project "$out/$name.xcodeproj" -scheme "$scheme" -derivedDataPath "$build" \
        -configuration Debug -destination "$destination" -enableCodeCoverage YES -collect-test-diagnostics never -parallel-testing-enabled NO \
        -jobs "${SCREEN_TEST_JOBS:-3}" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES "$@" test
    if [[ $platform == macOS ]]; then
        binary="$build/Build/Products/Debug/$name.xctest/Contents/MacOS/$name"
    else
        binary="$build/Build/Products/Debug-iphonesimulator/$name.xctest/$name"
    fi
    xcrun llvm-cov export -format=lcov -skip-functions -instr-profile "$build"/Build/ProfileData/*/Coverage.profdata \
        "$binary" "$repo/apple/Apps" > "$out/$scheme.lcov"
}
if [[ $platform == macOS ]]; then
    run_suite "$name" "-skip-testing:$name/MacOfflineTests"
    run_suite "$name-offline" "-only-testing:$name/MacOfflineTests" "-only-testing:$name/TokenSettingsFixtureTests"
else
    run_suite "$name"
    run_suite "$name-offline" "-only-testing:$name/TokenSettingsFixtureTests"
fi
