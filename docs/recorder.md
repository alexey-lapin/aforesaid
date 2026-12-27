# The recorder

Step 1 of the [plan](../PLAN.md): it notices a call, records you and the other people as separate tracks, and stops
when the call ends. What happens next is in [transcripts.md](transcripts.md).

## Build and try

```
./build.sh                    # makes build/Aforesaid.app and the command build/aforesaid
build/aforesaid launch        # starts Aforesaid in the menu bar
build/aforesaid doctor        # asks for permissions and tests them with a silent sound
./test-recorder.sh            # records fake calls and checks the results (build probe/ first)
```

Without a certificate, macOS sees every rebuild as a new app and asks for both permissions again. Set `SIGN_IDENTITY` to
avoid that.

## Call apps

Everything the recorder knows about an app is one entry in `Sources/AforesaidCore/CallApp.swift`: its name, the programs that
carry its sound, how a call is noticed, and whether it is recorded without asking. Nothing else in the code names an app.

| Entry | A call is noticed by | Automatic at first |
|---|---|---|
| Teams | the power marker "Call in progress", a new one for each call | yes |
| iPhone or FaceTime (`iphone`) | microphone and sound in use at the same time in 3 checks, one a second | no: often private, and other people may have to agree |
| Added by you | the same as iPhone | yes |

- iPhone calls taken on the Mac run in macOS's `avconferenced`, shared with FaceTime. macOS does not say whose call it is, so
  they are one entry. Meeting Transcriber measured this; we have not tried a real call yet.
- Without markers, two calls less than 15 seconds apart become one recording, and a long hold may look like the end.
- Do not add a browser yet: a video that plays after the call would keep the recording going.
- If such an app uses only the microphone or only the speakers, you get a warning after 5 minutes, and the recording stops after 30.
- One recording runs at a time. If a second app is in a call too, you get a notification. It is recorded about 3 seconds after the
  first call ends.
- `aforesaid start` outside a call records your microphone and the listed apps that are on. An app that is off
  is left out even while it is in a call. `--app ID`, or "Record … Call" in the menu, picks it anyway. Sound from any other app, such as a video in a browser, is not recorded.
- When the Mac goes to sleep, the recording ends. If the call is still there after waking, a new one begins.
- `aforesaid auto off` lasts until you turn it on again. `aforesaid auto off --until-tomorrow` comes back by itself.
- `probe/callwatch.swift` shows what a call looks like to macOS, without recording anything.

## Files

Everything is in `~/Library/Application Support/Aforesaid`, or in `AFORESAID_HOME` if it is set. Each recording has a folder in `recordings`:

- `recording.json`: title, times, state and problems. It is written before any audio.
- `mic-01.caf`, `remote-01.caf`: you and the others, 16-bit, one channel. Every device change or pause starts a new number.
- `timing.jsonl`: where each file belongs in time (`anchor`), what is missing (`gap`), and device changes and warnings.
- `merged.m4a`: both sides in one file for listening. It can be made again while the originals are there, see [web.md](web.md#sound).
  Before 2026-12-27 it was `playback.m4a` with one channel, which is replaced when the new one is made.

## Deleting old sound

The two original tracks go after 7 days and the merged file after 30, or as set with `aforesaid config --keep-originals` and `--keep-merged`.
`aforesaid keep` and the Info tab exclude one recording. This cannot be undone, so `OldSound` is careful:

- **The merged file never goes before the originals.** They go only after its two voices were separated again and compared with the
  originals, ten times a second, and only if every original could be read. What this cannot notice is at `compareMerged`. The originals of an interrupted recording therefore stay as long as
  the merged file.
- It must find the same files due at 24 hourly looks in a row, while the Mac is awake and nothing is being recorded. A wrong date or a
  mistaken choice can be put right in that time. Every new choice starts the count again, also taking back "Keep".
- **One decision goes from the look to the deletion.** Right before deleting, everything is asked again: date, choice, count, and whether the
  files are still the ones that were compared.
- Only with a transcript that can be read, is complete and has words. Not within 12 hours of someone listening.
- Only files named in `timing.jsonl`, and the merged file. Originals you put back later stay.
- **Until `recording.json` says that the sound is gone, nothing is gone.** The files first move to a hidden folder inside the recording. After
  a crash or an error, `settleDeletion` puts them all back, at the start of the app and before anything else is cleaned up.
- If `settings.json` is lost or has no valid period although there are recordings, also while the app runs, all sound is kept until you choose again.

## Code

Which part holds what, and the rules, are in [CLAUDE.md](../CLAUDE.md). How sound travels: the audio thread copies it into a
`SampleRing` with room for up to half a minute; ten times a second `TrackWriter` moves it to disk and notes in `timing.jsonl` where it belongs;
`Recorder` opens and closes devices and watches for silence; `Controller` only sees its snapshot.

To see afterwards what the app did (no names or content are logged):

```
/usr/bin/log show --last 1d --info --predicate 'subsystem == "app.aforesaid"'
```

## Not built yet

- The settings for one app, such as the grace period, can only be changed in `settings.json`.
- `search`, `play` and the search index. The browser page has [its own document](web.md).
