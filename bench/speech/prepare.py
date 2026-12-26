# /// script
# requires-python = ">=3.12"
# dependencies = ["pyarrow", "soundfile", "soxr", "numpy"]
# ///
"""Downloads public speech and writes 16 kHz mono WAV files plus one manifest per test set into ../data/speech."""
import csv, io, json, random, sys, tarfile, urllib.request
from pathlib import Path
import numpy as np, soundfile as sf, soxr, pyarrow.parquet as pq

ROOT = Path(__file__).resolve().parent.parent / "data" / "speech"
RAW, WAV = ROOT / "raw", ROOT / "wav"
HF = "https://huggingface.co/datasets"
FILES = {
    "fleurs-en.tsv": f"{HF}/google/fleurs/resolve/main/data/en_us/test.tsv",
    "fleurs-en.tar.gz": f"{HF}/google/fleurs/resolve/main/data/en_us/audio/test.tar.gz",
    "fleurs-ru.tsv": f"{HF}/google/fleurs/resolve/main/data/ru_ru/test.tsv",
    "fleurs-ru.tar.gz": f"{HF}/google/fleurs/resolve/main/data/ru_ru/audio/test.tar.gz",
    "ami.parquet": f"{HF}/edinburghcstr/ami/resolve/main/ihm/test-00000-of-00004.parquet",
    "sova.parquet": f"{HF}/bond005/sova_rudevices/resolve/main/data/test-00000-of-00002-e3baf0fee2116c5f.parquet",
    **{f"podlodka-{s}.parquet": f"{HF}/bond005/podlodka_speech/resolve/main/data/{s}-00000-of-00001.parquet"
       for s in ("train", "validation", "test")},
}


def fetch():
    RAW.mkdir(parents=True, exist_ok=True)
    for name, url in FILES.items():
        target = RAW / name
        if target.exists():
            continue
        part = target.with_suffix(target.suffix + ".part")
        with urllib.request.urlopen(url, timeout=60) as r, open(part, "wb") as f:
            while chunk := r.read(1 << 20):
                f.write(chunk)
        part.rename(target)
        print("downloaded", name, f"{target.stat().st_size / 1e6:.0f} MB", flush=True)


def load(data):
    audio, rate = sf.read(io.BytesIO(data), dtype="float32", always_2d=True)
    audio = audio.mean(axis=1)
    return soxr.resample(audio, rate, 16000) if rate != 16000 else audio


def write(name, items):
    """items: (id, audio, reference text, extra fields)"""
    folder = WAV / name
    folder.mkdir(parents=True, exist_ok=True)
    seconds = 0
    with open(ROOT / f"{name}.jsonl", "w", encoding="utf8") as out:
        for key, audio, text, extra in items:
            path = folder / f"{key}.wav"
            sf.write(path, audio, 16000, subtype="PCM_16")
            seconds += len(audio) / 16000
            out.write(json.dumps({"id": key, "path": str(path), "seconds": round(len(audio) / 16000, 2), "text": text, **extra},
                                 ensure_ascii=False) + "\n")
    print(f"{name}: {len(items)} files, {seconds / 60:.1f} min", flush=True)


def fleurs(lang, count):
    rows = {}
    with open(RAW / f"fleurs-{lang}.tsv", encoding="utf8") as f:
        for row in csv.reader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
            rows[row[1]] = (row[0], row[2])
    chosen, seen = [], set()
    for name in random.Random(1).sample(sorted(rows), len(rows)):
        if rows[name][0] not in seen:  # each sentence once
            seen.add(rows[name][0])
            chosen.append(name)
    chosen = set(chosen[:count])
    found = []
    with tarfile.open(RAW / f"fleurs-{lang}.tar.gz") as tar:
        for member in tar:
            name = Path(member.name).name
            if name in chosen:
                found.append((name[:-4], load(tar.extractfile(member).read()), rows[name][1], {}))
    return sorted(found, key=lambda x: x[0])


def mixed(en, ru, count=40):
    """Alternating English and Russian sentences: four per file, half starting with each language."""
    def level(a):
        return a * (0.05 / max(float(np.sqrt(np.mean(a * a))), 1e-6))
    out, pause = [], np.zeros(int(0.3 * 16000), dtype="float32")
    for i in range(count):
        e, r = en[2 * i:2 * i + 2], ru[2 * i:2 * i + 2]
        order = [("en", e[0]), ("ru", r[0]), ("en", e[1]), ("ru", r[1])]
        if i % 2:
            order = [("ru", r[0]), ("en", e[0]), ("ru", r[1]), ("en", e[1])]
        parts, segments, at = [], [], 0.0
        for lang, item in order:
            audio = level(item[1])
            segments.append({"lang": lang, "start": round(at, 2), "end": round(at + len(audio) / 16000, 2), "text": item[2]})
            parts += [audio, pause]
            at += (len(audio) + len(pause)) / 16000
        out.append((f"mix{i:02d}", np.clip(np.concatenate(parts), -1, 1), " ".join(s["text"] for s in segments), {"segments": segments}))
    return out


def rows(*names):
    for name in names:
        yield from pq.read_table(RAW / name).to_pylist()


if __name__ == "__main__":
    fetch()
    if "--fetch-only" in sys.argv:
        sys.exit()
    en, ru = fleurs("en", 150), fleurs("ru", 150)
    write("en-read", en)
    write("ru-read", ru)
    write("mixed", mixed(en, ru))
    write("ru-podcast", [(f"p{i:03d}", load(r["audio"]["bytes"]), r["transcription"], {})
                         for i, r in enumerate(rows("podlodka-train.parquet", "podlodka-validation.parquet", "podlodka-test.parquet"))])
    sova = [r for r in rows("sova.parquet")]
    text_key = "transcription" if "transcription" in sova[0] else "text"
    picked = random.Random(1).sample(sova, 1500)
    items = [(f"s{i:04d}", load(r["audio"]["bytes"]), r[text_key], {}) for i, r in enumerate(picked)]
    write("ru-devices", [x for x in items if len(x[1]) >= 3 * 16000][:250])
    ami = [r for r in rows("ami.parquet") if r["end_time"] - r["begin_time"] >= 3 and len(r["text"].split()) >= 5]
    write("en-meeting", [(r["audio_id"], load(r["audio"]["bytes"]), r["text"], {"speaker": r["speaker_id"]})
                         for r in random.Random(1).sample(ami, min(250, len(ami)))])
