#!/bin/bash
# Records a fake call that quietly plays real speech, and checks that its text arrives meanwhile: in the app, in the command and in
# a real browser. Takes about a minute, runs the speech models and needs both permissions.
# Usage: test-live.sh MODELS_DIR   (needs bench/data, ./build.sh and `probe/build.sh fake`)
set -uo pipefail
cd "$(dirname "$0")" && source ./test-app.sh || exit 1
models="$(cd "$1" && pwd)" || exit 1
speech="$PWD/bench/data/speech/wav/mixed/mix01.wav"
ln -s "$models" "$AFORESAID_HOME/models"
echo '{"automatic":true,"appAutomatic":{"teams":false},"keeping":{"originals":0,"merged":0},"customApps":[{"id":"fake","name":"Fake","programs":["app.aforesaid.fakecall"],
  "signal":{"marker":{"_0":"call in progress"}},"grace":4,"automaticByDefault":true}]}' > "$AFORESAID_HOME/settings.json"
$a launch >/dev/null || exit 1
page="$($a web --print)" || exit 1
open -n "probe/build/Aforesaid Fake Call.app" --args 1 42 0 "$speech"
for _ in $(seq 50); do $a status | grep -q Recording && break; sleep 0.2; done
(cd web && AFORESAID_PAGE="$page" AFORESAID_LIVE=1 npx playwright test live --project=real --reporter=line > "$AFORESAID_HOME/browser.log" 2>&1) & browser=$!
python3 -I - "$a" "$AFORESAID_HOME" <<'P'
import glob, json, statistics, subprocess, sys, time
tool, home = sys.argv[1:]
p = subprocess.Popen([tool, "tail", "--json"], stdout=subprocess.PIPE, text=True)
seen, engine = [], None
for line in p.stdout:
    seen.append((time.time(), json.loads(line)))
    used = subprocess.run("ps -axo time=,rss=,command= | grep '[H]elpers/aforesaid-engine'", shell=True, capture_output=True, text=True).stdout.split()
    if used: engine = used[:2]
p.wait()
folder, = glob.glob(f"{home}/recordings/*/")
start = json.loads(open(folder + "timing.jsonl").readline()) ; start = start["wall"] - start["at"]
parts = [(at, e["data"]) for at, e in seen if e["event"] == "segment" and e["data"]["track"] == "remote" and e["data"]["lines"]]
speaking = [at - start - d["end"] for at, d in parts if d["state"] == "speaking"]
done = [at - start - d["lines"][-1]["end"] for at, d in parts if d["state"] == "done"]
text = " ".join(l["text"] for _, d in parts if d["state"] == "done" for l in d["lines"])
print(f"      first text {parts[0][0] - start:.1f} s after the start; words {statistics.median(speaking):.1f} s behind (at most {max(speaking):.1f}); "
      f"finished sentences {statistics.median(done):.1f} s (at most {max(done):.1f}); processor time and memory {engine}")
print("     ", text[:300])
failed = False
def expect(name, ok):
    global failed
    print(("ok    " if ok else "FAIL  ") + name); failed |= not ok
low = text.lower()
expect("both languages are there", "песков пустыни" in low and "light pollution" in low)
expect("the others have a number", any(l.get("speaker") for _, d in parts if d["state"] == "done" for l in d["lines"]))
expect("words come while they are spoken", statistics.median(speaking) < 2)
expect("it ends with the recording", seen[-1][1]["event"] == "end")
time.sleep(1)
saved = [json.loads(l) for l in open(folder + "live.jsonl")]
# A sentence is saved when its words are fixed and again when its speaker is known. The later one counts.
last = {s["id"]: s for s in saved if s["track"] == "remote"}
shown = {d["id"]: d for _, d in parts if d["state"] == "done"}
expect("everything finished is saved, with its speakers", shown and {i: s["lines"] for i, s in last.items()} == {i: d["lines"] for i, d in shown.items()})
sys.exit(failed)
P
failed=$?
wait $browser && echo "ok    the browser showed it" || { echo "FAIL  the browser"; tail -30 "$AFORESAID_HOME/browser.log"; failed=1; }
for _ in $(seq 100); do $a show latest | grep -q 'Transcript: done\|Transcript: ready' && break; sleep 0.2; done
if [[ "$($a transcript latest)" == *"песков пустыни"* ]]; then echo "ok    the transcript follows"; else echo "FAIL  the transcript: $($a show latest)"; failed=1; fi
[[ $failed == 0 ]] && echo PASS || echo FAIL
exit $failed
