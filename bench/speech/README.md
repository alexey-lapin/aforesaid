# Speech-to-text comparison

Runs speech models over the same public recordings and counts wrong words. Results: [results.md](results.md).

```
uv run prepare.py                                   download the recordings and make the test sets (about 1.5 GB)
swift build -c release --build-system native --scratch-path .build/native
./run.sh out 100000 gigaam-v4 parakeet-ultra        run models over all sets; SETS="mixed" picks one set
uv run score.py                                     print the tables
```

Models download on first use to `../data/speech/models`. The GigaAM models need `mlx.metallib` beside the program. Xcode's Metal compiler
can build it, or copy it from the `mlx-metal` 0.32.5 Python wheel, as we did.

## Recordings

| Set | What it is | Source and licence |
|---|---|---|
| `en-read`, `ru-read` | 150 sentences read aloud, each | [FLEURS](https://huggingface.co/datasets/google/fleurs), CC BY 4.0 |
| `en-meeting` | 250 lines from real meetings, headset microphones | [AMI](https://huggingface.co/datasets/edinburghcstr/ami), CC BY 4.0 |
| `ru-podcast` | 107 parts of a Russian IT podcast | [podlodka_speech](https://huggingface.co/datasets/bond005/podlodka_speech), no licence stated: local tests only |
| `ru-devices` | 250 everyday recordings from devices | [sova_rudevices](https://huggingface.co/datasets/bond005/sova_rudevices), CC BY 4.0 |
| `mixed` | 40 files of four sentences, alternating English and Russian | made here from the FLEURS sentences |

Scoring ignores case, punctuation and filler sounds, and spells out numbers. Numbers in Russian can still count as wrong when only the
case ending differs, so `score.py` also prints a score without them.
