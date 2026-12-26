# Similar apps

Checked on 2026-12-25 from READMEs, documentation, press and some source code. Nothing was installed or run.
"Not found" means we did not see it, not that it is missing. Bugs we learn from are in [lessons.md](lessons.md).

## Closest to us

| App | Licence, price | Already does | Not found, or a limit |
|---|---|---|---|
| [Meeting Transcriber](https://github.com/pasrom/meeting-transcriber) | MIT | Records Teams automatically, two tracks, live captions, live JSONL file, names from remembered voices during the call, final pass, Claude CLI summaries, local API, Homebrew | Live translation. In the live file, unknown voices stay "Remote" |
| [TranscribeX Pro](https://www.transcribex.io/) | $39 once | Live text, live names from voice profiles, live Apple translation, second pass, Teams detection | Advises choosing the language yourself for mixed recordings. No live terminal output found |
| [Stenografista](https://github.com/pantafive/stenografista) | MIT | Call detection, two tracks, GigaAM for Russian, remembered voices, local summaries, agent access, 30-day audio deletion | Live text, translation. Asks before each recording |
| [Letopis](https://letopisapp.com/) | Free for personal use | "Mixed speech" mode including English and Russian, remembered voices, CLI, agent server. Also a buffer that keeps speech from before you accept a recording | Live text not mentioned. No translation, by design |
| [XSpeak](https://xspeak.app/) | Paid, from $3.99 | Live text, speakers and translation, remembered voices | A store review asks for Russian |
| [MacWhisper 16](https://9to5mac.com/2026/11/27/macwhisper-now-remembers-speakers-voices-across-recordings/) | Paid | Live transcript, 8 speakers, remembered voices | Automatic names arrive after a live meeting ends |
| [LeLuca](https://apps.apple.com/us/app/leluca-meeting-transcription/id6790092100?mt=12) | Free | Call detection, captions that follow a language switch, Apple translation | Names only Chinese and English for switching. Voice memory not mentioned |

## Also useful

| Project | Licence | Worth looking at |
|---|---|---|
| [amanu](https://github.com/gsamat/amanu) | MIT | Crash-safe recording, permissions, a folder per meeting, Claude and Codex summaries |
| [Hex](https://github.com/anomalyco/hex) | MIT | Rust capture, CLI, agent skill, read-only MCP server |
| [StenoAI](https://github.com/stenolabs/stenoai) | MIT | Automatic recording, instant live transcript refined later |
| [Muesli](https://github.com/Muesli-HQ/muesli) | MIT | CLI that describes itself with a `spec` command, agent plugins |
| [MacParakeet](https://github.com/moona3k/macparakeet) | GPL-3.0, ideas only | CLI with a machine-readable command catalogue, SQLite storage |
| [vo](https://github.com/k1LoW/vo) | MIT | Terminal transcription and translation. Runs one recognizer per language in parallel, and slow translations hold back later text |
| [Earshot](https://github.com/Bouliw/earshot) | MIT | Reads names from Teams captions, which needs Accessibility |
| Tinycast | AGPL, ideas only | Keeps the recognizer warm |

## Where we can still stand out

No app we found promises all of this together: a live call that switches between English and Russian, correct names while
people talk, and translation that never delays the text. We have not shown that we can do it either.

Common everywhere, so not a selling point: local processing, no bot, two tracks, live text, CLI, summaries, speaker labels.

**Two tests decide whether we are better.** Run the same labelled recordings through us, Meeting Transcriber and TranscribeX:

1. **Languages:** word errors per language and in the 10 s after each switch, missed words, delay to visible text, and
   whether translation goes the right way.
2. **Names:** confidently wrong names at the same share of correct names, with strangers and similar voices included.
   Labelling everyone "unknown" does not count as a win.
