#!/bin/bash
# Starts the probe through LaunchServices, so macOS checks the probe's own permissions, and shows its output here.
# Ctrl-C stops the recording and writes the report.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="${PROBE_APP:-$here/build/Aforesaid Probe.app}"
[ -d "$app" ] || { echo "Not built yet. Run ./build.sh first."; exit 2; }
[ $# -gt 0 ] || { echo "Usage: ./probe.sh check | watch | record [--app BUNDLE_ID] [--seconds N] [--calls N]"; exit 2; }
out="$(mktemp -t aforesaid-probe)"
open -n -W --stdout "$out" --stderr "$out" "$app" --args "$@" &
opener=$!
tail -n +1 -f "$out" &
tailer=$!
stop() { pkill -INT -f "$app/Contents/MacOS/probe" || true; }
trap stop INT TERM
while kill -0 "$opener" 2>/dev/null; do wait "$opener"; done
sleep 0.3
kill "$tailer" 2>/dev/null
wait "$tailer" 2>/dev/null
grep -q '^DONE pass' "$out"; result=$?
rm -f "$out"
exit $result
