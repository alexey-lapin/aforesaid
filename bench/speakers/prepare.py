"""Run in bench/data/speakers. Produce reference intervals and public test clips."""
from collections import defaultdict
from array import array
import json
from pathlib import Path
import random
import tarfile
import wave
import xml.etree.ElementTree as ET
import zipfile

RATE = 16000
GROUPS = ("ES2004", "IS1009", "EN2002", "TS3003")
archive = zipfile.ZipFile("annotations.zip")
people = {m.get("observation"): {s.get("nxt_agent"): s.get("global_name") for s in m}
          for m in ET.fromstring(archive.read("corpusResources/meetings.xml"))}

def words(name):
    for letter, person in people[name].items():
        xml = ET.fromstring(archive.read(f"words/{name}.{letter}.words.xml"))
        for word in xml:
            if word.tag != "w" or word.get("punc") == "true":
                continue
            if word.get("starttime") and word.get("endtime"):
                start, end = float(word.get("starttime")), float(word.get("endtime"))
                if end > start:
                    yield person, start, end

def reference(name):
    with wave.open(name + ".wav") as audio:
        assert audio.getframerate() == RATE and audio.getnchannels() == 1
        duration = audio.getnframes() / RATE
    turns = []
    for letter, person in people[name].items():
        words = ET.fromstring(archive.read(f"words/{name}.{letter}.words.xml"))
        spans = sorted((float(w.get("starttime")), float(w.get("endtime")))
                       for w in words if w.tag == "w" and w.get("punc") != "true"
                       and w.get("starttime") and w.get("endtime"))
        for start, end in spans:
            end = min(duration, end)
            if end <= start:
                continue
            if turns and turns[-1][0] == person and start <= turns[-1][2] + 0.5:
                turns[-1][2] = max(end, turns[-1][2])
            else:
                turns.append([person, start, end])
    assert len(set(t[0] for t in turns)) == len(people[name])
    Path(name + ".ref").write_text(json.dumps(turns))
    return turns

def save(path, pcm):
    with wave.open(str(path), "wb") as audio:
        audio.setparams((1, 2, RATE, 0, "NONE", ""))
        audio.writeframes(pcm)

def clips(name, turns):
    """Take the first ten seconds of nonoverlapping speech per person."""
    parts = defaultdict(bytearray)
    intervals = defaultdict(list)
    projections = defaultdict(list)
    word_spans = defaultdict(list)
    for speaker, start, end in words(name):
        word_spans[speaker].append((start, end))
    aligned = defaultdict(list)
    rttm = Path(name + ".rttm")
    if rttm.exists():
        for line in rttm.read_text().splitlines():
            row = line.split()
            person = people[name][row[7].split(".")[-1]]
            start = float(row[3])
            aligned[person].append((start, start + float(row[4])))
    with wave.open(name + ".wav") as audio:
        for speaker, start, end in sorted(turns, key=lambda t: t[1]):
            out = parts[speaker]
            if len(out) >= 20 * RATE:
                continue
            spans = [(start, end)]
            for p, a, b in turns:
                if p != speaker and a < end and b > start:
                    spans = [(x, y) for lo, hi in spans for x, y in
                             ((lo, min(hi, a)), (max(lo, b), hi)) if y > x]
            for lo, hi in spans:
                if hi - lo >= 0.75:
                    audio.setpos(round(lo * RATE))
                    offset = len(out) / (2*RATE)
                    for a, b in word_spans[speaker]:
                        if a >= lo and b <= hi:
                            projections[speaker].append((offset + a - lo, offset + b - lo))
                    for a, b in aligned[speaker]:
                        if a < hi and b > lo:
                            intervals[speaker].append((offset + max(a, lo) - lo, offset + min(b, hi) - lo))
                    out.extend(audio.readframes(round((hi-lo) * RATE)))
    for person, pcm in parts.items():
        assert len(pcm) >= 20 * RATE, (name, person, len(pcm))
        save(Path(f"voices/{name}-{person}.wav"), pcm[:20*RATE])
        Path(f"voices/{name}-{person}.ref").write_text(json.dumps(intervals[person]))
        Path(f"voices/{name}-{person}.words").write_text(json.dumps(projections[person]))

