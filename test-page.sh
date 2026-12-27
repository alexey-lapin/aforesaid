#!/bin/bash
# Opens the page of the built app in a real browser and plays a recording. Takes seconds, records nothing, needs no permission.
# Uses its own folder, so real recordings are never touched. Build first: ./build.sh
set -uo pipefail
cd "$(dirname "$0")"
export AFORESAID_HOME="$(mktemp -d)"
a="build/aforesaid"
trap '$a quit >/dev/null 2>&1; rm -rf "$AFORESAID_HOME"' EXIT
python3 -I - "$AFORESAID_HOME" <<'P'
import json, math, os, struct, subprocess, sys, wave
home = sys.argv[1]; id = "2026-01-02_100000_test"; f = f"{home}/recordings/{id}"
os.makedirs(f"{f}/transcripts")
json.dump({"automatic": False}, open(f"{home}/settings.json", "w"))
with open(f"{f}/timing.jsonl", "w") as log:
    for track, tone in (("mic", 330), ("remote", 440)):
        with wave.open(f"{home}/t.wav", "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
            w.writeframes(b"".join(struct.pack("<h", int(3000 * math.sin(2 * math.pi * tone * i / 48000))) for i in range(48000 * 20)))
        subprocess.run(["afconvert", "-f", "caff", "-d", "LEF32", f"{home}/t.wav", f"{f}/{track}-01.caf"], check=True)
        print(json.dumps({"type": "file", "track": track, "file": f"{track}-01.caf"}), file=log)
        print(json.dumps({"type": "anchor", "file": f"{track}-01.caf", "frame": 0, "at": 0}), file=log)
    print(json.dumps({"type": "end", "at": 20}), file=log)
json.dump({"version": 1, "id": id, "title": "Test call", "app": "teams", "startedAt": "2026-01-02T09:00:00Z", "endedAt": "2026-01-02T09:00:20Z",
  "timeZone": "Europe/Berlin", "state": "recorded", "startedBy": "test", "heardMic": True, "heardRemote": True, "warnings": [],
  "transcript": {"state": "done", "revision": 1}}, open(f"{f}/recording.json", "w"))
line = lambda i, track, who, start, text: {"id": i, "track": track, "speaker": who, "start": start, "end": start + 5, "language": "en", "text": text}
json.dump({"version": 1, "recording": id, "revision": 1, "job": "test", "models": "test", "createdAt": "2026-01-02T09:01:00Z", "duration": 20,
  "partial": False, "warnings": [], "lines": [line(1, "mic", "you", 2, "The first sentence."), line(2, "remote", "s1", 12, "The second sentence.")]},
  open(f"{f}/transcripts/1.json", "w"))
P
$a launch >/dev/null || exit 1
page="$($a web --print)" || exit 1
cd web && AFORESAID_PAGE="$page" npx playwright test --project real --reporter=line && echo PASS
