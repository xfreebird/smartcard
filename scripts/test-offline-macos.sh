#!/bin/bash
# Runs the unit tests of the Swift core and of the Apple package with every connection that leaves this
# computer refused. A test that reaches the internet (the public timestamp server, for one) fails here,
# instead of on a runner that has no route to it. The opt-in live tests (MSIGN_NETWORK_TESTS=1) are not
# meant for this run.
#
# macOS only: the refusal is a sandbox profile (sandbox-exec). Usage: scripts/test-offline-macos.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/offline.sb" <<'PROFILE'
(version 1)
(allow default)
(deny network-outbound (remote ip "*:*"))
(allow network-outbound (remote ip "localhost:*"))
PROFILE

# The profile must refuse at once (curl: 7). An address nothing answers would time out (28) without it.
refused=0
sandbox-exec -f "$work/offline.sb" /usr/bin/curl -s -m 5 -o /dev/null http://192.0.2.1/ || refused=$?
if [ "$refused" != 7 ]; then
    echo "error: the sandbox profile does not refuse outside connections (curl: $refused)" >&2
    exit 1
fi

status=0
for package in swift/MoldSignKit apple; do
    cd "$root/$package"
    swift build --build-tests >"$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
    products="$(swift build --build-tests --show-bin-path)"
    for bundle in "$products"/*.xctest; do
        name="$(basename "$bundle" .xctest)"
        if sandbox-exec -f "$work/offline.sb" xcrun xctest "$bundle" >"$work/$name.log" 2>&1; then
            echo "$name: $(grep -E 'Executed [0-9]+ tests' "$work/$name.log" | tail -1 | sed -E 's/^[[:space:]]*//')"
        else
            status=1
            echo "$name: FAILED without the internet"
            grep -E 'error: ' "$work/$name.log" | tail -20 || true
            # A run that ended without its last line died in a test: name the one that was running.
            grep -qE "Test Suite '(All tests|Selected tests)' (passed|failed)" "$work/$name.log" ||
                echo "the process ended during: $(grep -E "Test Case .* started" "$work/$name.log" | tail -1)"
        fi
    done
done
exit $status
