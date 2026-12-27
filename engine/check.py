"""Transcribes a made-up meeting built from the public test recordings and checks text, times and speakers.

The others are five minutes of an AMI meeting. The track changes its format halfway, and ten seconds are missing.
You are a few Russian podcast clips. Usage: python3 -I check.py MODELS_DIR [--live | --parakeet | --import]   (needs bench/data, ffmpeg and engine/build.sh)
"""
import fcntl, itertools, json, os, re, shutil, subprocess, sys, tempfile, time, zipfile
import xml.etree.ElementTree as ET
from collections import defaultdict

here = os.path.dirname(os.path.abspath(__file__))
data = os.path.join(here, "..", "bench", "data")
FROM, HOLE, BACK, END = 300, 150, 160, 310  # seconds in the source, and hole start, hole end, end in the meeting


def ref_words():
    out = []
    with zipfile.ZipFile(f"{data}/speakers/annotations.zip") as z:
        for name in z.namelist():
            m = re.search(r"ES2004a\.([A-D])\.words\.xml$", name)
            if m:
                for w in ET.fromstring(z.read(name)).iter("w"):
                    if w.get("starttime") and w.get("endtime") and not w.get("punc"):
                        a, b = float(w.get("starttime")) - FROM, float(w.get("endtime")) - FROM
                        if 0 <= a and b <= END and b > a:
                            out.append((a, b, re.sub(r"\W", "", (w.text or "").lower()), m[1]))
    return sorted(out)


