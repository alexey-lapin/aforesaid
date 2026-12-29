# Aforesaid

Records calls on this Mac and makes transcripts, all locally. `AGENTS.md` is a link to this file.

## Read first

- Naming anything, in the code or on screen: [docs/words.md](docs/words.md) is binding. A **call** is live, a **recording** is kept.
- Adding or changing a file of a recording: [docs/storage.md](docs/storage.md).
- Touching sound, devices or call detection: [docs/capture.md](docs/capture.md), then [docs/recorder.md](docs/recorder.md).
- Touching models, the engine or transcripts: [docs/transcripts.md](docs/transcripts.md).
- Touching the browser page, its access or the local server: [docs/web.md](docs/web.md).
- Changing the version, packaging or the workflows: [docs/release.md](docs/release.md).
- Wondering why something is the way it is, or about to undo it: [docs/decisions.md](docs/decisions.md).
- Adding a feature that other apps have: [docs/lessons.md](docs/lessons.md).

[docs/plan.md](docs/plan.md) is the original intent. Leave it as it is; what changes goes into the documents above.

## Where code goes

| Part | Holds | Stays out |
|---|---|---|
| `AforesaidCore` | Decisions and file formats, as plain values | Sound, interface, models |
| `AforesaidAgent` | The menu bar app: detection, recording, queue, local API | Speech models |
| `aforesaid` | Command line: reads files, asks the app to change things | Its own decisions |
| `web/` | The browser page: shows and passes on | Decisions the app makes; anything from the internet |
| `engine/` | One process per transcript: models and nothing else | Knowledge of calls or settings |

- Only the app writes recordings. The engine writes a candidate, and the app checks and publishes it.
- `Controller` decides, `Jobs` queues. The menu, the API and the browser page only show and pass on.
- A call app is data in `CallApp.builtIn`. New code is for a new kind of signal.
- Whatever comes from macOS enters the controller through `Mac`, so that a test can replace it.
- Use concrete types. A protocol or layer earns its place when a second real user of it exists, or a test needs to step in.

## Rules

1. **Recording goes first.** It works without models, network, server or engine, and a failure there never stops it.
2. **The audio thread only copies.** Everything reached from `SampleRing.put` runs without locks, memory allocation, files, logs or waking
   other threads. `putNeverAllocates` guards the memory part; the rest needs your eyes.
3. **One owner per state.** Interface and decisions are on the main actor. Recording devices and writing sound can block, so each is an actor
   on its own `DispatchSerialQueue`. `assumeIsolated` is only for callbacks that the system delivers on that same queue. Callbacks that may arrive on
   any thread are marked `@Sendable` and hop to their owner with plain values.
4. **A pause or stop counts from the click.** `Wishes` holds that moment, and no later sound is kept.
5. **After waiting, look again.** A late answer names its recording and job, and is dropped if they have changed.
6. **The original is safe before anything is made from it.** Save the recording, then queue its transcript, in one step. Files are replaced
   whole. Finished transcripts are never changed.
7. **No backward compatibility** until 1.0. Change a format and delete the old path: no migrations, fallbacks, version fields or notes
   about earlier states. Ask before deleting real recordings, and before a change after which existing ones could not be read.
8. **Errors have a place.** Tell the user, keep the state so it can be tried again, or log it with `attempt`. `try?` is for questions where
   "no" is a fine answer, and for cleaning up. Saving and deleting are neither.
9. **Logs hold no content.** Kinds, counts and times only: no names, titles, file names, tokens or transcript text. The same goes for test
   data and commits. `timing.jsonl` is not a log but part of the recording.
10. **A fixed bug leaves a test** that failed before the fix. What the app decides is tested through the real `Controller` with `Desk`, the
    parts below it directly.
11. **Models and libraries are pinned**, models also by checksum. npm packages may run no install scripts. After changing one, run `engine/check.py MODELS_DIR`, also with `--live` and `--parakeet`, and compare with
    docs/transcripts.md.

## Before a commit

`scripts/check.sh` passes (`--fix` formats first). It takes seconds, starts no app and needs no permission.

After changing sound, detection, processes or start-up, also test the built app. First see with `build/aforesaid status` that nothing is
being recorded, then `build/aforesaid quit`, `scripts/build.sh`, and:

- `scripts/test-recorder.sh`: a minute, plays and records fake calls. Needs `probe/build.sh` once.
- `scripts/test-page.sh`: seconds, plays a recording in a real browser. Also after changing `web/` or the server, and then `npm run test:browser`
  in `web/` as well.
- `scripts/test-live.sh MODELS_DIR`: a minute, records a fake call with real speech and follows its live text. Needs `probe/build.sh fake` once.
- `scripts/test-transcripts.sh MODELS_DIR`: runs the speech models, one at a time so that the Mac stays quiet.

Finish with `build/aforesaid launch`. Say which of these were not run. A passing fake call says nothing about a real one.

Ask before creating anything on GitHub, and before anything that needs a new macOS permission.
