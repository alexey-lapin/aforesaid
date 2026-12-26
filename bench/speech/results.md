# Speech-to-text results, 26 December 2026

Measured on an M4 Pro with macOS 27.2. Words wrong out of 100, lower is better. The range is where the true value probably lies (95%).

## Final transcript

| Model | English read | English meetings | Russian read | Russian podcast | Russian devices | Mixed |
|---|---|---|---|---|---|---|
| **GigaAM v4** | 6.6 (5.2-8.1) | 7.8 (6.5-9.4) | 3.2 (2.4-4.2) | 5.6 (4.8-6.6) | 10.9 (9.4-12.4) | 5.0 (3.9-6.3) |
| GigaAM Multilingual v2, `ru-en` | 5.7 (4.4-7.1) | 7.9 (6.4-9.5) | 2.7 (2.0-3.5) | 5.0 (4.2-5.8) | 10.3 (8.9-11.8) | 4.4 (3.2-5.7) |
| Parakeet Ultra | 5.5 (4.2-6.9) | 10.5 (8.8-12.4) | 4.3 (3.4-5.3) | 7.2 (6.3-8.2) | 14.7 (13.0-16.6) | 6.0 (4.7-7.7) |
| Parakeet v3 | 5.7 (4.5-7.0) | 11.5 (9.7-13.5) | 5.8 (4.6-7.2) | 8.3 (7.5-9.4) | 14.7 (13.1-16.6) | 9.2 (7.0-11.7) |
| Nemotron Unified, `auto` | 6.0 (4.8-7.4) | 9.8 (8.3-11.5) | 7.5 (5.9-9.3) | 13.9 (11.1-17.3) | 21.7 (18.2-25.4) | 25.2 (21.2-29.5) |
| Whisper large-v3-turbo | 5.5 (4.2-6.8) | 16.4 (14.5-18.3) | 4.4 (3.4-5.5) | 7.7 (6.7-8.8) | 19.8 (14.5-30.1) | 52.2 (40.7-65.0) |

The two GigaAM models are too close to separate here. On the mixed set, Whisper translated some sentences instead of writing them down.

## Live text

| Method | English meetings | Russian podcast | Mixed | Shown words changed later, per 100 (podcast) |
|---|---|---|---|---|
| **GigaAM v4, re-reading the sentence** | 8.6 (7.2-10.0) | 6.8 (5.8-7.9) | **5.2 (4.1-6.5)** | about 54 |
| GigaAM v4, live mode, 640 ms lookahead | 9.1 (7.7-10.5) | 6.5 (5.5-7.6) | 24.5 (20.3-28.7) | 15 |
| GigaAM Multilingual v2, live mode | 9.2 (7.9-10.6) | 6.0 (5.1-7.0) | 54.4 (49.2-59.8) | not measured |
| Nemotron 3.5, 1120 ms | 16.6 (14.8-18.6) | 12.2 (10.8-13.7) | 19.8 (16.6-23.3) | not measured |
| Nemotron Unified, `70_7_7` | 10.0 (8.5-11.7) | 17.4 (13.6-22.2) | 28.7 (25.2-32.7) | 22 |

**Live modes lose speech when the language changes.** GigaAM Multilingual v2 missed 52% of the mixed words live and 0.5% with the whole
recording.

**Re-reading** decodes the current sentence again every 0.77 s with the final model. It closes the sentence after about half a second
without speech, or cuts it at the quietest point after 15 s. Each sentence starts without a remembered language. It ran at 18 to 31 times
real time. Its cost is that words in the sentence being spoken change on screen. The "54" was measured on the first 22 podcast files.

## Speed

Times real time: GigaAM v4 161 to 208, Parakeet Ultra 117 to 193, Nemotron Unified 65 to 172, GigaAM Multilingual v2 71 to 100, Whisper
turbo 6 to 19. Other tests ran during part of this, so treat them as rough.

## What this does not show

- **Switching inside a sentence.** The mixed files join separate sentences from different readers.
- **Real Teams calls,** with their audio compression.
- **Everything at once:** two tracks, speakers and translation for an hour beside Teams on an M3.
- **Memory.** The program's own figure leaves out graphics memory. GigaAM's Swift package says Multilingual v2 needs about 5 GB.
- **How soon a word appears** after it is spoken.
