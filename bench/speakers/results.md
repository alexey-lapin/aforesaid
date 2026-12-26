# Speaker measurements, 26 December 2026

**Start with Nemotron 3 fast live and fast128 for the second pass.** See the [word and line follow-up](attribution.md) for the eight additional meetings and attribution tests. Use the fast result provisionally. The second pass should retain edits and flag unresolved labels, particularly when the count changes. On the first four complete AMI meetings, fast128 improved DER by 0.80 percentage points and got the count right in all four. Across the eight additional meetings it counted 8/8 correctly versus 7/8 for fast. The improvement in wrong words across twelve meetings was 0.23 percentage points. The line vote had essentially the same error rate. Low had 19.68% wrong lines versus 20.16% for fast and 20.18% for fast128. The low preset costs more runtime for a small improvement, so fast remains my live choice. Treat the second pass as an opportunity to repair speaker splits and merges, with uncertain lines kept visible. Its 10.56 s buffering requirement rules it out for immediate labels. Fast and low both have 1.04 s of model buffering. The measured processing speed below excludes this waiting time.

**Use WeSpeaker for name suggestions.** The Community-1 embedding already ships with the offline model bundle. At 0.50 cosine and 0.05 margin it matched 16/16 and rejected 16/16 simulated strangers. Treat this as a starting configuration for tests with held-out Teams audio. The scale differs across models. With only 16 independent queries, zero errors cannot establish a low production false-match rate.

## Measured voice comparisons

| Model | Cosine | Genuine accepted / 16 | False pairs / 240 | Correct names / 16 | Wrong names / 16 | Stranger named / 16 |
|---|---:|---:|---:|---:|---:|---:|
| CAM++ v2 | 0.50 | 15 | 24 (10%) | 14 | 0 | 4 (25%) |
| CAM++ v2 | 0.60 | 15 | 1 (0.42%) | 14 | 0 | 1 (6.25%) |
| CAM++ v2 | 0.70 | 13 | 0 | 13 | 0 | 0 |
| WeSpeaker | 0.50 | 16 | 0 | 16 | 0 | 0 |
| WeSpeaker | 0.60 | 14 | 0 | 14 | 0 | 0 |
| WeSpeaker | 0.70 | 10 | 0 | 10 | 0 | 0 |

Pair counts use only the cosine threshold. Name decisions also require the margin. Minimum genuine and maximum impostor similarities were 0.491 and 0.642 for CAM++, 0.584 and 0.475 for WeSpeaker. Over 320 s of clips, CAM++ processed 243× real time with 277 MiB peak footprint. WeSpeaker processed 1,506× with 454 MiB peak footprint including the offline model loader. Neither measurement covers streaming enrollment, contaminated spans, or Russian identities.

## Interpreting speaker scores

