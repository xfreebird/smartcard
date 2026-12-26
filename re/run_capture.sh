#!/bin/bash
# MoldSign APDU capture runner
#
# Prereq: QUIT both "MoldSign Desktop" and "MoldSign Server" first
# (they must not be running; the instrumented server binds the same ports).
#
# Run:  bash re/run_capture.sh
# Server runs in the foreground; Ctrl-C stops it.
# Then relaunch the original "MoldSign Server.app" as usual.
#
# USE_CLEARTEXT_LOG is deliberately not set: with it the vendor driver writes every PIN it sends in clear text
# into its own log. A new trace holds the commands as the card saw them (PINs encrypted by secure messaging); it
# is private all the same, so it goes to the git-ignored .local/captures/, never over the tracked apdu_capture.log.

set -e
RE="$(cd "$(dirname "$0")" && pwd)"
for needed in "$RE/pcsc_trace.dylib" "$RE/jre_trace/Contents/Home/bin/java"; do
  [ -e "$needed" ] || { echo "Missing $needed (docs/08-re-inventory.md says how to build it)" >&2; exit 1; }
done
cd "/Applications/STISC/MoldSign"
export DYLD_LIBRARY_PATH="/Applications/STISC/MoldSign/native_lib"
export DYLD_INSERT_LIBRARIES="$RE/pcsc_trace.dylib"
mkdir -p "$RE/../.local/captures"
export PCSC_TRACE_FILE="${PCSC_TRACE_FILE:-$RE/../.local/captures/apdu_capture-$(date +%Y%m%d-%H%M%S).log}"
echo "APDU trace -> $PCSC_TRACE_FILE"
exec "$RE/jre_trace/Contents/Home/bin/java" \
  -DMoldSign.TempDir=./log \
  -DMoldSign.DataDir=./MoldSignData \
  -Xdock:icon="./MoldSign Server.app/Contents/Resources/app.icns" \
  -Xdock:name="MoldSign Server" \
  -jar ./lib/ClientCardServer-2.0.jar