def russian():
    """One FLEURS file = one known voice, with no speaker-ID assumptions across files."""
    with tarfile.open("ru.tar.gz", "r:gz") as tar:
        for member in tar:
            if not member.name.endswith(".wav"):
                continue
            wav = tar.extractfile(member).read()
            assert wav[20:28] == bytes.fromhex("03000100803e0000")
            data = wav.split(b"data", 1)[1][4:]
            if len(data) >= 40*RATE:
                print("Russian source", member.name)
                samples = array("f", data[:40*RATE])
                return array("h", (max(-32768, min(32767, round(x*32768))) for x in samples)).tobytes()

def mixes():
    """Two 5 s turns per voice from separate AMI meetings. No overlap."""
    chosen = sorted(Path("voices").glob("ES2004a-*.wav")) + sorted(Path("voices").glob("IS1009a-*.wav"))
    source, active, tokens = {}, {}, {}
    for path in chosen:
        person = path.stem.split("-")[1]
        second = path.with_name(path.name.replace("a-", "b-"))
        active[person] = [json.loads(p.with_suffix(".ref").read_text()) for p in (path, second)]
        tokens[person] = [json.loads(p.with_suffix(".words").read_text()) for p in (path, second)]
        with wave.open(str(path)) as a, wave.open(str(second)) as b:
            source[person] = [a.readframes(5*RATE), b.readframes(5*RATE)]
    ru = russian()
    source["RU"] = [ru[:10*RATE], ru[10*RATE:]]
    # Approximate speech bounds on this FLEURS file, derived from 100 ms RMS.
    active["RU"] = [[(2.2, 5.0)], [(0.0, 2.4), (3.0, 5.0)]]
    for count in (2, 3, 5, 6, 7, 8, 9):
        people = list(source)[:count-1] + ["RU"]
        order = people * 2
        random.Random(42+count).shuffle(order)
        turns, speech, timed, pcm = [], [], [], bytearray()
        for speaker in order:
            i = sum(t[0] == speaker for t in turns)
            start = len(pcm) / (2*RATE)
            pcm.extend(source[speaker][i])
            turns.append([speaker, start, len(pcm)/(2*RATE)])
            speech.extend([speaker, start + lo, start + min(5, hi)]
                          for lo, hi in active[speaker][i] if lo < 5 and hi > lo)
            if speaker != "RU":
                timed.extend([speaker, start + lo, start + hi]
                             for lo, hi in tokens[speaker][i] if 0 <= lo < hi <= 5)
            pcm.extend(bytes(RATE//2))
        save(f"mix{count}.wav", pcm)
        Path(f"mix{count}.ref").write_text(json.dumps(turns))
        Path(f"mix{count}.aligned").write_text(json.dumps(speech))
        Path(f"mix{count}.words").write_text(json.dumps(timed))

if __name__ == "__main__":
    Path("voices").mkdir(exist_ok=True)
    for group in GROUPS:
        for session in "ab":
            name = group + session
            turns = reference(name)
            clips(name, turns)
            if session == "a":
                # Fixed excerpt for the repeatable cross-model speed comparison.
                with wave.open(name + ".wav") as audio:
                    audio.setpos(480 * RATE)
                    save(name + "-clip.wav", audio.readframes(120 * RATE))
                spans = [[p, max(a-480, 0), min(b-480, 120)] for p,a,b in turns if a < 600 and b > 480]
                Path(name + "-clip.ref").write_text(json.dumps(spans))
    mixes()
    for name in Path(__file__).with_name("holdout.txt").read_text().split():
        reference(name)
