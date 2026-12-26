# /// script
# requires-python = ">=3.12,<3.14"
# dependencies = ["mlx-whisper", "soundfile"]
# ///
"""Whisper large-v3-turbo as a reference point. Usage: whisper.py MANIFEST OUT MODELS_DIR [LIMIT]"""
import json, os, sys, time
os.environ["HF_HOME"] = sys.argv[3] + "/hf"
import mlx_whisper, soundfile as sf

items = [json.loads(l) for l in open(sys.argv[1], encoding="utf8")][: int(sys.argv[4]) if len(sys.argv) > 4 else None]
def run(path):
    audio, _ = sf.read(path, dtype="float32")
    return mlx_whisper.transcribe(audio, path_or_hf_repo="mlx-community/whisper-large-v3-turbo")["text"]
run(items[0]["path"])
spent = 0
with open(sys.argv[2], "w", encoding="utf8") as out:
    for item in items:
        t = time.perf_counter(); text = run(item["path"]); d = time.perf_counter() - t; spent += d
        out.write(json.dumps({"id": item["id"], "text": text.strip(), "compute": d, "partials": []}, ensure_ascii=False) + "\n")
print(f"whisper-turbo: {len(items)} files, {sum(i['seconds'] for i in items) / spent:.1f}x real time", file=sys.stderr)
