"""Measures live text: replays the public test clips as if their sound were just arriving and writes results for bench/speech/score.py.

Usage: python3 -I live.py MODELS_DIR SET [CLIPS] [--track mic]   (needs bench/data, ffmpeg and engine/build.sh)
The clips are joined into one recording with two seconds between them, which is how a call sounds to the engine.
"""
import json, os, resource, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
speech = os.path.join(here, "..", "bench", "data", "speech")
models, name = os.path.abspath(sys.argv[1]), sys.argv[2]
count = int(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3].isdigit() else 10 ** 6
track = sys.argv[sys.argv.index("--track") + 1] if "--track" in sys.argv else "remote"
clips = [json.loads(l) for l in open(f"{speech}/{name}.jsonl", encoding="utf8")][:count]
with tempfile.TemporaryDirectory() as d:
    log, at, places = [{"type": "clock", "at": 0, "wall": time.time()}], 1.0, []
    for n, c in enumerate(clips, 1):
        f = f"{track}-{n:02}.caf"
        subprocess.run(["ffmpeg", "-v", "error", "-i", c["path"], "-ac", "1", "-ar", "48000", "-c:a", "pcm_s16le", f"{d}/{f}"], check=True)
        log += [{"type": "file", "track": track, "file": f}, {"type": "anchor", "track": track, "file": f, "frame": 0, "at": at}]
        places.append((at, at + c["seconds"])); at += c["seconds"] + 2
    log.append({"type": "end", "at": at})
    with open(f"{d}/timing.jsonl", "w") as f: f.writelines(json.dumps(x) + "\n" for x in log)
    t = time.time()
    p = subprocess.Popen([f"{here}/out/aforesaid-engine"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd="/", text=True)
    p.stdin.write(json.dumps({"work": "live", "models": "file://" + models, "folder": "file://" + d, "replay": True}) + "\n"); p.stdin.flush()
    texts, changes, last = {}, 0, None
    for line in p.stdout:
        last = json.loads(line)
        if s := last.get("live"):
            changes += 1
            texts[s["id"]] = s
    p.wait()
spent = time.time() - t
assert last and last.get("done"), last
assert all(s["state"] == "done" or not s["lines"] for s in texts.values()), "something was never finished"
out = f"{speech}/out/app-live"
os.makedirs(out, exist_ok=True)
lines = sorted((l for s in texts.values() for l in s["lines"]), key=lambda l: l["start"])
with open(f"{out}/{name}.jsonl", "w", encoding="utf8") as f:
    for c, (a, b) in zip(clips, places):
        f.write(json.dumps({"id": c["id"], "text": " ".join(l["text"] for l in lines if a - 1 <= (l["start"] + l["end"]) / 2 < b + 1)}, ensure_ascii=False) + "\n")
memory = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1e9
print(f"{name}: {len(clips)} clips, {at:.0f} s of sound in {spent:.0f} s ({at / spent:.0f} times real time), {memory:.1f} GB, {len(texts)} pieces, "
      f"{changes} messages, speakers {sorted({l.get('speaker') or '-' for l in lines})}")
