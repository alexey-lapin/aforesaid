#!/bin/bash
# Records fake calls with the built app and checks the results. Takes about a minute and needs both permissions.
# Uses its own folder, so real recordings are never touched. Build first: ./build.sh and probe/build.sh
set -uo pipefail
cd "$(dirname "$0")"
export AFORESAID_HOME="$(mktemp -d)"
a="build/aforesaid"
fake="probe/build/Aforesaid Fake Call.app"
failed=0
trap '$a quit >/dev/null 2>&1; rm -rf "$AFORESAID_HOME"' EXIT
# Only the fake app, so that a real call during the test is not recorded a second time.
echo '{"automatic":true,"appAutomatic":{"teams":false},"customApps":[{"id":"fake","name":"Fake","programs":["app.aforesaid.fakecall"],"signal":{"marker":{"_0":"call in progress"}},
  "grace":4,"automaticByDefault":true}]}' > "$AFORESAID_HOME/settings.json"

expect() { # name, wanted text, actual text
  if [[ "$3" == *"$2"* ]]; then echo "ok    $1"; else echo "FAIL  $1: wanted '$2', got '$3'"; failed=1; fi
}
same() { if [[ "$3" == "$2" ]]; then echo "ok    $1"; else echo "FAIL  $1: wanted '$2', got '$3'"; failed=1; fi; }
seconds() { afinfo "$(last)/$1-01.caf" 2>/dev/null | awk '/estimated duration/ {print int($3)}'; }
count() { $a list --json | grep -c '"id"'; }
last() { echo "$AFORESAID_HOME/recordings/$(ls "$AFORESAID_HOME/recordings" | tail -1)"; }
gaps() { grep '"type":"gap"' "$(last)/timing.jsonl" | grep -o '"track":"[a-z]*"' | cut -d'"' -f4 | sort | xargs; }
info() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$AFORESAID_HOME/agent.json" "$1"; }
send() { curl -s -X POST -H "Authorization: Bearer $(info token)" -d "$2" "http://127.0.0.1:$(info port)/v1/$1"; }
agent() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["pid"])' "$AFORESAID_HOME/agent.json"; }

$a launch >/dev/null || exit 1
$a doctor || { echo "Allow both permissions, then run this again."; exit 1; }

open -n "$fake" --args 2 6 2; sleep 14
same "two calls in a row give two recordings" 2 "$(count)"
sleep 5
expect "recording ends with the call" "Waiting" "$($a status)"
expect "the others were heard" "From the others: yes" "$($a show latest)"
same "and both tracks are about equally long" yes "$([[ $(seconds mic) -ge 3 && $(($(seconds mic) - $(seconds remote))) -le 2 ]] && echo yes || echo "$(seconds mic) and $(seconds remote) s")"
same "no gaps in an ordinary call" "" "$(gaps)"

$a auto off >/dev/null; open -n "$fake" --args 1 9 0; sleep 3
expect "a call is noticed when automatic is off" "In a call: Fake" "$($a status)"
same "but not recorded" 2 "$(count)"
$a auto on >/dev/null; sleep 2
expect "turning it on records the running call" "Recording" "$($a status)"
$a pause >/dev/null; sleep 1; $a resume >/dev/null; sleep 1; $a stop >/dev/null
same "a pause is one gap per track" "mic remote" "$(gaps)"
sleep 2
expect "a call stopped by hand stays stopped" "Waiting" "$($a status)"
sleep 6

$a apps off fake >/dev/null; open -n "$fake" --args 1 9 0; sleep 2
expect "the call of an app that is off is noticed" "In a call: Fake" "$($a status)"
same "but not recorded" 3 "$(count)"
expect "starting by hand leaves it out" "Only your microphone" "$($a start 2>&1)"; $a discard --yes >/dev/null
expect "unless it is named" "microphone and Fake" "$($a start --app fake 2>&1)"; $a discard --yes >/dev/null
$a apps on fake >/dev/null; $a auto off --until-tomorrow >/dev/null; sleep 9
expect "off until tomorrow keeps the choice" "then on again for Fake" "$($a status)"
$a auto on >/dev/null

expect "a recording by hand names what it records" "microphone and Fake. Other" "$($a start)"; sleep 1
expect "the wrong recording is not stopped" "was not changed" "$($a stop --id 2020-01-01_000000_old 2>&1)"
expect "a delete meant for another recording is refused" "was not changed" "$(send discard '{"id":"2020-01-01_000000_old"}')"
expect "and the current recording goes on" "Recording 2" "$($a status)"
$a discard --yes >/dev/null
same "discard leaves nothing" 3 "$(count)"

$a start >/dev/null; sleep 2; $a quit >/dev/null
expect "quitting saves the recording" "Aforesaid was closed" "$($a show latest)"
$a start >/dev/null; sleep 1; id="$(basename "$(last)")"
# Quit follows 20 ms after stop, on its own connection, so that it never overtakes it but the file is still being closed.
python3 -I - "$AFORESAID_HOME/agent.json" "$id" <<'P'
import json, socket, sys, time
agent = json.load(open(sys.argv[1])); open_ = []
for path, body in (("stop", json.dumps({"id": sys.argv[2]})), ("quit", "")):
    c = socket.create_connection(("127.0.0.1", agent["port"]), 5); open_.append(c)
    c.sendall(f"POST /v1/{path} HTTP/1.1\r\nHost: 127.0.0.1:{agent['port']}\r\nAuthorization: Bearer {agent['token']}\r\nContent-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n{body}".encode())
    time.sleep(0.02)
for c in open_:
    try: c.recv(4096)
    except OSError: pass
P
sleep 1
expect "quitting waits for a recording being saved" "you stopped it" "$($a show latest)"
$a start >/dev/null; sleep 2; kill -TERM "$(agent)"; sleep 1
expect "a signal saves the recording" "Aforesaid was closed" "$($a show latest)"
$a start >/dev/null; sleep 2; kill -9 "$(agent)"; $a launch >/dev/null
expect "a crash is noticed" "stopped unexpectedly" "$($a show latest)"
same "audio from before a crash can be read" yes "$([[ $(seconds mic) -ge 1 ]] && ffmpeg -v error -i "$(last)/mic-01.caf" -f null - && echo yes)"
[[ $failed == 0 ]] && echo PASS || echo FAIL
exit $failed
