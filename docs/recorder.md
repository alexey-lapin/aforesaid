# The recorder

It notices a call, records you and the other people as separate tracks, and stops
when the call ends. What happens next is in [transcripts.md](transcripts.md).

## Build and try

```
scripts/build.sh              # makes build/Aforesaid.app and the command build/aforesaid
build/aforesaid launch        # starts Aforesaid in the menu bar
build/aforesaid doctor        # asks for permissions and tests them with a silent sound
scripts/test-recorder.sh      # records fake calls and checks the results (build probe/ first)
```

Without a certificate, macOS sees every rebuild as a new app and asks for both permissions again. Set `SIGN_IDENTITY` to
avoid that.

## Recording rules

1. **Call apps are data,** in [one list](#call-apps) to which the user can add. Nothing starts by itself until the user has chosen an app and
   switched automatic recording on. Then **start** when the app shows its sign of a call: a system power assertion that lasts as long as the call,
   or, where none is known, the microphone and sound in use in three checks, one a second. Neither needs a permission. Notify, and offer
   stop-and-delete. A recording started by hand outside a call takes the chosen apps, or one the user names.
2. **Tap only the call app.** Never fall back silently to all system audio. Look for the app's processes again when they
   change, since a new helper process is not picked up automatically.
3. **Stop** when the assertion is gone after a grace period. A new assertion ID means a new call, so start a new
   recording at once, except in the first ten seconds, when Teams may hold two for one call. Apps without an assertion may release the microphone
   on mute, so either direction keeps their call going. After 5 minutes of only one we warn, after 30 the recording stops. If
   another call waits, 3 seconds without the signal are enough. Sleep ends a recording; a call still there after waking gets a new one, if its app may be recorded by itself.
4. **Unknown is not stopped.** A failed process query never ends a recording.
5. **Long silence is a warning.** If the remote track is all zeros while the call app is playing sound, say so during the
   call. Silence alone never restarts the recording.
6. **One clock.** Every buffer's host time is checked against the sample count. The log keeps a time anchor wherever they differ by
   more than 4 ms, and every gap. Every restart or device change counts as a gap, however short. Hex's tap callback
   discards the timestamp, so this must be added.
7. **Open the microphone before the app tap.** With the opposite order, a Bluetooth headset can leave the tap empty.
8. **Stopping never blocks the next recording.** Mixing and transcription run in the background.
9. **Write `recording.json` before recording starts,** so a crash never leaves audio that nothing can find.
10. The original sound is deleted after 7 days and the merged one after 30, but only if there is a transcript. Transcripts stay.

The bugs behind them are in [lessons.md](lessons.md).

## Call apps

Everything the recorder knows about apps is in `Sources/AforesaidCore/CallApp.swift`. Nothing else in the code names one. The list begins with what is
part of macOS and cannot be added. All others are added by the user, in the same way. None is chosen at first, because calls are often
private and other people may have to agree. An app you add is chosen by that.

There are two ways to notice a call. A new app needs no code; one with a surer sign than sound gets a line in `CallApp.signals`.

| Way | Used for |
|---|---|
| `audio`: microphone and sound in use at the same time in 3 checks, one a second | every app without a line of its own, and iPhone or FaceTime (`iphone`) |
| `marker`: a power marker with a certain text, a new one for each call | Teams, "Call in progress" |

- iPhone calls taken on the Mac run in macOS's `avconferenced`, shared with FaceTime. macOS does not say whose call it is, so
  they are one entry. Meeting Transcriber measured this; we have not tried a real call yet.
- Without markers, two calls less than 15 seconds apart become one recording, and a long hold may look like the end.
- A browser is recorded with the sound of all its tabs, and a video that plays after the call keeps the recording going.
- If such an app uses only the microphone or only the speakers, you get a warning after 5 minutes, and the recording stops after 30.
- One recording runs at a time. If a second app is in a call too, you get a notification. It is recorded about 3 seconds after the
  first call ends, if its app may be recorded by itself.
- `aforesaid start` outside a call records your microphone and the apps you chose. Any other
  is left out even while it is in a call. `--app ID`, or "Record … Call" in the menu and on the page, picks it anyway. Sound from any other app, such as a video in a browser, is not recorded.
- When the Mac goes to sleep, the recording ends. If the call is still there after waking, a new one begins, unless automatic recording is off for it.
- `aforesaid auto off` lasts until you turn it on again. `aforesaid auto off --until-tomorrow` only pauses it, and tomorrow it is as before.
- `probe/callwatch.swift` shows what a call looks like to macOS, without recording anything.

## Files

Everything is in `~/Library/Application Support/Aforesaid`, or in `AFORESAID_HOME` if it is set. Each recording has a folder in `recordings`. These are
the sound files; [storage.md](storage.md) has all of them:

- `recording.json`: title, times, state and problems. It is written before any audio.
- `mic-01.caf`, `remote-01.caf`: you and the others, 16-bit, one channel. Every device change or pause starts a new number.
- `timing.jsonl`: where each file belongs in time (`anchor`), what is missing (`gap`), and device changes and warnings.
- `merged.m4a`: both sides in one file for listening. It can be made again while the originals are there, see [web.md](web.md#sound).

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
- `aforesaid play`.
