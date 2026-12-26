# Lessons from similar apps

Real bugs from other projects, and the rule we take from each. MT is
[Meeting Transcriber](https://github.com/pasrom/meeting-transcriber) (MIT), MP is
[MacParakeet](https://github.com/moona3k/macparakeet) (GPL-3.0: ideas only, no code), and ST is
[Stenografista](https://github.com/pantafive/stenografista) (MIT). amanu, Hex, Muesli and StenoAI are also MIT.

## Recording

| What went wrong | Our rule |
|---|---|
| Teams audio was silent because the system audio permission was missing, with no error ([MT #79](https://github.com/pasrom/meeting-transcriber/issues/79)) | Test the permission by recording a known sound. Never trust a success code |
| With AirPods, an incoming Teams call gave an empty remote track. Tap first: 9 failures in 30 starts. Microphone first: 0 in 30 ([MT #693](https://github.com/pasrom/meeting-transcriber/issues/693)) | Open the microphone before the tap |
| When the default output device also had inputs, the "remote" track contained the microphone ([MT #803](https://github.com/pasrom/meeting-transcriber/issues/803)) | Read the tap's own buffer, and check that the tracks are not copies of each other |
| The remote side disappeared when Teams seemed to play to a different device from the system default ([MT #712](https://github.com/pasrom/meeting-transcriber/issues/712), cause suspected) | Test this case. Watch the device the app really uses |
| The tap died during a call and recorded pure zeros for the rest ([MT #672](https://github.com/pasrom/meeting-transcriber/issues/672), still open) | Warn when the remote track is all zeros while the app is playing. Limit rebuild attempts |
| A quiet call was mistaken for a broken tap, which was rebuilt again and again ([ST #35](https://github.com/pantafive/stenografista/issues/35)) | Silence alone never triggers a rebuild |
| The built-in microphone switched to three channels and became about 30 dB too quiet ([MT #1090](https://github.com/pasrom/meeting-transcriber/issues/1090)) | Watch the level and the channel layout, not only whether data arrives |
| The microphone took 21 minutes to start while the app looked as if it was recording ([MP #933](https://github.com/moona3k/macparakeet/issues/933)) | Show "recording" only after both the first real buffer and a file on disk exist |
| A silent track still made its file grow normally, so a check on file size saw nothing wrong ([amanu 010](https://github.com/gsamat/amanu/blob/master/.issues/010-a-silent-system-track-is-only-caught-at-setup.md)) | Check the sound, not the file size. Tell apart no data, pure zeros, quiet sound and mute |
| After AirPods connected mid-call, the tracks were half a second apart and a remote person was labelled as "me" ([amanu RCA 003](https://github.com/gsamat/amanu/blob/master/.issues/rca-003-a-route-change-doubled-the-far-end.md)) | Log every device change with the last and first valid times. Re-check the alignment after it |
| Gaps under a second were ignored, and after several restarts the tracks had drifted apart ([Hex #3926](https://github.com/anomalyco/hex/issues/3926)) | A known restart always counts as a gap, however short |
| A full disk could damage what was already recorded ([Muesli 0.8.8](https://github.com/Muesli-HQ/muesli/blob/main/docs/release-notes/0.8.8.md)) | Stop at the first write error, keep the playable part, and warn once |
| Echo removal failed because the reference arrived 1-9 ms after the echo ([MP #920](https://github.com/moona3k/macparakeet/issues/920)) | Read the reference slightly early, and measure how much echo was removed |

## Detecting calls

| What went wrong | Our rule |
|---|---|
| Two calls a few seconds apart became one recording ([MT #765](https://github.com/pasrom/meeting-transcriber/issues/765)) | Use the ID of the Teams "Call in progress" assertion |
| New Teams has another bundle ID, `com.microsoft.teams2` ([MT #84](https://github.com/pasrom/meeting-transcriber/issues/84)) | Keep app rules as data, and let `doctor` show what was seen and why it did not match |
| Recording continued because another program held the microphone ([ST #40](https://github.com/pantafive/stenografista/issues/40)) | Follow the call app, not the microphone in general |
| A call was missed because its sound came from a helper process, not the main app ([Muesli #577](https://github.com/Muesli-HQ/muesli/issues/577)) | Match the app and its own helpers, but not other apps with a similar name |
| One missed check reset the detection timer ([Hex #835](https://github.com/anomalyco/hex/issues/835)) | Short misses do not reset a possible call |

## People and speakers

| What went wrong | Our rule |
|---|---|
| Automatic names were removed: people sharing a room or microphone sounded alike, and no threshold or margin fixed it ([StenoAI](https://github.com/stenolabs/stenoai/blob/main/src/speaker_suggestions.py#L1-L30), tested on AMI) | Suggest names and let the user confirm, until our own test on Teams calls supports automatic names |
| Processing a meeting again renumbered the speakers and lost the user's corrections ([StenoAI](https://github.com/stenolabs/stenoai/blob/main/docs/superpowers/specs/2026-08-04-speaker-review-run-provenance-design.md#8-report-the-loss)) | Attach corrections to a track and time range, not to a speaker number. Show any that no longer fit |
| Several quick turns ended up as one person's line ([Hex #4137](https://github.com/anomalyco/hex/issues/4137)) | Assign speakers to words first, then build the chat bubbles |

## Processing and storage

| What went wrong | Our rule |
|---|---|
| Two runs of one job shared a folder, and one deleted the other's finished transcript ([MT #558](https://github.com/pasrom/meeting-transcriber/issues/558)) | One folder per run, one active run per meeting |
| Quitting during the summary lost the job, because the audio had been moved and the new path was not saved ([MT #726](https://github.com/pasrom/meeting-transcriber/issues/726)) | Save state before and after each step. Never drop a job because a file is missing |
| A crash before the session file was written left audio that nothing could find ([amanu 009](https://github.com/gsamat/amanu/blob/master/.issues/009-nothing-but-the-app-recovers-an-interrupted-session.md)) | Write the session file before recording starts. Look for unfinished meetings at every start |
| The CLI and the app could process the same meeting twice ([amanu 004](https://github.com/gsamat/amanu/blob/master/.issues/004-cli-and-app-race-for-the-same-session.md)) | Only the agent runs jobs |
| A failed meeting could not be retried ([Muesli #505](https://github.com/Muesli-HQ/muesli/issues/505)) | Retry any meeting with any model. Keep the old transcript until the new one is ready |
| One empty track failed the whole transcript ([MT #724](https://github.com/pasrom/meeting-transcriber/issues/724)) | Process each track separately and keep what works |
| The next meeting could not start for up to two minutes while the last one was mixed ([MP #1291](https://github.com/moona3k/macparakeet/issues/1291)) | Stopping never blocks starting |

## Interface and installation

| What went wrong | Our rule |
|---|---|
| The transcript view reopened the audio file on every redraw and slowed the whole Mac ([MP #1132](https://github.com/moona3k/macparakeet/issues/1132)) | One audio player per page. Draw only visible lines |
| After a Homebrew install the microphone did not work until quarantine was cleared; the cause was never confirmed ([MT #481](https://github.com/pasrom/meeting-transcriber/issues/481)) | `doctor` checks for quarantine. Test the real Homebrew install |
| An Apple Silicon release contained an Intel helper program ([StenoAI #209](https://github.com/stenolabs/stenoai/issues/209)) | The release build checks the architecture of every file it ships |
| "Stop watching" also threw away the current recording ([MT #84](https://github.com/pasrom/meeting-transcriber/issues/84)) | Stopping always keeps the audio. Only `discard` deletes |