def check_import(engine, models):
    """The files under other names in one folder, among others of the same size, as somebody could have downloaded them."""
    with tempfile.TemporaryDirectory() as home:
        os.makedirs(f"{home}/stick"); os.makedirs(f"{home}/models")
        n = 0
        for folder, _, names in os.walk(models):
            for name in names:
                if name.startswith("."): continue
                n += 1
                subprocess.run(["cp", "-c", f"{folder}/{name}", f"{home}/stick/{n}.bin"], check=True)
                size = os.path.getsize(f"{folder}/{name}")
                if size < 1e6: open(f"{home}/stick/0{n}.bin", "wb").write(b"x" * size)
        sets = ["gigaam", "speakers", "live-speakers", "voices"]
        request = {"work": "download", "models": f"file://{home}/models", "folder": f"file://{home}/stick", "sets": sets}
        def run():
            p = subprocess.Popen([engine], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            p.stdin.write(json.dumps(request) + "\n"); p.stdin.flush()  # stays open, or the engine ends
            return json.loads(p.stdout.readlines()[-1])
        ok = run().get("done") is True
        wrong = [f for f in (os.path.relpath(f"{d}/{x}", f"{home}/models") for d, _, xs in os.walk(f"{home}/models") for x in xs if not x.startswith("."))
                 if subprocess.run(["cmp", "-s", f"{home}/models/{f}", f"{models}/{f}"]).returncode]
        print("ok  " if ok and not wrong else "FAIL", "models are recognized in a folder under other names", wrong)
        big = next(p for f in os.listdir(f"{home}/stick") if os.path.getsize(p := f"{home}/stick/{f}") == 486273806)  # GigaAM
        with open(big, "r+b") as f: f.write(b"damaged")
        subprocess.run(["rm", "-r", f"{home}/models/gigaam"], check=True)
        error = run().get("error", "")
        print("ok  " if "damaged" in error else "FAIL", "a damaged one is refused:", error)
        sys.exit(0 if ok and not wrong and "damaged" in error else 1)


def main():
    models = os.path.abspath(sys.argv[1])
    if "--import" in sys.argv: check_import(f"{here}/out/aforesaid-engine", models)
    with tempfile.TemporaryDirectory() as d:
        def cut(src, at, length, rate, name):
            subprocess.run(["ffmpeg", "-v", "error", "-ss", str(at), "-t", str(length), "-i", src, "-ac", "1", "-ar", str(rate),
                            "-c:a", "pcm_s16le", f"{d}/{name}"], check=True)
        log = [{"type": "clock", "at": 0, "wall": time.time()}]

        def add(track, name, at):
            log.extend([{"type": "file", "track": track, "file": name}, {"type": "anchor", "track": track, "file": name, "frame": 0, "at": at}])
        ami = f"{data}/speakers/ES2004a.wav"
        cut(ami, FROM, HOLE, 48000, "remote-01.caf"); add("remote", "remote-01.caf", 0)
        cut(ami, FROM + BACK, END - BACK, 24000, "remote-02.caf"); add("remote", "remote-02.caf", BACK)
        mine, at = [], 20.0
        for n, line in enumerate(open(f"{data}/speech/ru-podcast.jsonl", encoding="utf8")):
            c = json.loads(line)
            if at + c["seconds"] > END - 5 or n == 8: break
            name = f"mic-{n + 1:02}.caf"
            cut(c["path"], 0, c["seconds"], 44100, name); add("mic", name, at)
            mine.append((at, at + c["seconds"], c["text"])); at += c["seconds"] + 12
        if "--live" not in sys.argv and "--fixture" not in sys.argv:  # a piece shorter than Parakeet accepts, after a pause
            cut(ami, FROM, 0.2, 48000, "remote-03.caf"); add("remote", "remote-03.caf", END + 10)
            log.append({"type": "end", "at": END + 10.2})
        else: log.append({"type": "end", "at": END})
        with open(f"{d}/timing.jsonl", "w") as f: f.writelines(json.dumps(x) + "\n" for x in log)

        if "--fixture" in sys.argv:  # only make the recording, for test-transcripts.sh
            out = sys.argv[sys.argv.index("--fixture") + 1]
            for f in os.listdir(d): shutil.copy(f"{d}/{f}", out)
            return
        live = "--live" in sys.argv  # the text during the call instead of the one after it
        request = {"work": "live" if live else "transcribe", "replay": live, "models": "file://" + models, "folder": "file://" + d, "output": f"file://{d}/out.json",
                   "recording": "check", "revision": 1, "job": "check", "speech": {"others": "parakeet" if "--parakeet" in sys.argv else "gigaam", "why": "chosen"}}
        if "--parakeet" in sys.argv:  # checking the optional model must not wait for live text, which holds the other lock
            with open(f"{models}/.lock", "a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                check = {"work": "download", "models": "file://" + models, "sets": ["parakeet"]}
                p = subprocess.Popen([f"{here}/out/aforesaid-engine"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd="/", text=True)
                p.stdin.write(json.dumps(check) + "\n"); p.stdin.flush()
                try: p.wait(30)
                except subprocess.TimeoutExpired: p.kill(); sys.exit("FAIL  the optional model waits for live text")
                assert p.returncode == 0, p.stdout.read()
        t = time.time()
        p = subprocess.Popen([f"{here}/out/aforesaid-engine"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd="/", text=True)
        p.stdin.write(json.dumps(request) + "\n"); p.stdin.flush()
        said = [json.loads(l) for l in p.stdout]
        last = json.dumps(said[-1])
        _, _, use = os.wait4(p.pid, 0)
        print(f"{last.strip()}  {time.time() - t:.1f} s, {use.ru_maxrss / 1e9:.1f} GB")
        if live:
            pieces = {m["live"]["id"]: m["live"] for m in said if "live" in m}.values()
            assert all(p["state"] == "done" or not p["lines"] for p in pieces), "something was never finished"
            out = {"lines": sorted((l for p in pieces for l in p["lines"]), key=lambda l: l["start"]), "warnings": [], "partial": False}
        else: out = json.load(open(f"{d}/out.json", encoding="utf8"))
    lines = out["lines"]
    print("warnings:", out["warnings"], " partial:", out["partial"])
    for l in lines[:14]: print(f"  {l['start']:7.2f} {l.get('speaker')} {l.get('flags') or ''} {l['text'][:110]}")

    norm = lambda s: re.sub(r"[^\w ]", "", s.lower().replace("ё", "е")).split()
    failed = []
    def expect(name, ok, detail):
        print(("ok    " if ok else "FAIL  ") + f"{name}: {detail}")
        if not ok: failed.append(name)
    remote, mic = [l for l in lines if l["track"] == "remote"], [l for l in lines if l["track"] == "mic"]
    inside = [l for l in remote if l["start"] > HOLE + 0.5 and l["end"] < BACK - 0.5]
    expect("no words in the hole", not inside, len(inside))
    placed = [l for l in mic if any(a - 0.3 <= l["start"] and l["end"] <= b + 0.3 for a, b, _ in mine)]
    expect("your lines are where you spoke", mic and len(placed) == len(mic), f"{len(placed)} of {len(mic)}")
    def wrong(want, got):  # words changed, missing or extra
        row = list(range(len(got) + 1))
        for i, x in enumerate(want, 1):
            diagonal, row[0] = row[0], i
            for k, y in enumerate(got, 1):
                diagonal, row[k] = row[k], min(row[k] + 1, row[k - 1] + 1, diagonal + (x != y))
        return row[-1]
    want = [w for m in mine for w in norm(m[2])]
    bad = wrong(want, [w for l in mic for w in norm(l["text"])])
    expect("your text", bad / len(want) < 0.15, f"{100 * bad / len(want):.1f} of 100 words wrong, missing or extra")

    ref = [w for w in ref_words() if w[1] < HOLE or w[0] > BACK]
    # Line starts against the same word in the reference, before and after the format change.
    for part, a, b in (("before", 0, HOLE), ("after", BACK, END)):
        off = []
        for l in remote:
            if a <= l["start"] < b and norm(l["text"]):
                near = [w[0] - l["start"] for w in ref if w[2] == norm(l["text"])[0] and abs(w[0] - l["start"]) < 1.5]
                if near: off.append(min(near, key=abs))
        off.sort()
        mid = off[len(off) // 2] if off else 9
        expect(f"times fit {part} the format change", abs(mid) < 0.2, f"middle difference {mid:+.2f} s over {len(off)} lines")
    # Every real person is matched with at most one found speaker. Words under a wrong or unknown speaker count twice:
    # missing for one, extra for the other. This is the usual "cpWER" measure.
    people = {p: [w[2] for w in ref if w[3] == p] for p in sorted({w[3] for w in ref})}
    found = defaultdict(list)
    for l in remote: found[l.get("speaker")] += norm(l["text"])
    names = [s for s in found if s] + [f"none{n}" for n in people]
    cost = {(p, s): wrong(people[p], found.get(s, [])) - len(found.get(s, [])) for p in people for s in names}
    best = min(itertools.permutations(names, len(people)), key=lambda order: sum(cost[p, s] for p, s in zip(people, order)))
    total = sum(map(len, people.values()))
    bad = sum(cost[p, s] for p, s in zip(people, best)) + sum(map(len, found.values()))
    text = wrong([w[2] for w in ref], [w for l in remote for w in norm(l["text"])])
    print(f"      the others' text, without speakers: {100 * text / total:.1f} of 100 words wrong, missing or extra")
    expect("the others' text under the right speaker", bad / total < 0.45, f"{100 * bad / total:.1f} of 100 wrong, {dict(zip(people, best))}")
    sys.exit(bool(failed))


main()
