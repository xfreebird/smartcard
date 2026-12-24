#!/bin/bash
set -euo pipefail
serial=${1:?Usage: test-journeys.sh EMULATOR_SERIAL APP_APK TEST_APK OUTPUT}
app=${2:?App APK required}
tests=${3:?Test APK required}
out=${4:?Fresh output directory required}
adb=${ADB:-adb}
[[ "$serial" == emulator-* ]] || { echo 'A dedicated emulator serial is required.' >&2; exit 2; }
[[ ! -e "$out" ]] || { echo 'Use a fresh output directory.' >&2; exit 2; }
mkdir -p "$out"
capture_failure() {
    status=$?
    trap - EXIT
    if [[ "$status" != 0 ]]; then
        "$adb" -s "$serial" logcat -d -t 2000 > "$out/logcat.txt" 2>&1 || true
        "$adb" -s "$serial" shell dumpsys activity lastanr > "$out/last-anr.txt" 2>&1 || true
        "$adb" -s "$serial" shell dumpsys meminfo > "$out/memory.txt" 2>&1 || true
        # exec-out can return success with a remote cat error written to stdout.
        if ! "$adb" -s "$serial" exec-out run-as md.esemnbun.app cat cache/native-ui-failure.png > "$out/failure.png" 2>/dev/null ||
            [[ "$(head -c 4 "$out/failure.png")" != $'\x89PNG' ]]; then
            "$adb" -s "$serial" exec-out screencap -p > "$out/failure.png" 2>/dev/null || true
        fi
    fi
    exit "$status"
}
trap capture_failure EXIT
"$adb" -s "$serial" install -r "$app"
"$adb" -s "$serial" install -r "$tests"
"$adb" -s "$serial" shell run-as md.esemnbun.app rm -f cache/native-ui-failure.png
"$adb" -s "$serial" shell am instrument -w -r -e suite journeys \
    md.esemnbun.app.test/md.moldsign.app.FileProtectionInstrumentation | tee "$out/journeys.log"
# am instrument can exit successfully even when Instrumentation reports failure.
python3 - "$out/journeys.log" <<'PY'
import pathlib, sys
s=pathlib.Path(sys.argv[1]).read_text()
assert 'INSTRUMENTATION_CODE: -1' in s and 'FAIL:' not in s, s
assert s.count(':pass') == 34, 'Missing scenario completions: '+s
PY

# Separate instrumentation launches prove persisted files survive process death.
for phase in storage prepare verify saved-identities browser-authentication edge-to-edge identity-portrait identity-scan identity-rotation; do
    expected='PASS:'
    case "$phase" in
        storage) args=(-e suite protection) ;;
        saved-identities|browser-authentication|edge-to-edge|identity-portrait|identity-scan|identity-rotation)
            args=(-e suite "$phase")
            expected="PASS: $phase" ;;
        *) args=(-e phase "$phase") ;;
    esac
    "$adb" -s "$serial" shell am instrument -w -r "${args[@]}" \
        md.esemnbun.app.test/md.moldsign.app.FileProtectionInstrumentation | tee "$out/protection-$phase.log"
    python3 - "$out/protection-$phase.log" "$expected" <<'PYTHON'
import pathlib, re, sys
s = pathlib.Path(sys.argv[1]).read_text()
assert re.search(r'^INSTRUMENTATION_CODE: -1\s*$', s, re.M), s
assert ('INSTRUMENTATION_RESULT: result=' + sys.argv[2]) in s and 'FAIL:' not in s, s
PYTHON
done
