# /// script
# requires-python = ">=3.12"
# dependencies = ["num2words", "numpy", "whisper-normalizer"]
# ///
"""Scores results in ../data/speech/out/<engine>/<set>.jsonl. WER is word errors divided by words spoken."""
import json, re, sys, unicodedata
from pathlib import Path
import numpy as np
from num2words import num2words
from whisper_normalizer.english import EnglishTextNormalizer

ROOT = Path(__file__).resolve().parent.parent / "data" / "speech"
SETS = ["en-read", "en-meeting", "ru-read", "ru-podcast", "ru-devices", "mixed"]
english = EnglishTextNormalizer()
FILLERS = {"эээ", "ээ", "э", "эм", "ммм", "мм", "м", "ааа", "аа", "угу", "ага", "uh", "um", "hmm", "mm", "mhm", "mmhmm", "huh"}


def russian(text):
    text = unicodedata.normalize("NFC", text.lower()).replace("ё", "е")
    text = re.sub(r"(?<=\d)[\s\u00a0](?=\d{3}\b)", "", text).replace("%", " процентов ")
    text = re.sub(r"\d+", lambda m: " " + num2words(int(m[0]), lang="ru").replace("ё", "е") + " " if len(m[0]) < 13 else m[0], text)
    return re.sub(r"[^\w\s]|_", " ", text)


def words(text, name):
    if name.startswith("en"):
        text = re.sub(r"[^\w\s]", " ", english(text))
    elif name == "mixed":  # each run of Latin or Cyrillic text by its own rules
        parts = re.split(r"((?:[^\u0400-\u04ff]*[A-Za-z][^\u0400-\u04ff]*)+)", text)
        text = " ".join(re.sub(r"[^\w\s]", " ", english(p)) if re.search("[A-Za-z]", p) else russian(p) for p in parts)
    else:
        text = russian(text)
    return [w for w in text.split() if w not in FILLERS]


def align(ref, hyp):
    """Returns substitutions, deletions, insertions and, for each reference word, whether it was right."""
    d = np.zeros((len(ref) + 1, len(hyp) + 1), int)
    d[:, 0], d[0, :] = range(len(ref) + 1), range(len(hyp) + 1)
    for i, r in enumerate(ref, 1):
        for j, h in enumerate(hyp, 1):
            d[i, j] = min(d[i - 1, j - 1] + (r != h), d[i - 1, j] + 1, d[i, j - 1] + 1)
    i, j, s, dl, ins, right = len(ref), len(hyp), 0, 0, 0, [False] * len(ref)
    while i or j:
        if i and j and d[i, j] == d[i - 1, j - 1] + (ref[i - 1] != hyp[j - 1]):
            right[i - 1] = ref[i - 1] == hyp[j - 1]
            s += not right[i - 1]; i, j = i - 1, j - 1
        elif i and d[i, j] == d[i - 1, j] + 1:
            dl += 1; i -= 1
        else:
            ins += 1; j -= 1
    return s, dl, ins, right


def score(engine, name):
    path = ROOT / "out" / engine / f"{name}.jsonl"
    if not path.exists():
        return None
    refs = {r["id"]: r for r in map(json.loads, open(ROOT / f"{name}.jsonl", encoding="utf8"))}
    if sum(1 for _ in open(path, encoding="utf8")) != len(refs):
        print(f"SKIPPED {engine} {name}: incomplete", file=sys.stderr)
        return None
    rows, errors, lang = [], 0, {"en": [0, 0], "ru": [0, 0]}
    for hyp in map(json.loads, open(path, encoding="utf8")):
        ref = refs[hyp["id"]]
        errors += "error" in hyp
        r = words(ref["text"], name)
        s, d, i, right = align(r, words(hyp["text"], name))
        rows.append((s, d, i, len(r), ref["seconds"], hyp["compute"], bool(re.search(r"\d", ref["text"] + hyp["text"]))))
        for w, ok in zip(r, right):
            k = lang["en" if re.search("[a-z]", w) else "ru"]
            k[0] += not ok; k[1] += 1
    a = np.array(rows, float)
    rng = np.random.default_rng(0)
    boot = [b[:, :3].sum() / b[:, 3].sum() for b in (a[rng.integers(0, len(a), len(a))] for _ in range(1000))]
    plain = a[a[:, 6] == 0]
    return {"files": len(a), "wer": a[:, :3].sum() / a[:, 3].sum(), "low": np.quantile(boot, 0.025), "high": np.quantile(boot, 0.975),
            "sub": a[:, 0].sum() / a[:, 3].sum(), "del": a[:, 1].sum() / a[:, 3].sum(), "ins": a[:, 2].sum() / a[:, 3].sum(),
            "no_digits": plain[:, :3].sum() / max(plain[:, 3].sum(), 1), "speed": a[:, 4].sum() / a[:, 5].sum(), "failed": errors,
            **{f"missed_{k}": v[0] / v[1] for k, v in lang.items() if v[1] and name == "mixed"}}


if __name__ == "__main__":
    result = {}
    for folder in sorted((ROOT / "out").iterdir()):
        result[folder.name] = {n: r for n in SETS if (r := score(folder.name, n))}
    print("Word error rate in %, with 95% range\n\n| Model | " + " | ".join(SETS) + " |\n|---|" + "---|" * len(SETS))
    for e, sets in result.items():
        print(f"| {e} | " + " | ".join(f"{100*r['wer']:.1f} ({100*r['low']:.1f}-{100*r['high']:.1f})" if (r := sets.get(n)) else "-" for n in SETS) + " |")
    print("\n| Model | set | files | failed | wrong | missed | added | WER without digits | speed |\n|---|---|---|---|---|---|---|---|---|")
    for e, sets in result.items():
        for n, r in sets.items():
            extra = f" (missed en {100*r['missed_en']:.0f}, ru {100*r['missed_ru']:.0f})" if "missed_en" in r else ""
            print(f"| {e} | {n}{extra} | {r['files']} | {r['failed']} | {100*r['sub']:.1f} | {100*r['del']:.1f} | {100*r['ins']:.1f} | {100*r['no_digits']:.1f} | {r['speed']:.0f}x |")
    (ROOT / "scores.json").write_text(json.dumps(result, indent=1))
