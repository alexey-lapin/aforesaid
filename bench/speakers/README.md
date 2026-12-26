# Speaker benchmark

Run on Apple Silicon with Swift 6.4, uv, Python 3.12 and curl. No microphone, capture permission, Python packages or accounts are needed. The runner reads WAV files only. Data, builds, model caches and predictions live in `bench/data/speakers` outside the source tree. The measured run used macOS 27.2.1 and FluidAudio 7e73ea3. See [results.md](results.md) for the measurements.

From the repository root, pass a local, clean FluidAudio checkout at the pinned commit. The setup script copies it and removes the unused text-normalization binary target from the copy's Swift 6.2 manifest to avoid fetching the unrelated binary. It builds the release executable and prepares the data. Allow about 3 GB. The model downloader pins Hub revisions and checks the source data against [datasets.sha256](datasets.sha256). If Core ML reports a sandbox-extension failure, run the benchmark from a normal terminal. The sandboxed trial was discarded.

```sh
sh bench/speakers/setup.sh /tmp/aforesaid-bench/refs/FluidAudio
export SPEED_LOCK=/tmp/aforesaid-bench/bench-speed.lock
sh bench/speakers/run.sh fast low fast128 vbx ls dih3 cam we
FULL=1 sh bench/speakers/run.sh fast fast128 ls vbx low dih3
ACCURACY=1 sh bench/speakers/run.sh vbx-doc vbx-py vbx-old
ACCURACY=1 HOLDOUT=1 sh bench/speakers/run.sh fast128 fast low
cd bench/data/speakers
export UV_CACHE_DIR="$PWD/uv-cache"
uv run --no-project --offline --python 3.12 python ../../speakers/score.py fast low fast128 vbx ls dih3 cam we
uv run --no-project --offline --python 3.12 python ../../speakers/score.py --raw fast low fast128
uv run --no-project --offline --python 3.12 python ../../speakers/score.py --manual fast low fast128
uv run --no-project --offline --python 3.12 python -B ../../speakers/words.py fast low fast128 ls dih3 vbx vbx-doc vbx-py vbx-old
uv run --no-project --offline --python 3.12 python -B ../../speakers/words.py --exact fast low fast128
```

The first run compares four 120-second excerpts and seven mixes. The second adds the complete meetings and releases the shared speed lock after each file. For an independent run, set `SPEED_LOCK` to an unused directory name under an existing writable parent. The runner creates and removes the lock itself. Predictions are under `results/<mode>`. The `*.time` files come from macOS `/usr/bin/time -l`. Use the maximum reported peak memory footprint across the runs, in bytes, and divide by 1,048,576 for MiB. Speed is audio seconds divided by timed processing seconds, excluding startup, input decode, model load and output writing. It includes inference and segmentation, not real-time pacing. A first inference can include warmup. A per-process peak is not the system-wide cost of simultaneous models.

## Inputs and scoring

- [AMI Meeting Corpus](https://groups.inf.ed.ac.uk/ami/download/), AMI Consortium / University of Edinburgh, CC BY 4.0. Sixteen 16 kHz mono Mix-Headset files and manual annotations v1.6.2 from the [FluidInference mirror](https://huggingface.co/datasets/FluidInference/ami-corpus-mirror). The mirror's `sdm` directory contains Mix-Headset, not the distant microphone. Four test meetings EN2002a, ES2004a, IS1009a and TS3003a supply real diarization examples. The corresponding b meetings supply second visits for matching. The eight c/d sessions were fixed in [holdout.txt](holdout.txt) before scoring and used only for the three Nemotron presets. The excerpts are seconds 480–600, selected to include all four participants. Do not count those excerpts twice in an overall score.
- [Forced-aligned AMI labels](https://github.com/nttcslab-sp/diar-forced-alignment/tree/master/AMI/test), CC BY 4.0 for AMI. Cite Horiguchi, Tawara, Ashihara, Ando and Delcroix, *Can We Really Repurpose Multi-Speaker ASR Corpus for Speaker Diarization?*, ASRU 2025. The primary reference is their test RTTM, the protocol cited by the Nemotron model card. The `--manual` sensitivity check uses AMI word intervals with punctuation excluded and gaps up to 0.5 s merged. These label sets differ substantially.
- [Google FLEURS](https://huggingface.co/datasets/google/fleurs), CC BY 4.0, Russian test, `test/10000611681338527501.wav`. The synthetic mixtures reuse one Russian reader and up to eight AMI speakers. They contain two 5 s excerpts per speaker, shuffled with seed 42 plus the participant count, separated by 250 ms of silence. The AMI excerpts concatenate non-overlapping speech, with the first and second turns drawn from different meetings. The reference projects aligned AMI intervals through the cuts. For the Russian file, approximate speech bounds use 100 ms RMS. The manual diagnostic treats each synthetic turn as fully active. This is a capacity stress test, with repeat voices, artificial cuts and no conversational overlap. It cannot establish Russian accuracy or the performance of a real nine-person call.
- DER uses exact interval boundaries, zero collar, overlap included, and one optimal one-to-one speaker assignment per recording. Miss, false alarm and confusion are percentages of reference speaker-seconds. Overall DER pools seconds. Count accuracy is the fraction of files with exactly the right number of active labels. The runner feeds 320 ms blocks, flushes each stream and scores the resulting timeline. Nemotron uses 0.5 activity threshold and the default 200 ms minimum segment. `--raw` uses the same predictions with no minimum, available for full meetings. LS-EEND uses the default 100 ms step. VBx uses FluidAudio defaults and no speaker-count hint.
- Voice verification uses ten seconds per person, assembled from exclusive AMI spans of at least 0.75 s. Session a is enrollment and b is the query. Match on AMI `global_name`, since participant letters change in EN2002. Use cosine similarity on 192-dimensional CAM++ v2 and 256-dimensional WeSpeaker embeddings from the offline pipeline. Compare all 16 genuine pairs with 240 impostor pairs. For the simulated stranger test, remove the true identity from the candidate list, then apply the same threshold and 0.05 margin. These are repeated comparisons of the same 16 people. The sample is too small for a production threshold.

## Model assets

[FluidAudio](https://github.com/FluidInference/FluidAudio) is Apache-2.0. See [models.py](models.py) for exact revisions. [Nemotron 3](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml) uses OpenMDW 1.1. [LS-EEND](https://huggingface.co/FluidInference/ls-eend-coreml) is MIT. The AMI variant has four speaker outputs and DIHARD III has ten. [Community-1 VBx and WeSpeaker](https://huggingface.co/FluidInference/speaker-diarization-coreml/blob/main/NOTICE.md) use the scoped CC BY 4.0 Core ML artifacts from Fluid Inference, pyannote, WeSpeaker and BUT Speech@FIT. [CAM++](https://huggingface.co/FluidInference/campplus-coreml) is a FunASR conversion under upstream terms. The [upstream model](https://www.modelscope.cn/models/iic/speech_campplus_sv_zh-cn_16k-common) is listed as Apache-2.0. No audio or weights are included here.

## Attribution follow-up

See [attribution.md](attribution.md). The two accuracy-only passes omit timing and leave the speed lock free. They evaluate the VBx variants on the four original meetings and seven mixes, then the three leading presets on eight new meetings. For raw DER by configuration, run the same `score.py` command with `vbx-doc vbx-py vbx-old`. For the original speed results, only read the Original four meetings and seven mixes. Do not pool the additional holdout with the excerpts for timing.
