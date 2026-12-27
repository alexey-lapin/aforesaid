#!/bin/bash
# Checks the transcript queue in the built app with a made-up recording. Needs no permissions.
# Usage: test-transcripts.sh MODELS_DIR [FOLDER_WITH_THE_COMMAND]   (needs bench/data, see engine/check.py)
set -uo pipefail
cd "$(dirname "$0")/.." && source scripts/test-app.sh || exit 1
models="$(cd "$1" && pwd)"; a="$(cd "${2:-build}" && pwd)/aforesaid"
failed=0
expect() { if [[ "$3" == *"$2"* ]]; then echo "ok    $1"; else echo "FAIL  $1: wanted '$2', got '$3'"; failed=1; fi; }
state() { python3 -I -c 'import json,sys; t=json.load(open(sys.argv[1])).get("transcript",{}); print(t.get("state"), t.get("revision"), t.get("problem"))' "$AFORESAID_HOME/recordings/$1/recording.json"; }
until_is() { for _ in $(seq 150); do [[ "$(state "$1")" == "$2"* ]] && return; sleep 0.2; done; echo "FAIL  waited too long for $1 to be $2, it is $(state "$1")"; failed=1; }
info() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$AFORESAID_HOME/agent.json" "$1"; }
agent() { info pid; }
engine() { pgrep -P "${1:-$(agent)}" aforesaid; }
mkdir -p "$AFORESAID_HOME/recordings"; settings || exit 1

recording() { # id
  mkdir "$AFORESAID_HOME/recordings/$1"; cp -c "$AFORESAID_HOME/fixture/"* "$AFORESAID_HOME/recordings/$1/"
  echo "{\"id\":\"$1\",\"title\":\"Fake call\",\"app\":\"fake\",\"startedAt\":\"2026-12-26T15:00:00Z\",\"endedAt\":\"2026-12-26T15:05:10Z\",
    \"timeZone\":\"Europe/London\",\"state\":\"recorded\",\"startedBy\":\"you\",\"heardMic\":true,\"heardRemote\":true,\"warnings\":[]}" > "$AFORESAID_HOME/recordings/$1/recording.json"
}
mkdir "$AFORESAID_HOME/fixture"; python3 -I engine/check.py "$models" --fixture "$AFORESAID_HOME/fixture"
recording a; recording b
$a launch >/dev/null || exit 1
$a transcribe a >/dev/null
expect "without models it waits and says so" "aforesaid models download" "$($a status)"
expect "and stays in the queue" "queued" "$(state a)"
$a quit >/dev/null; ln -s "$models" "$AFORESAID_HOME/models"; $a launch >/dev/null
until_is a done
expect "a queued recording is transcribed after a restart" "done 1" "$(state a)"
expect "the transcript can be read" "**You**" "$($a transcript a)"
expect "with speakers" "**Speaker 2**" "$($a transcript a)"

$a transcribe a >/dev/null; until_is a running; $a transcribe b >/dev/null
expect "one at a time" "one" "$([[ $(engine | wc -l) -eq 1 ]] && echo one || echo "$(engine)")"
expect "the old transcript stays readable" "**You**" "$($a transcript a)"
kill -9 "$(engine)" || failed=1; until_is a done
expect "a crash is tried again" "done 2" "$(state a)"
until_is b done; $a transcribe b >/dev/null; until_is b running; $a transcribe b --cancel >/dev/null
expect "cancelling works" "cancelled" "$(state b)"
expect "and ends the program" "gone" "$(engine || echo gone)"
$a transcribe b >/dev/null; until_is b running; $a transcribe b --cancel >/dev/null 2>&1 & sleep 0.1; $a quit >/dev/null; wait $!; sleep 0.5
$a launch >/dev/null; sleep 1
expect "cancelling wins over quitting" "cancelled" "$(state b)"
$a transcribe b >/dev/null; until_is b running; e="$(engine)"; $a quit >/dev/null; sleep 0.5
expect "quitting leaves nothing running" "gone" "$([[ -n "$e" ]] && ! kill -0 "$e" 2>/dev/null && echo gone)"
$a launch >/dev/null; until_is b running; $a delete b --yes >/dev/null
expect "a recording can be deleted while it is transcribed" "There is no recording" "$($a show b 2>&1)"

