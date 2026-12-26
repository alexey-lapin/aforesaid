"""Evaluate known speaker labels at reference word midpoints, with a line vote."""
from bisect import bisect_right
from collections import Counter, defaultdict
from pathlib import Path
import json
import sys

from prepare import people, words
from score import reference, score

TOLERANCE = 0.15
HOLDOUT = set(Path(__file__).with_name("holdout.txt").read_text().split())

def token_data(name, duration):
    if name.startswith("mix"):
        return json.loads(Path(name + ".words").read_text())
    return [(p, a, min(b, duration)) for p, a, b in words(name) if a < duration]

def index(turns):
    by_speaker = defaultdict(list)
    for person, start, end in sorted(turns, key=lambda t: t[1]):
        spans = by_speaker[person]
        if spans and start <= spans[-1][1]:
            spans[-1] = (spans[-1][0], max(spans[-1][1], end))
        else:
            spans.append((start, end))
    return by_speaker

def active(spans, time):
    i = bisect_right(spans, (time, float("inf")))
    return i > 0 and time < spans[i-1][1]

def choose(predicted, start, end, tolerance):
    midpoint = (start + end) / 2
    candidates = []
    for speaker, spans in predicted.items():
        i = bisect_right(spans, (midpoint, float("inf")))
        for left, right in spans[max(0, i-1):i+1]:
            gap = max(0, left-midpoint, midpoint-right)
            if gap <= tolerance:
                coverage = max(0, min(end, right) - max(start, left))
                candidates.append((gap, -coverage, speaker))
    return min(candidates)[2] if candidates else None

def count(stats, key, expected, actual):
    stats[key, "total"] += 1
    if actual is None:
        stats[key, "missing"] += 1
    elif actual != expected:
        stats[key, "wrong"] += 1

def vote(stats, speaker, labels):
    votes = Counter(label for label in labels if label is not None)
    winner = votes.most_common(1)
    label = winner[0][0] if winner and winner[0][1] * 2 > len(labels) else None
    count(stats, "lines", speaker, label)

def evaluate(path, tolerance=TOLERANCE):
    name = path.stem
    result = json.loads(path.read_text())
    duration = result["seconds"]
    tokens = token_data(name, duration)
    ref = reference(name, False)
    if not name.startswith("mix"):
        ref = [(people[name][p.split(".")[-1]], a, b) for p, a, b in ref]
    hyp = [(t["speaker"], t["start"], t["end"]) for t in result["turns"]]
    mapping = score(ref, hyp, duration, mapping=True)
    truth, predicted = index(tokens), index(hyp)
    stats = Counter()
    lines = defaultdict(list)
    for p, a, b in sorted(tokens, key=lambda t: t[1]):
        overlap = any(q != p and active(spans, (a+b)/2) for q, spans in truth.items())
        speaker = choose(predicted, a, b, tolerance)
        # An unmatched emitted slot is a wrong name, not an absent label.
        label = mapping.get(speaker, "unmatched:" + speaker) if speaker is not None else None
        count(stats, "overlap" if overlap else "solo", p, label)
        count(stats, "words", p, label)
        if lines[p] and a - lines[p][-1][0] >= 1:
            vote(stats, p, [x[1] for x in lines[p]])
            lines[p].clear()
        lines[p].append((b, label))
    for p, line in lines.items():
        vote(stats, p, [x[1] for x in line])
    if name.startswith("mix"):
        # FLEURS has no word times. Keep the Russian turn proxy separate.
        for p, a, b in json.loads(Path(name + ".aligned").read_text()):
            if p == "RU":
                label = choose(predicted, a, b, tolerance)
                count(stats, "ru", p, mapping.get(label, label))
    return stats

def fields(stats, key):
    n = stats[key, "total"]
    if not n:
        return "—"
    wrong, missing = stats[key, "wrong"], stats[key, "missing"]
    return f"{n} / {wrong} / {missing} ({100*wrong/n:.2f}% / {100*missing/n:.2f}%)"

def report(model, name, stats):
    cells = [model, name] + [fields(stats, key) for key in ("solo", "overlap", "words", "lines")]
    print("| " + " | ".join(cells) + " |")

def main():
    print("| Model | File | Solo words | Overlap words | All words | Lines |")
    print("|---|---|---:|---:|---:|---:|")
    for model in (m for m in sys.argv[1:] if not m.startswith("--")):
        totals = defaultdict(Counter)
        for path in sorted(Path("results", model).glob("*.json")):
            name = path.stem
            if name.endswith("-clip"):
                continue
            group = "Mixes" if name.startswith("mix") else "Holdout" if name in HOLDOUT else "Original"
            stats = evaluate(path, 0.0 if "--exact" in sys.argv else TOLERANCE)
            totals[group].update(stats)
            report(model, name, stats)
        for group, stats in totals.items():
            report(model, group, stats)
        if "Holdout" in totals:
            report(model, "All AMI", totals["Original"] + totals["Holdout"])
        if totals["Mixes"]:
            print(f"\n{model} Russian speech spans (coarse proxy) {fields(totals['Mixes'], 'ru')}\n")

if __name__ == "__main__":
    main()
