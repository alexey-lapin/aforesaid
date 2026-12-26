#!/bin/bash
# Records fake calls with the built app and checks the results. Takes about a minute and needs both permissions.
# Uses its own folder, so real meetings are never touched. Build first: ./build.sh and probe/build.sh
set -uo pipefail
cd "$(dirname "$0")"
export AFORESAID_HOME="$(mktemp -d)"
a="build/aforesaid"
fake="probe/build/Aforesaid Fake Call.app"
failed=0
trap '$a agent stop >/dev/null 2>&1; rm -rf "$AFORESAID_HOME"' EXIT
echo '{"customApps":[{"id":"fake","name":"Fake","programs":["app.aforesaid.fakecall"],"signal":{"marker":{"_0":"call in progress"}},
  "grace":4,"automaticByDefault":true}]}' > "$AFORESAID_HOME/settings.json"

expect() { # name, wanted text, actual text
  if [[ "$3" == *"$2"* ]]; then echo "ok    $1"; else echo "FAIL  $1: wanted '$2', got '$3'"; failed=1; fi
}
count() { $a list --json | grep -c '"id"'; }
last() { echo "$AFORESAID_HOME/meetings/$(ls "$AFORESAID_HOME/meetings" | tail -1)"; }
gaps() { grep -c '"type":"gap"' "$(last)/timing.jsonl"; }
info() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$AFORESAID_HOME/agent.json" "$1"; }
send() { curl -s -X POST -H "Authorization: Bearer $(info token)" -d "$2" "http://127.0.0.1:$(info port)/v1/$1"; }
agent() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["pid"])' "$AFORESAID_HOME/agent.json"; }

$a agent start >/dev/null || exit 1
$a doctor || { echo "Allow both permissions, then run this again."; exit 1; }

open -n "$fake" --args 2 6 2; sleep 14
expect "two calls in a row give two recordings" 2 "$(count)"
sleep 5
expect "recording ends with the call" "Waiting" "$($a status)"
expect "both sides were heard" "From the others: yes" "$($a show latest)"
expect "no gaps in an ordinary call" 0 "$(gaps)"

$a auto off >/dev/null; open -n "$fake" --args 1 9 0; sleep 3
expect "nothing is recorded when automatic is off" "In a call: Fake" "$($a status)"
$a auto on >/dev/null; sleep 2
expect "turning it on records the running call" "Recording" "$($a status)"
$a pause >/dev/null; sleep 1; $a resume >/dev/null; sleep 1; $a stop >/dev/null
expect "a pause is one gap per track" 2 "$(gaps)"
sleep 2
expect "a call stopped by hand stays stopped" "Waiting" "$($a status)"
sleep 6

$a apps off fake >/dev/null; open -n "$fake" --args 1 3 0; sleep 2
expect "an app that is off is not recorded" "In a call: Fake" "$($a status)"
$a apps on fake >/dev/null; $a auto suspend >/dev/null; sleep 6
expect "suspending keeps the switch on" "on for" "$($a status)"
$a auto on >/dev/null

$a start >/dev/null; sleep 1
expect "a delete meant for another recording is refused" "was not changed" "$(send discard '{"id":"2020-01-01_000000_old"}')"
expect "and the current recording goes on" "Recording 2" "$($a status)"
$a discard --yes >/dev/null
expect "discard leaves nothing" 3 "$(count)"

$a start >/dev/null; sleep 2; $a agent stop >/dev/null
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
$a start >/dev/null; sleep 2; kill -9 "$(agent)"; $a agent start >/dev/null
expect "a crash is noticed" "stopped unexpectedly" "$($a show latest)"
expect "audio from before a crash can be read" "duration" "$(afinfo "$(last)/mic-01.caf" 2>&1)"
[[ $failed == 0 ]] && echo PASS || echo FAIL
exit $failed
