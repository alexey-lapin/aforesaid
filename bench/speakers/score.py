"""Exact interval DER, no collar. A speaker can be active alongside others."""
from collections import Counter, defaultdict
from functools import cache
from itertools import groupby
from pathlib import Path
import json
import math
import sys

def score(ref, hyp, duration, mapping=False):
    changes = [(0., 0, "", 0), (duration, 0, "", 0)]
    for side, turns in enumerate((ref, hyp)):
        for who, start, end in turns:
            start, end = max(0., start), min(duration, end)
            if start < end:
                changes.extend([(start, side, who, 1), (end, side, who, -1)])
    active = [Counter(), Counter()]
    names = [set(), set()]
    overlap = Counter()
    total = missed = false = confused = prev = 0.
    for t, group in groupby(sorted(changes), key=lambda event: event[0]):
        delta = t - prev
        a, b = (list((+c).keys()) for c in active)
        total += len(a) * delta
        missed += max(len(a) - len(b), 0) * delta
        false += max(len(b) - len(a), 0) * delta
        confused += min(len(a), len(b)) * delta
        for x in a:
            for y in b:
                overlap[x, y] += delta
        for _, side, who, change in group:
            if change:
                names[side].add(who)
                active[side][who] += change
        prev = t
    # Maximize covered speech with one global, one-to-one speaker assignment.
    left, right = map(sorted, names)
    swapped = len(right) > len(left)
    if swapped:
        left, right = right, left
        overlap = {(y, x): value for (x, y), value in overlap.items()}
    @cache
    def best(i, used):
        if i == len(left):
            return 0.
        options = [best(i+1, used)]
        for j, y in enumerate(right):
            if not used & (1 << j):
                options.append(overlap.get((left[i], y), 0.) + best(i+1, used | (1 << j)))
        return max(options)
    if mapping:
        assignments, used = {}, 0
        for i, x in enumerate(left):
            for j, y in enumerate(right):
                common = overlap.get((x, y), 0.)
                if common > 0 and not used & (1 << j) and common + best(i+1, used | (1 << j)) == best(i, used):
                    used |= 1 << j
                    assignments[x if swapped else y] = y if swapped else x
                    break
        return assignments
    return total, missed, false, max(0., confused - best(0, 0)), len(names[0]), len(names[1])

def report(label, rows):
    total, missed, false, confused, _, _, duration, elapsed = map(sum, zip(*rows))
    counts = f"{rows[0][4]}→{rows[0][5]}" if len(rows) == 1 else f"{sum(r[4] == r[5] for r in rows)}/{len(rows)}"
    errors = [100*x/total for x in (missed + false + confused, missed, false, confused)]
    print(f"| {label} | {counts} | " + " | ".join(f"{x:.2f}" for x in errors)
          + (f" | {duration/elapsed:.2f} |" if elapsed and all(r[-1] for r in rows) else " | — |"))

def reference(name, manual):
    if not manual and name.startswith("mix"):
        return json.loads(Path(name + ".aligned").read_text())
    if manual:
        return json.loads(Path(name + ".ref").read_text())
    source = name.removesuffix("-clip")
    offset = 480 if name.endswith("-clip") else 0
    rows = (line.split() for line in Path(source + ".rttm").read_text().splitlines())
    return [(row[7], float(row[3])-offset, float(row[3])+float(row[4])-offset)
            for row in rows if row[0] == "SPEAKER"]

def diarize(mode, manual=False, raw=False):
    groups = defaultdict(list)
    for path in sorted(Path("results", mode).glob("*.json")):
        result = json.loads(path.read_text())
        if raw and "unfiltered" not in result:
            continue
        ref = reference(path.stem, manual)
        turns = result["unfiltered" if raw else "turns"]
        hyp = [(t["speaker"], t["start"], t["end"]) for t in turns]
        row = (*score(ref, hyp, result["seconds"]), result["seconds"], result["elapsed"])
        group = "Synthetic" if path.stem.startswith("mix") else "Excerpts" if path.stem.endswith("-clip") else "Full AMI"
        if path.stem.endswith(("c", "d")):
            group = "Holdout"
        groups[group].append(row)
        report(path.stem, [row])
    for key, rows in groups.items():
        report(key, rows)
    if groups["Excerpts"] and groups["Synthetic"]:
        report("Excerpts + mixes", groups["Excerpts"] + groups["Synthetic"])
    if groups["Full AMI"] and groups["Synthetic"]:
        report("Full + mixes", groups["Full AMI"] + groups["Synthetic"])

def cosine(x, y):
    return math.fsum(a*b for a,b in zip(x,y)) / (math.hypot(*x) * math.hypot(*y))

def match(mode):
    vectors = defaultdict(dict)
    for path in sorted(Path("results", mode).glob("*.json")):
        session, person = path.stem.split("-")
        vectors[session[-1]][person] = json.loads(path.read_text())["embedding"]
    assert vectors["a"].keys() == vectors["b"].keys()
    pairs = [(person == name, cosine(query, profile)) for person, query in vectors["b"].items()
             for name, profile in vectors["a"].items()]
    same = [s for good, s in pairs if good]
    other = [s for good, s in pairs if not good]
    assert len(same) == 16 and len(other) == 240
    runs = [json.loads(p.read_text()) for p in Path("results", mode).glob("*.json")]
    print(mode, "genuine", len(same), "impostors", len(other),
          "speed", sum(r["seconds"] for r in runs) / sum(r["elapsed"] for r in runs))
    for threshold in (0.5, 0.6, 0.7):
        correct = wrong = strangers = 0
        for person, query in vectors["b"].items():
            ranking = sorted(((cosine(query, profile), name) for name, profile in vectors["a"].items()), reverse=True)
            for unknown in (False, True):
                candidates = [(s, n) for s, n in ranking if not unknown or n != person]
                (s, name), (runner, _) = candidates[:2]
                if s >= threshold and s - runner >= 0.05:
                    strangers += unknown
                    correct += not unknown and name == person
                    wrong += not unknown and name != person
        print("threshold/margin", threshold, 0.05, "correct", correct, "wrong", wrong, "strangers", strangers)
    for threshold in (0.5, 0.6, 0.7, 0.8):
        print(threshold, sum(s >= threshold for s in same), sum(s >= threshold for s in other))
    print("min same, max other", min(same), max(other))

if __name__ == "__main__":
    for model in (m for m in sys.argv[1:] if not m.startswith("--")):
        print("\n", model)
        if model in ("cam", "we"):
            match(model)
        else:
            print("| File | Count | DER % | Miss % | FA % | Conf % | × realtime |")
            print("|---|---:|---:|---:|---:|---:|---:|")
            diarize(model, "--manual" in sys.argv, "--raw" in sys.argv)
