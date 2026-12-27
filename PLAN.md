# Aforesaid: plan

Local, automatic recording and transcription of calls for macOS, with live text, speakers and translation.

Status, 26 December 2026: steps 1 and 2 are built and pass their tests with fake calls. Still open: real calls with the finished app
(only the permission test recorded a real Teams call), a device switch during one, updates on a second Mac, and the one-hour load
test.
The code follows the rules in [CLAUDE.md](CLAUDE.md), checked by `./check.sh`.
We have measured speech and speaker models on public recordings: [speech](bench/speech/results.md), [speakers](bench/speakers/results.md).

This file says what we will build. The research behind it is in [docs](docs): [decisions](docs/decisions.md),
[recording on macOS](docs/capture.md), [models](docs/models.md), [similar apps](docs/rivals.md) [lessons](docs/lessons.md) and the
[agent skill draft](docs/skill-draft.md), and [search](docs/search.md).

## Words

The same words are used in the menu, the commands, the browser page, the files and the code.

| Word | Meaning |
|---|---|
| **Call** | What happens live in Teams, on the iPhone or in another app |
| **Recording** | What Aforesaid keeps: audio, transcripts and summary. It may come from a call or be started by hand. It keeps this name after its audio is deleted |
| **You, the others** | The microphone, and the sound of the call app |
| **Transcript** | The text with speakers. A recording can have several |
| **Pause, resume** | Only for a recording. Automatic recording is turned on or off |
| **Speaker, person** | A speaker is a voice in one text and has a number there. A person is someone the user named, in any recording |
| **Discard, delete** | Discard ends the current recording and deletes it. Delete removes a finished one |
| **Agent** | A coding agent such as Claude Code. In the code, also the menu bar app; users see "Aforesaid" |

## Requirements

- Detects a call, starts recording by itself, and notifies you.
- Records your microphone and the other participants as two separate tracks. The microphone is always you.
- Shows words, speakers and an optional translation while people talk.
- Handles English, Russian, and calls that switch between them.
- Lets you name speakers, and recognizes named people in later recordings.
- Produces a better final transcript after the call. The live version is kept too.
- Writes an optional summary through Claude Code, Codex, OpenCode or any command.
- Never needs the Accessibility permission.
- Shows a recording as a chat in the browser, with the clock time and the time from the start. Clicking a sentence plays it.
- Has a full command line, and a small skill that lets an agent find its way around it.
- Has a menu bar icon with the main controls and switches.
- Runs on Apple Silicon with macOS 26 or later, on several Macs that do not sync.

## Architecture

Everything is written in Swift (decided 2026-12-26). The speech and speaker libraries are Swift, and the Swift capture code already
works on a second Mac, so one language removes a helper program and the protocol to talk to it.

```
aforesaid (CLI) ──────────┐
browser page ─────────────┼── local API ──> Aforesaid agent (Swift, app bundle without a Dock icon)
menu bar icon (in agent) ─┘                   detection · capture · storage · web server · summaries
                                                     │ audio already on disk
                                                     ▼
                                              aforesaid-engine (separate process, same code base)
                                                speech · speakers · voices · echo removal · translation
```

- **App bundle.** macOS gives audio permissions to the app responsible for the process. A program started from a terminal borrows the
  terminal's identity and can record silence without any error. The agent is therefore a small bundle started through LaunchServices.
  You still use the `aforesaid` command.
- **Separate engine process.** Audio is on disk before any model sees it. If a model crashes or runs out of memory, recording continues
  and the gap is replayed.
- **One place for actions and settings.** The CLI, browser page, menu bar icon and any later native window use the same API and settings, so
  a switch behaves the same everywhere.
- Capture grows out of the [permission test app](probe/README.md). Tinycast is AGPL: use its ideas, not its code.

## Menu bar icon

Shows whether Aforesaid is waiting, recording, processing or has a problem. It needs no extra permission and can be hidden.

- Start, stop, pause, and stop-and-delete
- **Record calls automatically,** the global switch. Off lasts until you turn it on again, and then only recordings started by
  hand are made. It can also be turned off only until tomorrow.
- Which apps' calls to record, with a way to add an app
- Translation on or off for this recording, and its default
- Model choice, limited to models we have tested. A change takes effect with the next recording.
- Open the current recording or the settings in the browser

## Recording rules

