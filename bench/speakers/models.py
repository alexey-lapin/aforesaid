"""Pull only the pinned Core ML bundles used by the benchmark."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess

models = {
    "nemotron-3-diarization-coreml": (
        "25a90f97f254428d4b30374b76af9c74fdee8327",
        ["learnable_sil_emb.bin"] + [
            f"monolithic/v2/Nemotron3Diarizer_{preset}.mlmodelc/"
            for preset in ("fast", "low", "fast128")
        ],
    ),
    "ls-eend-coreml": (
        "28ce1b1f8ef186729df63b3886fbaae7bc10c4a1",
        ["optimized/ami/100ms/ls_eend_ami_100ms.mlmodelc/", "optimized/dih3/100ms/ls_eend_dih3_100ms.mlmodelc/"],
    ),
    "speaker-diarization-coreml": (
        "df2625ac79a7ac6b65ad868fee6d80f320da4232",
        ["plda-parameters.json"] + [
            name + ".mlmodelc/" for name in
            ("Segmentation", "Embedding", "FBank", "PldaRho")
        ],
    ),
    "campplus-coreml": (
        "f316edbc70d9023a94aaf8965538aba4330dc28e",
        ["CamPlusPlus_v2.mlmodelc/", "CamPlusPreprocessor_v2.mlmodelc/"],
    ),
}

def fetch(url, path):
    if path.exists():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(path.suffix + ".part")
    subprocess.run(["curl", "-fsSL", "--retry", "8", "--retry-all-errors", "--retry-delay", "1", "--max-time", "600",
                    "-o", temp, url], check=True)
    temp.rename(path)

def download(repo, revision, prefixes):
    root = Path("models") / repo
    url = "https://huggingface.co"
    metadata = root / "revision.json"
    fetch(f"{url}/api/models/FluidInference/{repo}/revision/{revision}", metadata)
    info = json.loads(metadata.read_text())
    assert info["sha"] == revision
    files = [item["rfilename"] for item in info["siblings"]]
    chosen = [f for f in files if f.startswith(tuple(prefixes)) or f in ("README.md", "LICENSE", "NOTICE.md")]
    assert all(any(f.startswith(p) for f in chosen) for p in prefixes), repo
    with ThreadPoolExecutor(4) as pool:
        tasks = [pool.submit(fetch, f"{url}/FluidInference/{repo}/resolve/{revision}/{f}", root / f)
                 for f in chosen]
        for task in tasks:
            task.result()
    if repo == "nemotron-3-diarization-coreml":
        (root / ".fluidaudio-nemotron3-weights").write_text("ga-2026-09-23")
    if repo == "speaker-diarization-coreml":
        (root / ".fluidaudio-revision").write_text(revision)
    alias = root.with_name(repo.removesuffix("-coreml"))
    if not alias.exists():
        alias.symlink_to(repo)
    print(repo, revision, len(chosen), flush=True)

def datasets():
    ami = "https://huggingface.co/datasets/FluidInference/ami-corpus-mirror/resolve/main"
    ru = "https://huggingface.co/datasets/google/fleurs/resolve/main/data/ru_ru/audio/test.tar.gz"
    for line in Path(__file__).with_name("datasets.sha256").read_text().splitlines():
        expected, name = line.split()
        if name.endswith(".rttm"):
            url = "https://raw.githubusercontent.com/nttcslab-sp/diar-forced-alignment/master/AMI/test/" + name
        elif name == "ru.tar.gz":
            url = ru
        elif name == "annotations.zip":
            url = ami + "/annotations/ami_public_manual_1.6.2.zip"
        else:
            url = ami + "/sdm/" + name.removesuffix(".wav") + ".Mix-Headset.wav"
        path = Path(name)
        fetch(url, path)
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                raise ValueError(f"Checksum mismatch for {path}")

if __name__ == "__main__":
    datasets()
    for repo, args in models.items():
        download(repo, *args)