$a transcribe a >/dev/null; until_is a running
if out="$($a start 2>&1)"; then
  sleep 1
  expect "a recording goes first" "queued" "$(state a)"
  $a transcribe a --cancel >/dev/null; sleep 1
  expect "a cancelled transcript stays cancelled" "cancelled" "$(state a)"
  $a transcribe a >/dev/null; sleep 1
  expect "nothing is transcribed during a recording" "queued" "$(state a)"
  $a discard --yes >/dev/null; until_is a done
  expect "and the transcript is made afterwards" "done" "$(state a)"
elif [[ "$out" == *"microphone"* || "$out" == *"macOS is asking"* ]]; then echo "skip  a recording goes first: $out"; until_is a done
else echo "FAIL  a recording could not start: $out"; failed=1; until_is a done; fi

if [[ -d "$models/parakeet-ultra-coreml" ]]; then
  $a transcribe a --speech parakeet >/dev/null; until_is a done
  expect "the others can be written by Parakeet" "parakeet-ultra" "$($a transcript a --json)"
  expect "with speakers too" "**Speaker 2**" "$($a transcript a)"
else echo "skip  Parakeet is not in MODELS_DIR"; fi
expect "how the speakers sound is kept" "wespeaker" "$(cat "$AFORESAID_HOME"/recordings/a/voices/*.json)"
$a quit >/dev/null; m="$AFORESAID_HOME/recordings/a"; rm "$m/transcript.md"
python3 -I - "$m" <<'P'
import json, os, sys
m = sys.argv[1]; recording = json.load(open(m + "/recording.json"))
last = max(int(f[:-5]) for f in os.listdir(m + "/transcripts") if f.endswith(".json"))
recording["transcript"] = {"state": "running", "job": json.load(open(f"{m}/transcripts/{last}.json"))["job"]}
json.dump(recording, open(m + "/recording.json", "w"))
P
$a launch >/dev/null
expect "quitting while saving loses nothing" "done" "$(state a) $(ls "$m/transcript.md")"
expect "and makes the readable copy again" "transcript.md" "$(ls "$m/transcript.md")"
$a quit >/dev/null; rm "$AFORESAID_HOME/models"; cp -cR "$models" "$AFORESAID_HOME/models"
printf x | dd of="$(ls -d "$AFORESAID_HOME"/models/nemotron*)/Nemotron3Diarizer_fast128.mlmodelc/weights/weight.bin" bs=1 seek=1000 conv=notrunc 2>/dev/null
$a launch >/dev/null; $a transcribe a >/dev/null; until_is a done
expect "a damaged speaker model is noticed and the text still made" "could not be told apart" "$($a transcript a)"
expect "names like latest are refused where they could go wrong" "exact recording ID" "$(curl -s -X POST -H "Authorization: Bearer $(info token)" "http://127.0.0.1:$(info port)/v1/recordings/latest/transcribe")"
if [[ "${DOWNLOAD:-}" == 1 ]]; then  # 200 MB
  expect "a damaged model is repaired" "Installed and checked" "$($a models download 2>/dev/null)"
  w="$(cd "$AFORESAID_HOME/models" && ls nemotron*/*.mlmodelc/weights/weight.bin)"
  expect "the file is the original again" "$(shasum -a 256 < "$models/$w")" "$(shasum -a 256 < "$AFORESAID_HOME/models/$w")"
  $a transcribe a >/dev/null; until_is a done
  expect "and works again" "**Speaker 2**" "$($a transcript a)"
fi
[[ $failed == 0 ]] && echo PASS || echo FAIL
exit $failed