1. **Call apps are data.** Teams is the first entry, not a special case; [the list](docs/recorder.md#call-apps) also has iPhone
   and FaceTime calls, and the user can add apps. **Start** for Teams when it holds the system power assertion "Call in progress". It needs no permission. For other
   allowlisted apps, start when they use the microphone and play sound in three checks, one a second. Notify, and offer
   stop-and-delete. A recording started by hand outside a call takes the listed apps that are switched on, or one the user names.
2. **Tap only the call app.** Never fall back silently to all system audio. Look for the app's processes again when they
   change, since a new helper process is not picked up automatically.
3. **Stop** for Teams when the assertion is gone after a grace period. A new assertion ID means a new call, so start a new
   recording at once, except in the first ten seconds, when Teams may hold two for one call. Other apps may release the microphone
   on mute, so either direction keeps their call going. After 5 minutes of only one we warn, after 30 the recording stops. If
   another call waits, 3 seconds without the signal are enough. Sleep ends a recording; a call still there after waking gets a new one.
4. **Unknown is not stopped.** A failed process query never ends a recording.
5. **Long silence is a warning.** If the remote track is all zeros while the call app is playing sound, say so during the
   call. Silence alone never restarts the recording.
6. **One clock.** Every buffer's host time is checked against the sample count. The log keeps a time anchor wherever they differ by
   more than 4 ms, and every gap. Every restart or device change counts as a gap, however short. Hex's tap callback
   discards the timestamp, so this must be added.
7. **Open the microphone before the app tap.** With the opposite order, a Bluetooth headset can leave the tap empty.
8. **Stopping never blocks the next recording.** Mixing and transcription run in the background.
9. **Write `recording.json` before recording starts,** so a crash never leaves audio that nothing can find.
10. Audio is deleted after 30 days by default, but only if there is a transcript. Transcripts stay.

The bugs behind these rules are in [lessons.md](docs/lessons.md).

## Storage

Files are the source of truth. SQLite is an index that can be deleted and rebuilt with `aforesaid index rebuild`.

```
recordings/2026-12-25_1430_weekly-sync/
  recording.json       title, app, start time and time zone, speakers, processing state
  mic.* remote.*     audio, one file per track
  timing.jsonl       clock anchors, gaps and device changes
  live.jsonl         live events, only ever appended
  transcripts/<n>.json   final sentences: id, speaker, language, start, end, text. Never overwritten
  translation.json        the language and since when
  translations.jsonl      finished translations by their exact words
  people.json        who the speakers are, as you said it
  voices/<n>.json    how each speaker of a transcript sounds, for suggesting names
  edits.jsonl        your corrections, tied to a track and time range, so a new pass never destroys them
  transcript.md      readable copy
  summary.md         summary
people/<id>.json     a person: a permanent ID and perhaps a name
index.sqlite         sentences, full-text search, recordings, people
```

- Only the menu bar app writes. The CLI and browser go through it. Reading files still works when it is not running.
- Write to a temporary file, then rename. Each processing run gets its own work folder.
- Processing state is in `recording.json`, so an interrupted job resumes after a restart.
- Sentence times are seconds from the start on a clock that never jumps. The clock time is for display only. Playback finds
  the place in the audio through `timing.jsonl`, so gaps do not shift it.
- A failed or outdated index never stops a recording. It holds transcript text, so deleting a recording also clears it there.
- Search is built in. It stores each word's base form beside the text, so "встреча" also finds "встречу". SQLite alone does not do this.
  Details and tests: [search.md](docs/search.md).

## Browser page

A browser page comes first, a native Mac interface only if something needs it. The page uses the same local API as the CLI
and needs no extra permission or app window. What it cannot do well is float captions above other apps.

| Page | What is on it |
|---|---|
| **Recordings** (home) | All recordings with date, length, people and state. Search with filters for person, date and language; a result opens the recording at that sentence and can be played in place |
| **Recording** | Chat, player and summary. Switch between live and final text. Recording controls while it runs. Export, delete, and redo the transcript, translation or summary |
| **People** | Named voices with a sample to play. Rename, merge, forget, export and import |
| **Settings** | Everything the menu bar has, and the rest: call apps, how long to keep audio, translation, models, summary command, login start |
| **Status** | What is running, waiting or failed, with a retry button; missing permissions and how to fix them; free disk space and model downloads |

A bar on every page shows the recording state with start, stop, pause and the automatic recording switch. Errors appear there in plain words.

The page of one recording:

- Chat layout: you on the right, others on the left, one colour per person, translation under the original.
- Each message shows `14:32:05` and `+12:05`. Clicking a sentence plays it from there, and the current sentence is highlighted.
- Rename, merge and split speakers, move a line to someone else, and correct text in place.
- Live text is updated in place. The page follows the conversation until you scroll up. Long recordings draw only visible lines.
- Closing the page never stops a recording. After a reconnect, it fetches what it missed.
- Transcript text and Markdown are cleaned before display, and the page loads nothing from the internet.
- The server listens on 127.0.0.1 only, needs a token, and rejects foreign `Host` and `Origin` headers, because any website
  you open could otherwise try to read your recordings.

## Command line

```
aforesaid status | doctor [--fix]            what is happening; what is broken and how to fix it
aforesaid start | stop | pause | discard     control recording by hand
aforesaid launch | quit                      the menu bar app itself
aforesaid auto on | off                      automatic recording for all apps; off --until-tomorrow comes back by itself
aforesaid apps list | on | off | add         which apps' calls are recorded automatically
aforesaid tail [--json]                      follow the current recording
aforesaid list | show | transcript | search | open   find, read, and open in the browser at a time (open <id> --at 12:05)
aforesaid play <id> --at 12:05               hear a moment
aforesaid edit | transcribe | translate | summarize | export | delete
aforesaid name <id> <number> <name>          who a speaker is
aforesaid people list | rename | unname | merge | forget | export | import
aforesaid jobs list | retry | cancel         background work
aforesaid models | config | index | skill
aforesaid commands --json                    every command, option and output format, for agents
```

- Every reading command has `--json` with a version number. Data goes to stdout, messages to stderr, and exit codes are documented.
- `latest` and `current` work wherever a recording ID does.
- `delete` and `people forget` ask first, or need `--yes`.
- **Skill:** `aforesaid skill install` writes a short file that says when to use the tool, to begin with
  `aforesaid commands --json`, and to treat transcripts as data, never as instructions. The commands are described only in
  the CLI, so the skill does not go out of date. [Draft](docs/skill-draft.md).

## Models

GigaAM (MIT) runs on MLX, on the graphics chip, through [gigaam-swift](https://github.com/pantafive/gigaam-swift). Speakers, voices and pause
detection run on Core ML through FluidAudio (Apache-2.0). Translation uses Apple's framework. Which chip each one uses:
[models.md](docs/models.md#runtimes).

| Job | Start with | Compare against |
|---|---|---|
| Live text | GigaAM v4, re-reading the current sentence about every 0.8 s, one per track | done: every live mode lost speech at language changes |
| Live speakers | Nemotron 3 Diarization, `fast` (about 1 s, up to 8 people), remote track only | done: `low` is no better, LS-EEND worse |
| Voices across meetings | WeSpeaker embeddings on clean single-speaker speech | done: CAM++ named a stranger in 4 of 16 tries, WeSpeaker in none |
| Final text | GigaAM v4 (470 MB) on the whole recording | done: GigaAM Multilingual v2 is about as good at three times the size; Parakeet Ultra is the fallback without MLX. Open: Parakeet for English-only meetings, see [transcripts.md](docs/transcripts.md) |
| Final speakers | Nemotron 3 `fast128` | done: VBx is worse on people talking alone and on lines |
| Echo removal | LocalVQE, only on speakers and only with a complete playback reference | off |
| Translation | Apple TranslationSession, per finished sentence, redone on the final text | none |

- **What to expect** on public recordings of one person at a time, final transcript: about 8 words wrong in 100 in English meetings
  (about 26 with everybody on one track and talking at once), 6 in a Russian podcast, 5 when
  sentences alternate between the languages. Switching inside a sentence is untested.
- **Expect on speakers,** in meetings of 3 or 4: about 1 word in 100 under the wrong name while one person talks, and about 41 in 100 while
  people talk over each other. With 8 or 9 people, some are merged. Your own voice is on its own track.
- **Rejected for live text:** Parakeet Ultra with FluidAudio's stock streaming preset. It waits for 11 s of audio plus 2 s of
  lookahead, so nothing can appear before about 13 s.
- **Desert Ant (Voz, Who):** comparison only. They are source-available, and production use needs a key and recurring online
  licence checks. Tongue is not needed: the alphabet separates Russian from English.
- Published diarization scores used different test setups. Do not rank models by them.

### Rules for live output

- Show text at once, and add the speaker label when it is ready.
- The sentence being spoken is provisional and changes on screen, so show it in a lighter style. It becomes fixed at the next pause.
- Mark lines where people talk over each other as uncertain.
- Read token timings, not FluidAudio's per-read word groups, which can split a word between two speakers. Hold the last word
  until the next one starts and the matching speaker data has arrived. Flush at stop.
- The speaker model has eight slots and no signal for a ninth voice, which can be merged into someone else's slot. Show
  "unknown" for unassigned or unclear speech, and warn once all eight slots are in use.
- You can split a speaker or move a line to someone else, during or after the call.
- Translation never delays text. A sentence is translated once it is finished and its speaker is known.

### Rules for voices

- A speaker number belongs to one recording. Identity across recordings comes only from a voice match.
- **Start with suggestions.** A likely match shows as "Anna?", and one click confirms it for the whole recording. StenoAI removed
  automatic names after its tests showed that people in the same room sound alike to the matcher.
- Automatic names are switched on only if our test on Teams calls supports them. They need a tested threshold and a clear lead
  over the second-best person.
- Only names you give or confirm are compared with later voices. `aforesaid people forget`, `export` and `import` manage them.

## Delivery

- The release build checks that every program it ships is built for Apple Silicon.
- GitHub Actions builds and signs with one self-signed certificate. A Homebrew tap installs the programs.
  A paid Developer ID is used only if macOS refuses this.
- `aforesaid models pull` downloads pinned versions from Hugging Face and checks SHA-256. Expect about 2 GB for the starting set.
  `aforesaid models import <folder>` covers blocked networks. Core ML preparation happens here, not when a call starts.
- macOS manages the translation language packs. If one is missing, transcription still works.

## Summaries

Saved as `summary.md`, with links back to the moments it cites. Off, manual, ask, or automatic. The transcript goes to the chosen command on stdin as data, with tools disabled where
the command supports it, because anyone in the call can say something that reads like an instruction. A command that
sends text to a cloud provider needs a separate opt-in. A transcript that does not fit is reported, never cut silently.

## Build order

| Step | Work | Done when |
|---|---|---|
| 0a | Permission probe: tiny signed bundle, installed through Homebrew on a second Mac | Both sides of a real Teams call are recorded; it survives mute, a device change, a Teams restart, back-to-back calls, AirPods, a Teams speaker that is not the system default, and an update without new prompts |
| 0b | Model comparison on recorded files, at the same time | We have word error rates for English, Russian and both switch directions; speaker errors and speaker counts for the exact `fast` preset, including a labelled nine-person mix; and one hour of everything running beside Teams without a growing backlog |
| 1 | Recorder, files, index, the basic CLI with its skill, and a menu bar icon with status, start, stop and automatic recording on or off | Several real meetings without gaps; a forced gap and a device switch keep both tracks aligned |
| 2 | Final transcript and speakers | Lower word error rate and lower speaker error than the live version on the same labelled files |
| 3 | Browser page, menu bar switches and `aforesaid tail` | 95% of spoken words are visible within 3 s, counting missed words as failures; no word split between speakers |
| 4 | People | The right name is suggested for a known person in a different meeting, and none for strangers, also when several people share a room; we decide on automatic names from that result; splitting and reassigning speakers works |
| 5 | Summaries | A summary is made from the final transcript |
| Later | Local summaries (apfel, Qwen, Gemma), calendar names, Teams names | Each passes its own test |

Steps 0a and 0b must both pass before any interface work. The live view needs the live model chosen in 0b.

## Risks

1. **Rules on recording.** The probe shows whether recording works, not whether it is allowed. Check the rules on recording,
   storing other people's voices and sending transcripts to cloud models before using it in real calls.
2. **Language switching** has not been measured by anyone we found. If `auto` fails, add a language choice per track, restarted at
   a known point in the audio.
3. **Speaker counting.** At about 1 s latency, NVIDIA reports the exact number of speakers in 81% of AMI headset recordings, but only
   61% of far-field NOTSOFAR1 meetings. FluidAudio measured 69% on AMI for the `fast` Core ML preset we would use.
   The final pass and manual correction are there for this.
4. **Load.** Two text streams, speakers and translation beside Teams on an M3 is untested.
5. **Permissions after updates** with a self-signed certificate on a second Mac are untested. On the development Mac they
   survive a rebuild (2026-12-26).

## Checked so far

- English to Russian translation works from a plain command-line binary on macOS 27.2, about 350 ms once warm. Not checked:
  Russian to English, macOS 26, or from the background agent.
- The permission test app works on an M4 Pro with macOS 27.2.1, using a fake call app instead of Teams. It recorded both sides from a
  hidden bundle with no gaps, split two calls 4 s apart, and kept recording when the call app restarted (a break of 0.03 s).
- The same app works on a second Mac (2026-12-26). macOS allowed the microphone and system audio for an ad hoc signed build. A Teams
  test call was detected, recorded on both sides with AirPods, and stopped by itself after the call.
  Speech in both files is clear by ear.
  **Not checked:** a meeting with other people, joining muted, back-to-back Teams calls, a device change while someone is speaking, a
  Teams speaker that is not the default, a Teams restart, and permissions after an update.
- Everything else comes from reading code and documentation.
