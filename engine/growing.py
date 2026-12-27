"""Checks live text on files that grow while they are read, in real time, with the two things that once lost words:
the others' sound arrives five seconds late in the middle, and the last words arrive together with the end of the recording.

The microphone hears the others from the speakers, and these words must be marked as an echo from the start.
With --restart it hears nothing, both tracks stop at that place, the program is stopped, and a new one goes on before the late sound arrives.

Usage: python3 -I growing.py MODELS_DIR [--restart]   (needs bench/data, ffmpeg and engine/build.sh). Takes about a minute.
"""
import json, os, re, struct, subprocess, sys, tempfile, threading, time

here = os.path.dirname(os.path.abspath(__file__))
clip = json.loads(open(os.path.join(here, "..", "bench/data/speech/mixed.jsonl"), encoding="utf8").readline())
RATE, restart = 48000, "--restart" in sys.argv
raw = subprocess.run(["ffmpeg", "-v", "error", "-i", clip["path"], "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"], capture_output=True, check=True).stdout
length = len(raw) / 2 / RATE
samples = memoryview(raw).cast('h')
quiet = struct.pack(f"<{len(samples)}h", *(x // 4 for x in samples))
echo = bytes(int(0.03 * RATE) * 2) + quiet  # 30 ms later
header = b"caff\0\1\0\0" + b"desc" + struct.pack(">q", 32) + struct.pack(">d4sIIIII", RATE, b"lpcm", 2, 2, 1, 1, 16) + b"data" + struct.pack(">qI", -1, 0)
with tempfile.TemporaryDirectory() as d:
    log = open(f"{d}/timing.jsonl", "w", buffering=1)
    note = lambda **x: log.write(json.dumps(x) + "\n")
    files = {t: open(f"{d}/{t}-01.caf", "wb", buffering=0) for t in ("mic", "remote")}
    for t, f in files.items():
        f.write(header); note(type="file", track=t, file=f"{t}-01.caf"); note(type="anchor", file=f"{t}-01.caf", frame=0, at=0)
    said, readers = [], []
    def run(resume):
        p = subprocess.Popen([f"{here}/out/aforesaid-engine"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd="/", text=True)
        p.stdin.write(json.dumps({"work": "live", "models": "file://" + os.path.abspath(sys.argv[1]), "folder": "file://" + d, "from": resume}) + "\n"); p.stdin.flush()
        def read():
            for l in p.stdout:
                said.append(json.loads(l))
                part = said[-1].get("live")
                if part and part["track"] == "remote": assumed.append((part["end"], part["heard"], sent["remote"] / 2 / RATE))
        readers.append(threading.Thread(target=read)); readers[-1].start()
        return p
    assumed = []
    sent = {"mic": 0, "remote": 0}
    p, start, again = run({}), time.time(), False
    def send(track, until):
        to = min(int(until * RATE) * 2, len(raw))
        if to > sent[track]:
            files[track].write(raw[sent[track]:to] if track == "remote" else bytes(to - sent[track]) if restart else echo[sent[track]:to]); sent[track] = to
    while (at := time.time() - start) < length:
        if not (restart and 16 < at < 19): send("mic", at)
        if restart and not again and at > 18.5:
            again = True
            p.kill(); p.wait(); readers[0].join()
            fixed = {m["live"]["id"]: m["live"] for m in said if "live" in m}
            fixed = {i: x for i, x in fixed.items() if x["state"] != "speaking" and x["lines"]}
            resume = {}
            for x in fixed.values(): resume[x["track"]] = max(resume.get(x["track"], 0), x["heard"])
            said[:] = [{"live": {**x, "state": "done"}} for x in fixed.values()]
            print("goes on from", resume)
            p = run(resume)
        if not 15 < at < 20 and at < length - 1.5: send("remote", at)
        time.sleep(0.1)
    send("mic", length); send("remote", length); note(type="end", at=length)
    p.wait(); readers[-1].join()
assert said[-1].get("done"), said[-1]
pieces = {m["live"]["id"]: m["live"] for m in said if "live" in m}.values()
lines = sorted((l for s in pieces for l in s["lines"] if l["track"] == "remote"), key=lambda l: l["start"])
norm = lambda s: re.sub(r"[^\w ]", "", s.lower().replace("ё", "е")).split()
got = " ".join(l["text"] for l in lines)
whole = subprocess.run([sys.executable, "-I", f"{here}/live.py", sys.argv[1], "mixed", "1"], capture_output=True, text=True, check=True)
want = norm(json.loads(open(os.path.join(here, "..", "bench/data/speech/out/app-live/mixed.jsonl"), encoding="utf8").readline())["text"])
print(got)
have, missing, at = norm(got), [], 0
for w in want:  # in order, a few differences allowed because sentences are divided elsewhere
    if w in have[at:at + 12]: at = have.index(w, at) + 1
    else: missing.append(w)
# never more than has been written; the restart is only a test if silence was assumed somewhere
wrong = [a for a in assumed if a[1] > a[2] + 0.01]
if restart and not any(end > heard + 0.3 for end, heard, _ in assumed): wrong.append("no silence was assumed")
print("wrong places to go on:", wrong)
# where the others' sound is late, nobody can tell yet that it is an echo
heard = [l for m in said if m.get("live", {}).get("track") == "mic" for l in m["live"]["lines"] if len(l["text"].split()) > 3 and not 12 < l["start"] < 22]
own = [l["text"] for l in heard if "echo" not in l.get("flags", [])]
print(f"echo shown as your words: {len(own)} of {len(heard)} times", own[:3])
if not restart and (not heard or len(own) > len(heard) * 0.1): wrong.append("echo")
late = [l for l in lines if 14 < l["start"] < 21]
unfinished = [s for s in pieces if s["lines"] and s["state"] != "done"]
print(f"missing {len(missing)} of {len(want)}: {missing}; {len(late)} lines in the late part; ends at {lines[-1]['end']:.1f} of {length:.1f} s; {len(unfinished)} unfinished; extra words {len(have) - len(want)}")
sys.exit("FAIL" if wrong or len(missing) > 4 or not late or unfinished or lines[-1]["end"] < length - 1.5 or len(have) - len(want) > 4 else print("PASS"))