- The four real meetings contain four people each. The synthetic cases span the other counts from two through nine. Every mix reuses the same source speakers, with one Russian voice. Accuracy can degrade even before the eight-slot limit. In the eight-person mix all three Nemotron presets produced seven labels. The nine-person mix failed. All three Nemotron presets found eight voices. Fast assigned 20.87% of reference speaker-time to the wrong speaker and missed 12.02%. It gave 45 of 222 timed words to the wrong speaker and left 16 unassigned. Fast128 still confused 11.94% of speaker-time. The ten-slot LS-EEND DIHARD III model produced five. Use unknown and manual corrections when evidence is weak. A label count alone cannot verify identity.
- The primary reference is forced-aligned RTTM. The same four full meetings scored 31.16% for fast and 30.67% for fast128 with merged AMI word intervals. That alternative reference favors LS-EEND AMI (22.56%) and VBx (24.91%). The choice of reference changes the ranking. On the forced-aligned reference, removing Nemotron's 200 ms minimum changed fast from 14.43% to 14.12% and fast128 from 13.63% to 13.30%. The cutoff explains little of the gap.
- **Published separately.** Fluid Inference reports 10.07% fast, 9.75% low and 9.36% fast128 on 16 AMI MHM meetings, with no minimum segment duration. We evaluated four meetings with one from each room. The absolute values and count rates are not estimates for the full test split. The 20.76% quoted for LS-EEND is specific to its four-speaker AMI variant. [Nemotron card](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml) · [LS-EEND variants](https://huggingface.co/FluidInference/ls-eend-coreml)
- **Still unmeasured.** Real Teams calls, attribution of actual ASR output, end-to-end label latency, simultaneous ASR and translation, one-hour load, real large-group overlap, cross-device identity and named Russian speakers across meetings. The published speed comparison and this single-process trial cannot establish sustained throughput on a second Mac.

## Measured diarization

Zero collar, overlap included. Percentages are relative to reference speaker-seconds. Counts are reference → detected for individual files and exact matches / files for aggregates. Full + mixes excludes the duplicated excerpts. See [README](README.md) for the inputs, exact commands and licenses.

| Model | Full AMI DER | Count | × realtime | Peak MiB | Mix DER | Count | Mix9 DER |
|---|---:|---:|---:|---:|---:|---:|---:|
| fast | 14.43 | 3/4 | 51.11 | 287 | 30.12 | 3/7 | 41.02 |
| low | 13.94 | 4/4 | 20.42 | 300 | 28.99 | 3/7 | 36.27 |
| fast128 | 13.63 | 4/4 | 353.67 | 294 | 24.38 | 4/7 | 29.58 |
| ls | 40.89 | 4/4 | 124.63 | 140 | 68.11 | 2/7 | 78.70 |
| dih3 | 44.99 | 2/4 | 117.79 | 144 | 50.52 | 1/7 | 60.95 |
| vbx | 42.89 | 3/4 | 355.38 | 1018 | 87.36 | 0/7 | 91.65 |

Peak is the maximum process footprint across the complete runs and the excerpt suite. Processing speed is for full AMI.

### fast

| File | Count | DER % | Miss % | FA % | Conf % | × realtime |
|---|---:|---:|---:|---:|---:|---:|
| EN2002a-clip | 4→4 | 20.39 | 10.19 | 7.91 | 2.30 | 50.56 |
| EN2002a | 4→4 | 15.87 | 9.21 | 4.70 | 1.96 | 52.40 |
| ES2004a-clip | 4→4 | 13.30 | 9.08 | 3.01 | 1.20 | 53.09 |
| ES2004a | 4→5 | 9.88 | 6.11 | 3.35 | 0.42 | 52.24 |
| IS1009a-clip | 4→4 | 15.52 | 11.13 | 2.75 | 1.65 | 52.34 |
| IS1009a | 4→4 | 20.33 | 7.05 | 4.26 | 9.02 | 51.93 |
| TS3003a-clip | 4→3 | 12.73 | 7.99 | 4.16 | 0.57 | 52.85 |
| TS3003a | 4→4 | 9.97 | 6.49 | 2.76 | 0.72 | 48.27 |
| mix2 | 2→3 | 18.32 | 10.80 | 7.52 | 0.00 | 50.00 |
| mix3 | 3→3 | 15.89 | 10.34 | 5.54 | 0.00 | 53.69 |
| mix5 | 5→4 | 36.12 | 19.81 | 2.96 | 13.36 | 50.17 |
| mix6 | 6→6 | 17.88 | 11.99 | 5.22 | 0.67 | 51.67 |
| mix7 | 7→7 | 17.02 | 10.04 | 5.82 | 1.16 | 52.40 |
| mix8 | 8→7 | 41.32 | 9.40 | 5.76 | 26.15 | 52.55 |
| mix9 | 9→8 | 41.02 | 12.02 | 8.13 | 20.87 | 51.81 |
| Excerpts | 3/4 | 15.91 | 9.96 | 4.38 | 1.56 | 52.19 |
| Full AMI | 3/4 | 14.43 | 7.83 | 4.04 | 2.56 | 51.11 |
| Synthetic | 3/7 | 30.12 | 11.88 | 5.99 | 12.24 | 51.87 |
| Excerpts + mixes | 6/11 | 21.73 | 10.75 | 5.04 | 5.94 | 52.04 |
| Full + mixes | 6/11 | 15.46 | 8.09 | 4.17 | 3.20 | 51.16 |

### low

| File | Count | DER % | Miss % | FA % | Conf % | × realtime |
|---|---:|---:|---:|---:|---:|---:|
| EN2002a-clip | 4→4 | 18.65 | 10.18 | 6.89 | 1.58 | 19.22 |
| EN2002a | 4→4 | 15.60 | 9.10 | 4.74 | 1.76 | 20.54 |
| ES2004a-clip | 4→4 | 13.67 | 10.64 | 1.90 | 1.13 | 20.48 |
| ES2004a | 4→4 | 9.94 | 6.25 | 3.43 | 0.26 | 20.23 |
| IS1009a-clip | 4→4 | 27.60 | 11.85 | 2.71 | 13.05 | 20.38 |
| IS1009a | 4→4 | 18.88 | 7.38 | 4.14 | 7.36 | 20.31 |
| TS3003a-clip | 4→3 | 11.94 | 6.96 | 4.89 | 0.08 | 20.38 |
| TS3003a | 4→4 | 9.17 | 6.25 | 2.51 | 0.40 | 20.46 |
| mix2 | 2→3 | 18.32 | 10.80 | 7.52 | 0.00 | 19.99 |
| mix3 | 3→4 | 17.84 | 10.34 | 7.50 | 0.00 | 20.30 |
| mix5 | 5→5 | 35.02 | 16.90 | 5.54 | 12.57 | 20.60 |
| mix6 | 6→6 | 20.36 | 11.35 | 6.96 | 2.06 | 20.59 |
| mix7 | 7→7 | 20.89 | 9.52 | 5.88 | 5.49 | 20.66 |
| mix8 | 8→7 | 36.25 | 10.30 | 3.59 | 22.36 | 20.70 |
| mix9 | 9→8 | 36.27 | 13.66 | 8.12 | 14.50 | 20.45 |
| Excerpts | 3/4 | 19.85 | 10.41 | 3.96 | 5.47 | 20.10 |
| Full AMI | 4/4 | 13.94 | 7.81 | 4.01 | 2.12 | 20.42 |
| Synthetic | 3/7 | 28.99 | 11.93 | 6.25 | 10.82 | 20.54 |
| Excerpts + mixes | 6/11 | 23.59 | 11.03 | 4.90 | 7.66 | 20.30 |
| Full + mixes | 7/11 | 14.93 | 8.08 | 4.16 | 2.69 | 20.43 |

### fast128

| File | Count | DER % | Miss % | FA % | Conf % | × realtime |
|---|---:|---:|---:|---:|---:|---:|
| EN2002a-clip | 4→4 | 17.74 | 9.13 | 7.14 | 1.47 | 201.41 |
| EN2002a | 4→4 | 14.94 | 8.72 | 4.74 | 1.49 | 354.67 |
| ES2004a-clip | 4→4 | 14.33 | 10.34 | 2.73 | 1.27 | 348.02 |
| ES2004a | 4→4 | 9.75 | 6.01 | 3.42 | 0.32 | 353.82 |
| IS1009a-clip | 4→4 | 13.89 | 10.73 | 2.16 | 1.00 | 352.97 |
| IS1009a | 4→4 | 19.32 | 8.19 | 4.02 | 7.11 | 351.08 |
| TS3003a-clip | 4→3 | 12.43 | 7.89 | 4.47 | 0.07 | 360.31 |
| TS3003a | 4→4 | 9.04 | 6.19 | 2.48 | 0.38 | 353.58 |
| mix2 | 2→2 | 13.03 | 11.04 | 1.99 | 0.00 | 247.68 |
| mix3 | 3→3 | 14.86 | 6.51 | 8.35 | 0.00 | 284.19 |
| mix5 | 5→6 | 19.58 | 13.33 | 5.13 | 1.12 | 307.66 |
| mix6 | 6→6 | 16.66 | 10.77 | 5.89 | 0.00 | 301.42 |
| mix7 | 7→7 | 17.34 | 9.60 | 6.87 | 0.87 | 318.87 |
| mix8 | 8→7 | 38.38 | 12.35 | 5.55 | 20.47 | 333.24 |
| mix9 | 9→8 | 29.58 | 9.37 | 8.27 | 11.94 | 332.61 |
| Excerpts | 3/4 | 14.79 | 9.80 | 3.95 | 1.04 | 297.47 |
| Full AMI | 4/4 | 13.63 | 7.70 | 3.98 | 1.95 | 353.67 |
| Synthetic | 4/7 | 24.38 | 10.58 | 6.46 | 7.34 | 312.97 |
| Excerpts + mixes | 7/11 | 18.72 | 10.12 | 4.98 | 3.62 | 304.51 |
| Full + mixes | 8/11 | 14.34 | 7.89 | 4.15 | 2.31 | 350.45 |

### ls

| File | Count | DER % | Miss % | FA % | Conf % | × realtime |
|---|---:|---:|---:|---:|---:|---:|
| EN2002a-clip | 4→4 | 44.36 | 11.23 | 26.18 | 6.95 | 123.19 |
| EN2002a | 4→4 | 39.65 | 8.70 | 22.92 | 8.03 | 125.76 |
| ES2004a-clip | 4→4 | 37.86 | 8.09 | 26.71 | 3.06 | 123.66 |
| ES2004a | 4→4 | 36.35 | 6.34 | 25.73 | 4.28 | 125.32 |
| IS1009a-clip | 4→4 | 38.78 | 10.92 | 10.51 | 17.35 | 122.98 |
| IS1009a | 4→4 | 40.50 | 6.34 | 19.50 | 14.66 | 127.09 |
| TS3003a-clip | 4→2 | 62.44 | 4.75 | 55.46 | 2.23 | 124.85 |
| TS3003a | 4→4 | 49.17 | 5.72 | 39.09 | 4.36 | 121.31 |
| mix2 | 2→2 | 32.88 | 18.72 | 14.16 | 0.00 | 122.09 |
| mix3 | 3→3 | 55.92 | 16.25 | 17.62 | 22.04 | 119.77 |
| mix5 | 5→4 | 60.40 | 22.51 | 20.46 | 17.44 | 118.41 |
| mix6 | 6→4 | 72.85 | 19.07 | 18.86 | 34.92 | 113.43 |
| mix7 | 7→4 | 62.48 | 14.97 | 17.54 | 29.96 | 122.20 |
| mix8 | 8→4 | 73.66 | 12.96 | 21.68 | 39.02 | 125.25 |
| mix9 | 9→4 | 78.70 | 30.96 | 15.88 | 31.86 | 125.12 |
| Excerpts | 3/4 | 43.57 | 9.47 | 24.90 | 9.21 | 123.67 |
| Full AMI | 4/4 | 40.89 | 7.37 | 25.79 | 7.73 | 124.63 |
| Synthetic | 2/7 | 68.11 | 20.12 | 18.39 | 29.60 | 121.35 |
| Excerpts + mixes | 5/11 | 53.62 | 13.83 | 22.23 | 17.56 | 122.57 |
| Full + mixes | 6/11 | 42.68 | 8.21 | 25.30 | 9.17 | 124.39 |

### dih3

| File | Count | DER % | Miss % | FA % | Conf % | × realtime |
|---|---:|---:|---:|---:|---:|---:|
| EN2002a-clip | 4→3 | 43.01 | 16.41 | 16.58 | 10.01 | 111.49 |
| EN2002a | 4→4 | 52.01 | 16.56 | 12.88 | 22.56 | 118.22 |
| ES2004a-clip | 4→3 | 29.81 | 13.56 | 9.98 | 6.27 | 106.09 |
| ES2004a | 4→4 | 45.88 | 17.56 | 15.08 | 13.24 | 117.12 |
| IS1009a-clip | 4→3 | 57.51 | 18.36 | 7.70 | 31.45 | 113.03 |
| IS1009a | 4→3 | 47.14 | 16.34 | 9.54 | 21.26 | 117.38 |
| TS3003a-clip | 4→2 | 23.44 | 9.12 | 10.55 | 3.78 | 118.00 |
| TS3003a | 4→2 | 23.21 | 10.26 | 7.26 | 5.70 | 117.89 |
| mix2 | 2→2 | 15.40 | 12.38 | 3.02 | 0.00 | 115.23 |
| mix3 | 3→2 | 40.55 | 13.10 | 8.81 | 18.65 | 109.47 |
| mix5 | 5→4 | 37.88 | 19.83 | 8.69 | 9.36 | 110.77 |
| mix6 | 6→5 | 47.90 | 13.50 | 12.05 | 22.36 | 116.70 |
| mix7 | 7→5 | 50.60 | 14.00 | 9.14 | 27.46 | 115.88 |
| mix8 | 8→4 | 58.68 | 23.89 | 6.04 | 28.75 | 115.36 |
| mix9 | 9→5 | 60.95 | 18.40 | 13.35 | 29.20 | 119.09 |
| Excerpts | 0/4 | 42.53 | 15.42 | 10.98 | 16.13 | 111.99 |
| Full AMI | 2/4 | 44.99 | 15.58 | 11.75 | 17.66 | 117.79 |
| Synthetic | 1/7 | 50.52 | 17.57 | 9.58 | 23.38 | 115.39 |
| Excerpts + mixes | 1/11 | 45.80 | 16.30 | 10.40 | 19.10 | 113.55 |
| Full + mixes | 3/11 | 45.35 | 15.71 | 11.61 | 18.03 | 117.62 |

### vbx

| File | Count | DER % | Miss % | FA % | Conf % | × realtime |
|---|---:|---:|---:|---:|---:|---:|
| EN2002a-clip | 4→2 | 60.62 | 11.71 | 28.35 | 20.56 | 38.75 |
| EN2002a | 4→4 | 45.09 | 11.04 | 22.84 | 11.21 | 322.39 |
| ES2004a-clip | 4→2 | 63.08 | 9.53 | 27.43 | 26.11 | 234.92 |
| ES2004a | 4→4 | 39.16 | 9.73 | 22.80 | 6.63 | 354.27 |
| IS1009a-clip | 4→4 | 36.50 | 17.65 | 10.10 | 8.76 | 215.95 |
| IS1009a | 4→4 | 33.03 | 10.93 | 15.15 | 6.95 | 356.34 |
| TS3003a-clip | 4→1 | 58.40 | 4.23 | 50.10 | 4.07 | 252.55 |
| TS3003a | 4→2 | 49.26 | 8.63 | 34.60 | 6.03 | 416.30 |
| mix2 | 2→1 | 57.56 | 13.73 | 14.09 | 29.74 | 127.36 |
| mix3 | 3→1 | 90.15 | 8.73 | 26.50 | 54.92 | 155.93 |
| mix5 | 5→3 | 61.68 | 17.03 | 22.22 | 22.43 | 163.50 |
| mix6 | 6→2 | 92.91 | 9.44 | 31.40 | 52.07 | 156.15 |
| mix7 | 7→2 | 83.44 | 10.44 | 15.56 | 57.44 | 165.62 |
| mix8 | 8→1 | 102.29 | 13.72 | 17.06 | 71.51 | 177.51 |
| mix9 | 9→2 | 91.65 | 10.12 | 16.77 | 64.76 | 188.70 |
| Excerpts | 1/4 | 51.98 | 12.30 | 24.68 | 14.99 | 103.49 |
| Full AMI | 3/4 | 42.89 | 10.36 | 23.74 | 8.79 | 355.38 |
| Synthetic | 0/7 | 87.36 | 11.71 | 19.97 | 55.69 | 167.38 |
| Excerpts + mixes | 1/11 | 66.47 | 12.06 | 22.75 | 31.66 | 125.92 |
| Full + mixes | 3/11 | 45.81 | 10.45 | 23.49 | 11.87 | 329.30 |
