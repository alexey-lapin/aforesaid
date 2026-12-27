# Models

Research from 2026-12-25, before our own tests. **Our measurements replace it where they differ:**
[speech](../bench/speech/results.md) and [speakers](../bench/speakers/results.md). The figures below come from the publishers and used
different test setups, so they do not rank models against each other. The choices are in [decisions.md](decisions.md).

## Live text

- **Nemotron Unified 0.6B** through FluidAudio is the first candidate. It must be configured by hand: family
  `.nemotronMultilingual(.auto)`, frames `70,7,7`, fp16. That is 0.56 s of new audio plus 0.56 s of lookahead. FluidAudio's
  default is English with `70,13,13`. The language is set when the model loads.
- FluidAudio checked its Core ML version on only 5 clips per language. We found no measurement of switching language mid-call.
- **Parakeet Ultra with the stock streaming preset does not work live.** It waits for 11 s of audio plus 2 s of lookahead
  (`SlidingWindowAsrManager.swift:455-494,1064-1071`). `hypothesisChunkSeconds` suggests otherwise but starts no processing.
  FluidAudio's tests use 1 s chunks with 0.4 s of lookahead, at about 11 times as many model calls.
- `consumeWordTimings()` groups only the tokens from one read, so it can split a word
  (`StreamingUnifiedAsrManager.swift:288-310`). Use token timings.

## Final text

| Model | Published result |
|---|---|
| Parakeet Ultra | Fewer word errors than Parakeet v3 on FLEURS: 1.3 points in Russian, 0.2 in English |
| Voz v0.4.0 (older) | 7.09% word errors in Russian, against 4.92% for Whisper large-v3 |
| GigaAM Multilingual v2 | Russian call-centre audio: 6% word errors, against 21% for Parakeet Ultra and 26% for Whisper large-v3 (GigaAM's authors, quoted by Stenografista) |

**GigaAM v4 is now the choice for live and final text.** It needs a runtime other than FluidAudio's Core ML models. Stenografista uses MLX, and Letopis says it has a
Core ML version.

## Speakers

- **Nemotron 3 Diarization** has eight fixed outputs and no signal for a ninth voice (`Nemotron3Types.swift`).
  The `fast` and `low` presets have the same 1.04 s delay, and `fast` costs about a third as much per call.
- Right number of speakers: 69% (`fast`) and 75% (`low`) on AMI, measured by FluidAudio. NVIDIA reports 81% on AMI headset audio and
  61% on far-field NOTSOFAR1.
- Large meetings are much harder. On one NVIDIA benchmark the speaker error is 9.5% with 1-4 people and 28.7% with 5-9.
  [Model card](https://huggingface.co/nvidia/Nemotron-3-Diarization)
- **LS-EEND** handles ten speakers, but has a one-hour limit and 20.76% speaker error on AMI.
- **Sortformer** handles only four speakers.
- Voice matching: FluidAudio offers CAM++ and WeSpeaker embeddings. We have not compared them.

## Translation

Apple's `TranslationSession(installedSource:target:)` worked from a plain command-line program on macOS 27.2, with no window. English to
Russian took 954 ms for the first sentence and 353 ms for the second. Not tested: Russian to English, macOS 26, or from a
background agent.

## Summaries

Apple's on-device model does not list Russian as supported. Its context is 8,192 tokens on the M4 Pro we tested, which is short for a
long meeting. Qwen or Gemma would need another runtime.

## Runtimes

| Model | Runtime | Chip |
|---|---|---|
| GigaAM v4 | MLX, through Metal | GPU |
| Nemotron 3, WeSpeaker | Core ML, set to "all" by FluidAudio | macOS chooses between Neural Engine, GPU and CPU. We have not measured which |
| Pause detector (Silero) | Core ML | Neural Engine, or CPU |
| Translation | Apple Translation | Apple decides |
| Parakeet Ultra, optional | Core ML | Neural Engine, or CPU |

- No Python and no model server. All of it runs inside the engine process.
- GigaAM shares the GPU with Teams video. Test both together. If they disturb each other, Parakeet Ultra can move the work to the Neural Engine.
- MLX needs `mlx.metallib` beside the program. Building it needs Apple's Metal toolchain, a separate Xcode download, which the release
  build must install. The Macs that run Aforesaid do not need it.
- The new SwiftPM build system tries to compile those files and fails without the toolchain. `--build-system native` skips them, but it is deprecated.

## Downloads and licences

- FluidAudio is Apache-2.0. Its Rust wrapper, `fluidaudio-rs` 0.18.7, does not offer live partial text, live speakers or voice
  samples. That is why the engine is written in Swift.
- The seven FluidInference model repositories we checked need no Hugging Face login. Check each model's own licence before redistributing it.
- Approximate downloads: Nemotron Unified streaming fp16 1.19 GB (offline int8 0.6 GB), Parakeet Ultra 0.63 GB, Nemotron 3
  Diarization 0.2 GB, LocalVQE 19 MB.
- Desert Ant (Voz, Who, Tongue) is source-available. Production use needs a free API key and regular online licence checks.
  Tongue only identifies the language of a text; it does not translate.
