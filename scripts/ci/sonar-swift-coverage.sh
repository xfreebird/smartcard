#!/usr/bin/env bash
# Export SwiftPM coverage, including the real CLI process tests in the Apple core job.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
package=${1:?Package path relative to the repository required}
source=${2:?Production source directory relative to the repository required}
report=${3:?Output XML path required}
scratch=${4:?Dedicated SwiftPM scratch path required}
shift 4

cd "$repo"
cli_run=
if [[ $(uname -s) == Darwin && "$package" == swift/MoldSignKit ]]; then
    cli_run=$(mktemp -d "${TMPDIR:-/tmp}/esemnbun-coverage.XXXXXXXX")
    trap 'rm -rf "$cli_run"' EXIT
    unset MSIGN_PIN
    # BridgeEndToEndTests creates a detached signature and original using a simulated card.
    export MSIGN_TEST_EXPORT_DIRECTORY="$cli_run/fixtures"
    swift build --package-path "$package" --scratch-path "$scratch" --enable-code-coverage --product esemnbun
fi
swift test --package-path "$package" --scratch-path "$scratch" --enable-code-coverage
products=$(swift build --package-path "$package" --scratch-path "$scratch" --show-bin-path)
objects=()
for test in "$products"/*.xctest; do
    [[ -e "$test" ]] || continue
    if [[ -d "$test" ]]; then
        test="$test/Contents/MacOS/$(basename "$test" .xctest)"
    fi
    objects+=(-object "$test")
done
if [[ ${#objects[@]} == 0 ]]; then
    echo "No SwiftPM XCTest binaries under $products" >&2
    exit 1
fi

llvm=(llvm-cov)
if [[ $(uname -s) == Darwin ]]; then llvm=(xcrun llvm-cov); fi
profile="$products/codecov/default.profdata"
if [[ -n "$cli_run" ]]; then
    # Some negative tests deliberately clear the subprocess environment. Set the
    # profile path at exec time so those paths count too, with one file per PID.
    cli="$products/esemnbun"
    printf '#!/bin/bash\nexport LLVM_PROFILE_FILE=%q\nexec %q "$@"\n' \
        "$cli_run/cli-%p.profraw" "$cli" > "$cli_run/run-cli"
    chmod 700 "$cli_run/run-cli"
    python3 scripts/test-cli-json.py "$cli_run/run-cli" --detached-fixtures "$MSIGN_TEST_EXPORT_DIRECTORY"

    xcrun llvm-profdata merge -sparse "$profile" "$cli_run"/cli-*.profraw -o "$cli_run/merged.profdata"
    profile="$cli_run/merged.profdata"
    objects+=(-object "$cli")
fi
# The same production line can be exercised by SwiftPM and both platform
# bundles. Merge LCOV records before converting so it is counted only once.
{
    "${llvm[@]}" export -format=lcov -instr-profile "$profile" "${objects[@]:1}" || exit 1
    for extra in "$@"; do
        grep -q '^DA:[0-9]*,[1-9]' "$extra" || { echo "Empty coverage: $extra" >&2; exit 1; }
        cat "$extra" || exit 1
    done
} | tee "$scratch/combined.lcov" | python3 scripts/ci/sonar-lcov.py "$repo" "$source" "$report"

if [[ -n "$cli_run" ]]; then
    # Never accept a core-only report when the instrumented executable was required.
    python3 - "$report" <<'PY'
import sys
import xml.etree.ElementTree as ET

report = ET.parse(sys.argv[1])
for filename in ("main.swift", "FileProtectionCLI.swift", "IdentityCLI.swift"):
    path = "swift/MoldSignKit/Sources/moldsign/" + filename
    if report.find(f"./file[@path='{path}']/lineToCover[@covered='true']") is None:
        raise SystemExit(f"No CLI coverage recorded for {path}")
PY
fi
