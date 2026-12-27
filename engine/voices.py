"""Checks which people the app would recognise by voice from one meeting to another, with real speaker detection.

Sixteen AMI meetings of four groups, up to ten minutes each. Every voice is compared with the same people in the other meetings of all groups.
A stranger is the same voice with its own person taken out of the comparison, so these are not new people. Usage: python3 -I voices.py MODELS_DIR   (needs bench/data, ffmpeg and engine/build.sh)
"""
import json, math, os, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
data = os.path.join(here, "..", "bench", "data", "speakers")
FROM, LENGTH = 300, 600  # seconds
ENOUGH, MARGIN = 0.50, 0.05  # as in VoiceMatch
groups, meetings = ("EN2002", "ES2004", "IS1009", "TS3003"), "abcd"


def listen(name, models):
    """The voice of each person in one meeting."""
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["ffmpeg", "-v", "error", "-ss", str(FROM), "-t", str(LENGTH), "-i", f"{data}/{name}.wav", "-ac", "1", "-ar", "48000",
                        "-c:a", "pcm_s16le", f"{d}/remote-01.caf"], check=True)
        log = [{"type": "clock", "at": 0, "wall": time.time()}, {"type": "file", "track": "remote", "file": "remote-01.caf"},
               {"type": "anchor", "track": "remote", "file": "remote-01.caf", "frame": 0, "at": 0}, {"type": "end", "at": LENGTH}]
        with open(f"{d}/timing.jsonl", "w") as f: f.writelines(json.dumps(x) + "\n" for x in log)
        request = {"work": "transcribe", "models": "file://" + models, "folder": "file://" + d, "output": f"file://{d}/out.json",
                   "voices": f"file://{d}/voices.json", "recording": "check", "revision": 1, "job": "check",
                   "speech": {"others": "gigaam", "why": "chosen"}}
        p = subprocess.Popen([f"{here}/out/aforesaid-engine"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd="/", text=True)
        p.stdin.write(json.dumps(request) + "\n"); p.stdin.flush()
        last = json.loads(p.stdout.readlines()[-1]); p.wait()
        assert last.get("done"), last
        lines = json.load(open(f"{d}/out.json", encoding="utf8"))["lines"]
        voices = json.load(open(f"{d}/voices.json"))["voices"]
    truth, out = json.load(open(f"{data}/{name}.ref")), []
    for speaker in sorted({l["speaker"] for l in lines if l.get("speaker")}):
        time_with = {}
        for l in lines:
            if l.get("speaker") != speaker: continue
            for person, a, b in truth:
                both = min(b - FROM, l["end"]) - max(a - FROM, l["start"])
                if both > 0: time_with[person] = time_with.get(person, 0) + both
        v = voices.get(speaker)
        out.append({"meeting": name, "speaker": speaker, "person": max(time_with, key=time_with.get),
                    "pure": max(time_with.values()) / sum(time_with.values()), "vector": v and v["vector"]})
    return out


def unit(v): n = math.hypot(*v); return [x / n for x in v]
def like(a, b): return sum(x * y for x, y in zip(a, b))
def mean(vs): return unit([sum(x) for x in zip(*vs)])


def main():
    models, started = os.path.abspath(sys.argv[1]), time.time()
    keep = sys.argv[2] if len(sys.argv) > 2 else None
    if keep and os.path.exists(keep): found = json.load(open(keep))
    else:
        found = [v for g in groups for m in meetings for v in listen(g + m, models)]
        if keep: json.dump(found, open(keep, "w"))
    voices = [{**v, "vector": unit(v["vector"])} for v in found if v["vector"]]
    print(f"{len(found)} speakers in {len(groups) * len(meetings)} meetings, {len(voices)} heard alone long enough, {time.time() - started:.0f} s")
    pure = sorted(v["pure"] for v in voices)
    print(f"{len({v['person'] for v in voices})} people; share of the main person in a speaker's lines: lowest {pure[0]:.2f}, middle {pure[len(pure) // 2]:.2f}; "
          f"people split into two speakers: {len(voices) - len({(v['meeting'], v['person']) for v in voices})}")
    for known in (1, 3):  # other recordings of each person
        for way in ("mean", "best"):
            right = wrong = silent = strangers = asked = 0
            same, other = [], []
            for q in voices:
                before = {}
                for v in voices:
                    if v["meeting"] != q["meeting"]: before.setdefault(v["person"], []).append(v["vector"])
                scores = {p: (like(q["vector"], mean(vs[:known])) if way == "mean" else max(like(q["vector"], v) for v in vs[:known])) for p, vs in before.items()}
                for p, s in scores.items(): (same if p == q["person"] else other).append(s)
                for stranger in (False, True):
                    order = sorted(((s, p) for p, s in scores.items() if not (stranger and p == q["person"])), reverse=True)
                    says = order[0][1] if order[0][0] >= ENOUGH and order[0][0] - order[1][0] >= MARGIN else None
                    if stranger: strangers += 1; asked += says is not None
                    elif says is None: silent += 1
                    elif says == q["person"]: right += 1
                    else: wrong += 1
            print(f"known from {known}, {way}: right {right}, wrong {wrong}, no suggestion {silent}; strangers given a name {asked} of {strangers}; "
                  f"same {min(same):.2f}..{max(same):.2f}, others up to {max(other):.2f}")


main()
