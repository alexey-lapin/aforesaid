#!/bin/bash
# Opens the page of the built app in a real browser and plays a recording. Takes seconds, records nothing, needs no permission.
# Uses its own folder, so real recordings are never touched. Build first: scripts/build.sh
set -uo pipefail
cd "$(dirname "$0")/.." && source scripts/test-app.sh || exit 1
settings '{"keeping":{"originals":7,"merged":30}}' || exit 1
python3 -I - "$AFORESAID_HOME" <<'P'
import datetime, json, math, os, shutil, struct, subprocess, sys, wave
now = datetime.datetime.now(datetime.timezone.utc)
at = lambda seconds, days=0: (now - datetime.timedelta(days=days, hours=1, seconds=-seconds)).strftime("%Y-%m-%dT%H:%M:%SZ")
home = sys.argv[1]; id = "2026-01-02_100000_test"; f = f"{home}/recordings/{id}"
os.makedirs(f"{f}/transcripts")
with open(f"{f}/timing.jsonl", "w") as log:
    for track, tone in (("mic", 330), ("remote", 440)):
        with wave.open(f"{home}/t.wav", "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
            w.writeframes(b"".join(struct.pack("<h", int(3000 * math.sin(2 * math.pi * tone * i / 48000))) for i in range(48000 * 20)))
        subprocess.run(["afconvert", "-f", "caff", "-d", "LEF32", f"{home}/t.wav", f"{f}/{track}-01.caf"], check=True)
        print(json.dumps({"type": "file", "track": track, "file": f"{track}-01.caf"}), file=log)
        print(json.dumps({"type": "anchor", "file": f"{track}-01.caf", "frame": 0, "at": 0}), file=log)
    print(json.dumps({"type": "end", "at": 20}), file=log)
with open(f"{f}/recording.json", "w") as file: json.dump({"id": id, "title": "Test call", "app": "teams", "startedAt": at(0), "endedAt": at(20),
  "timeZone": "Europe/Berlin", "state": "recorded", "startedBy": "test", "heardMic": True, "heardRemote": True, "warnings": [],
  "transcript": {"state": "done", "revision": 1}}, file)
line = lambda i, track, who, start, text: {"id": i, "track": track, "speaker": who, "start": start, "end": start + 5, "language": "en", "text": text}
with open(f"{f}/transcripts/1.json", "w") as file: json.dump({"recording": id, "revision": 1, "job": "test", "models": "test", "createdAt": at(60), "duration": 20,
  "partial": False, "warnings": [], "lines": [line(1, "mic", "you", 2, "The first sentence."), line(2, "remote", "s1", 12, "The second sentence.")]}, file)
os.makedirs(f"{f}/voices")
with open(f"{f}/voices/1.json", "w") as file: json.dump({"revision": 1, "model": "test", "voices": {"s1": {"vector": [1, 0.5], "start": 12, "end": 17}}}, file)
# The same recording 31 days ago: starting the app must not delete its sound at once.
old = f"{home}/recordings/old"; shutil.copytree(f, old)
for name in ("recording.json", "transcripts/1.json"):
    with open(f"{old}/{name}") as file: data = json.load(file)
    data.update({"id": "old", "title": "Old call", "startedAt": at(0, 31), "endedAt": at(20, 31)} if name == "recording.json" else {"recording": "old"})
    with open(f"{old}/{name}", "w") as file: json.dump(data, file)
P
$a launch >/dev/null || exit 1
page="$($a web --print)" || exit 1
sleep 1
[[ "$(cd "$AFORESAID_HOME/recordings" && echo */*.caf old/transcripts/*)" == "2026-01-02_100000_test/mic-01.caf 2026-01-02_100000_test/remote-01.caf old/mic-01.caf old/remote-01.caf old/transcripts/1.json" ]] \
  || { echo "FAIL  sound was deleted right after starting"; exit 1; }
$a rename old "Another  title" >/dev/null && $a keep old --merged on >/dev/null && $a config --keep-originals 14 >/dev/null
[[ "$($a show old --json)" == *'"keepMerged" : true'*'"title" : "Another title"'* && "$($a config)" == *"keep-originals 14 days"*"keep-merged    30 days"* ]] \
  || { echo "FAIL  the commands for title and sound"; $a show old; $a config; exit 1; }
$a keep old >/dev/null 2>&1 && { echo "FAIL  keep must say what"; exit 1; }
$a config --keep-merged 0 >/dev/null 2>&1 && { echo "FAIL  0 days must be refused"; exit 1; }
$a name old 1 "Tom" >/dev/null && [[ "$($a name latest)" == "1  perhaps Tom" ]] || { echo "FAIL  the voice suggests no name"; $a name latest; exit 1; }
$a name latest 1 "tom" >/dev/null && $a people rename Tom Thomas >/dev/null
[[ "$($a name old)" == "1  Thomas" && "$($a transcript latest)" == *"**Thomas**"* && "$($a people)" == *"Thomas  2 recordings" ]] \
  || { echo "FAIL  the commands for names"; $a name old; $a transcript latest; $a people; exit 1; }
$a name latest 1 --wrong >/dev/null && [[ "$($a name latest)" == "1  no name" && "$($a people)" == *"Thomas  1 recording" ]] \
  || { echo "FAIL  the wrong name stayed"; $a name latest; $a people; exit 1; }
$a people unname Thomas >/dev/null && [[ "$($a people)" == *"no name  1 recording" ]] || { echo "FAIL  unname"; $a people; exit 1; }
$a name old 1 "Tom" >/dev/null && [[ "$($a people)" == *"Tom  1 recording" ]] || { echo "FAIL  another person came"; $a people; exit 1; }
$a people forget Tom --yes >/dev/null && [[ "$($a people)" == "Nobody is named"* && "$($a transcript old)" == *"**Speaker 1**"* ]] \
  || { echo "FAIL  forget"; $a people; exit 1; }
[[ "$($a search sentences --person you)" == *"0:00:02  You: The first sentence."* && "$($a search second)" == *"old"* ]] \
  || { echo "FAIL  search"; $a search sentences; exit 1; }
$a config --translate Russian >/dev/null && [[ "$($a config)" == *"translate      ru"* && "$($a translate latest)" == *"off"* ]] \
  || { echo "FAIL  a setting is only for new recordings"; $a config; $a translate latest; exit 1; }
if [[ -z "${WITHOUT_TRANSLATION:-}" ]]; then  # macOS needs its languages for this, which GitHub's computers lack
$a translate latest ru >/dev/null
for _ in {1..40}; do [[ "$($a translate latest)" == "translate  ru" ]] && break; sleep 0.25; done
[[ "$($a transcript latest)" =~ \>\ .*[а-я] ]] || { echo "FAIL  translation (is Russian downloaded?)"; $a translate latest; $a transcript latest; exit 1; }
$a translate latest off >/dev/null && [[ ! "$($a transcript latest)" =~ [а-я] ]] || { echo "FAIL  translation stays"; exit 1; }
fi
$a summarize old >/dev/null 2>&1 && { echo "FAIL  nobody was chosen for summaries"; exit 1; }
$a config --summary-command 'grep -c "second sentence"; echo "**Test** [0:00:12]"' >/dev/null
[[ "$($a summarize old)" == $'1\n**Test** [0:00:12]' && "$($a summary old)" == *"[0:00:12]" ]] || { echo "FAIL  summary"; $a summarize old; exit 1; }
echo "By hand." | $a summarize old --input && [[ "$($a summary old)" == "By hand." ]] || { echo "FAIL  summary by hand"; $a summary old; exit 1; }
[[ -z "${WITH_CLAUDE:-}" ]] || { $a config --summary-command "claude -p --restricted --safe-mode --tools '' --strict-mcp-config --no-session-persistence --disable-slash-commands" >/dev/null; $a summarize latest || exit 1; }
$a name old 7 "Tom" >/dev/null 2>&1 && { echo "FAIL  there is no speaker 7"; exit 1; }
cd web && AFORESAID_PAGE="$page" npx playwright test --project real --reporter=line && echo PASS
