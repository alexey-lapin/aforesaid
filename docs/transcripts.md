# Transcripts

After each recording a separate program, `aforesaid-engine`, turns both tracks into text, finds
out who said what among the others, and ends. It needs no network: only `aforesaid models download` uses it, and the command for summaries, if you set one, may.

## How it works

1. **Place in time.** `Timeline` reads `timing.jsonl` and says where every sample belongs. Playback uses the same rules.
2. **Text.** GigaAM v4 reads each track on its own, only where its pause detector hears speech. The others can go to Parakeet Ultra instead,
   see [which model](#which-model-writes-the-others).
3. **Speakers.** Nemotron 3 `fast128` listens to the others' track in one go, so a speaker keeps a number across pauses.
4. **Lines.** One line per sentence. Your track is always "You". When people talk at once, a word stays with whoever was already
   talking, and the speaker gets a question mark. A line of yours that repeats the others is marked as a possible echo. Nothing is
   removed.
5. **Save.** The app checks the result and stores it as `transcripts/<n>.json`, never replacing an older one. `transcript.md` is
   a copy for reading.

Recording always goes first: when a call begins, the running transcript is dropped and made again later. A crash is tried once more.
A program that shows no progress for ten minutes is stopped. An interrupted recording is transcribed too, and marked as partial.

## Live text

While a recording runs, a second kind of engine run, `live`, follows its files as they grow. The recorder knows nothing about it.

1. **Read.** About every 0.8 s it reads file lengths, then `timing.jsonl` 50 ms later, because the recorder writes sound before its place
   in time. The other order could put new sound before a silence.
2. **Text.** `LiveTrack` decides. Each track is read again from the end of its last finished sentence, at most 20 s at once. A pause ends a
   sentence. Without a pause for 15 s it is divided at the longest silence between two words.
3. **Speakers.** Nemotron 3 `fast` answers after a second, `fast128` only after ten. Its numbers are the model's own. They need not match
   the final transcript. After an interruption the program counts from 1 again, so the app gives those speakers new numbers. Without this model everyone else is "Others".
4. **Keep.** The app adds a sentence to `live.jsonl` when its words are fixed, and again when its speaker is known; the later line with the same
   `id` counts. It passes every change on (see [web.md](web.md#live-text)). Live text never
   counts as a transcript: it does not allow deleting the sound.
5. **Late sound.** A silent track cannot be told from a late one, so silence is assumed and read again if sound arrives for it. Once the end
   is noted, the closed files are read whole. `engine/growing.py`
   checks both, and that what the microphone hears of the others is marked as an echo while they are still speaking. Each sentence also notes how much of it was really `heard`.
6. **End.** It ends by itself after the last words and is stopped after ten seconds. Discarding, quitting or the next call stops it at once.
   After a crash it goes on where the finished sentences and the sound for them end, three tries in all. The final transcript waits for it.

Measured with `engine/live.py` on the same clips as the [first test](../bench/speech/results.md), words wrong out of 100:

| | Live | First live test | Whole recording |
|---|---|---|---|
| Russian podcast, 25 clips | 9.0 | 9.3 | 8.0 |
| Russian and English, 12 clips | 5.1 | 4.5 | 4.5 |
| English meetings, 80 clips, your track | 10.6 | 9.8 | 8.9 |

How long a pause ends a sentence differs per track. One person hesitates, and pieces of a sentence are read badly: 700 ms gave 10.6 on your
track, 300 ms 12.2. With several people on one track short pauses are where they take turns: 300 ms gave 35.1, 700 ms 41.5 (`check.py --live`).

A meeting of 25 minutes, replayed with both tracks busy all the time, took 115 seconds, so live text works about 8% of the time. Memory stayed
at 1.3 to 1.4 GB, graphics included. In a fake call, words were on the page within a second, and finished sentences 1.5 s after they ended.
The first text came after 6 s, because the models are checked and loaded first. **Not measured:** a real call beside Teams, and battery use.

## Who the speakers are

Texts never change, so names are kept beside them (`People.swift`):

| File | Holds |
|---|---|
| `people/<id>.json` | A person: a permanent ID, perhaps a name, and voices from another Mac. Taking the name away keeps the person |
| `recordings/<id>/people.json` | What the user said, in this order: speaker 2 of transcript 1 is this person, or is not |
| `recordings/<id>/voices/<n>.json` | How each speaker of transcript n sounds, also those without a name |

- **A guess is never saved.** `WhoIsWho` works out names for the other texts of a recording each time they are read. A name is carried over
  if two speakers talk at the same times: at least 5 seconds, 90% of the time that both texts know, and half of everything either of them
  said. Less than that, or a second person named in any text for part of the same speech, only asks the user. So a correction counts
  everywhere at once, and one guess is never the reason for the next.
- The newest word of the user counts, by its place in the file and not by the clock. What was said about this very text counts most. "Not Tom"
  holds for every part of that speech until the user says Tom again.
- Changing a person needs their present ID. An ID from before a merge is only good for reading.
- Merging leaves a file that leads to the other person, so no recording has to be rewritten. Forgetting deletes the person first; a link that
  leads nowhere is ignored.

### Voices

After a transcript the engine takes up to ten seconds of each of the others, only from moments in which nobody else speaks, and at least five.
WeSpeaker turns them into 256 numbers. The microphone is never measured. The transcript is already complete then (`written`), so a crash, a hang
or a new call at this point costs only the suggestions.

- A voice **only ever asks**: "Tom?". It needs a likeness of 0.50 and must be 0.05 better than the next person (`VoiceMatch`). The newest
  three recordings of each named person are compared. A suggestion that nobody confirmed is never among them.
- Measured with `engine/voices.py`: 16 AMI meetings of four groups, ten minutes each, with our own speaker detection. All 59 voices got the
  right name when the person was known from one other meeting, and none got a name when their own person was taken out. That is 16 people
  tried again and again, not 59. The same person had 0.59 or more, others at most 0.43. These are headset recordings in English. Teams
  sound, Russian, and one person with two microphones are not measured.
- Forgetting a person deletes their voice from the recordings in which they had the name. `people.json` keeps the times at which they
  spoke, without saying who. A later transcript is compared with these times before its voices are saved, so the voice does not come back.
  A voice file that cannot be read is deleted whole. Voices of speakers whom nobody named stay with their recording, and go when it is
  deleted.
- `aforesaid people export` takes names and up to three voices of each person to another Mac, and nothing else. There they are kept in
  `people/<id>.json`, and voices heard on that Mac come first. The same ID or name is the same person. A name given there stays.
- To listen to a person, the People page plays the longest sentence of their newest recording during which nobody else
  speaks. That needs no measured voice.
- The two model files (15 MB) come from pyannote's Community-1, with WeSpeaker, by way of Fluid Inference, CC BY 4.0.

## Translation

macOS translates, on this Mac, one sentence at a time (`Translations`, in the app and not in the engine). Recording, live text and
transcripts never wait for it.

| File in the recording | Holds |
|---|---|
| `translation.json` | The language and from which second on, one entry for each change. `complete` is the transcript that is done |
| `translations.jsonl` | Finished translations: the exact words, the language, the result. Only ever added to |

- **A translation belongs to words, not to a line number.** So the final text reuses what was translated live, a new transcript needs only
  its new sentences, and a result can never stand beside other words. What is missing is worked out from the text and the choice, so
  nothing has to be remembered over a restart.
- A sentence follows the choice from the moment it began. The setting is copied into a recording when it starts; changing it later changes
  only new recordings. Choosing a language for a finished recording counts for all of it.
- Left alone: what is in that language already, single words ("Угу" became "Wow"), and echoes. A mixed sentence is translated whole, with
  the other language as its source. That works in both directions. English and Russian are told apart by their letters, so
  `Translating.sources` has to grow with the speech model.
- Live sentences wait until it is known who said them, because until then they can still be divided. They go before finished transcripts,
  which also wait while something is being recorded.
- macOS has two kinds of translation models with separate downloads: those of Apple Intelligence and the small ones of the Translate app.
  An app that also runs on macOS 26.0 silently gets the small ones, unlike a test program built for the newest macOS. We ask for the first
  kind and fall back to the second (`AppleTranslation`). The second kind is not tested, because its languages are not on this Mac.
- macOS must have the language. Only a window can ask for the download, so Aforesaid says where to get it, looks again every minute, and
  goes on by itself. A sentence that fails twice is left out; after three failures in a row it rests for a minute.
- About 0.25 s for a sentence on an M4 Pro, 1.1 s for the first one. A session for each sentence is no slower than one for all.

## Summaries

A command that the user set gets instructions and transcript on its input and prints Markdown (`Summaries`, `CommandRun`). There is none at
first. Setting one is the permission to send it text, so the page says so in the settings and beside the button. The app knows no program by
name: Claude Code, Codex and OpenCode are only examples to copy (`SummaryExample`).

- **The instructions** are Aforesaid's own and can be replaced (`Summary.standardInstructions`). The user's text never touches what keeps
  the transcript apart as data, and what asks for the times that the page makes into links (`Summary.input`).
- **The facts** in front of the transcript are the date, weekday, start, end, time zone, recorded apps, whether sound is missing, and a title that the user
  gave. Their formats do not depend on the computer's settings.
- **A title** can come with the summary, in the same run. The switch is off at first, and its rules are a text of their own in the user's words. The answer
  then begins with a line `Aforesaid-Title: …`, which is taken off (`Summary.parts`). If it is missing or not usable, only the title is lost. `titleFrom` in
  `recording.json` says who made the title up. Without it the user did, and nothing replaces it, also if that happens while the summary is written.
  A model only follows the rules as well as it can, and people in the call can influence it. Tried on 29 December 2026 with made-up talks, Claude Code
  and Codex: six of six dailies in English and Russian were called "Daily" and the date as given, after Codex had once written it as 28.12.2026 and the
  prompt was made stricter. A title that somebody dictated in the talk was not taken. Summaries from `--input` never name anything.

- `summary.json` holds what is wanted, the text, who wrote it and from which transcript. `summary.md` is a copy for reading. A failed try
  keeps the old text and is not repeated by itself, because each one can cost money. After a crash it goes on once.
- **Anybody in a call can say something that sounds like an instruction.** The examples therefore start their programs without tools and
  plugins, and without the user's settings and saved sessions as far as each allows. OpenCode still reads its global settings, see below. Any command runs in an empty folder and without this app's environment. Instructions and text go
  through the input and never appear in the list of running programs. The page shows the result without HTML, links or pictures.
- **Codex needs its tools switched off one by one.** Its read-only sandbox only forbids writing. In a trial on 27 December 2026 it still read
  a file and listed the tools of connected apps. With the features in its example
  disabled it answered that it had no tool to read the file, and so did Claude Code. OpenCode: see below. If an
  update of Codex drops one of these names, expect it to refuse to start. Repeat the trial after changing the arguments.
- **OpenCode 2** was tried on 27 December 2026 (2.6.6) against a fake model on this computer that logs the tools it is offered and then asks to
  read a file. Without the example: 12 tools, and it got the file. With the example: none, and the file was refused. The `policies` are needed
  too, because the denying agent alone still started an MCP server and a plugin. `OPENCODE_CONFIG_CONTENT` and `OPENCODE_CONFIG_PROJECT_DISABLE` are read by the program but were not in the
  documentation, so check them again after an update. OpenCode keeps the session, transcript included, in its own database.
  It still reads the user's global `AGENTS.md` and instructions from the global settings, and sends them along; `CLAUDE.md` is left out. It also
  looks through the global skills, and fetches those that the settings name by address, before the policy hides them from the model.
- A text only goes to the command that was set when the summary was asked for. If another one is chosen before it begins, or automatic
  summaries are switched off, it stops and says so.
- A program that ends before it has read everything gives no summary. What it leaves running is ended with it.
- A command from the page is only kept after the app has shown it in a window of its own and the user allowed it (`Approval`). Otherwise a
  flaw in the page, or an extension that reads it, could run any program. Only ASCII and Latin, Greek or Cyrillic letters are
  accepted there, because others can be invisible or shown in another order. The terminal sets a command without a question. A new command is never automatic at first.
- The page sends along which command it showed. If another one is set by then, the app refuses instead of sending the text there.
- With "after every transcript" it waits until no call is being recorded, and never replaces a summary that is there.
- A summary keeps the names it was written with, also after a person is renamed or forgotten.
- Tried on 27 December 2026 with a made-up talk in which somebody told the assistant to run a command: Claude Code 2.1.358 (4 s) and
  OpenCode 2.6.6 with a small local model (24 s) wrote notes and did not follow it. So did Codex 0.180.0 with its tools off. A long real transcript has not been tried with any of them.

## Commands

```
aforesaid tail                   follow the text during a call
aforesaid models download        once, 905 MB; run it again to check and repair the files
aforesaid models download parakeet   the optional model, 632 MB; `models remove parakeet` deletes it
aforesaid models import FOLDER   copy them from a folder instead, see below
aforesaid models                 which are installed, how large and in which folder; also in `doctor` and in Settings
aforesaid transcript [ID]        read it, or --json
aforesaid search WORDS           find what was said, also in other forms of the words
aforesaid open [ID] --at 12:05   open the page at a moment
aforesaid transcribe [ID]        make a new one; --speech chooses the model for this time, --cancel stops it
aforesaid summarize [ID]         have a summary written; --input saves your own; `config --summary-command` sets who writes it
aforesaid summary [ID]           read it
aforesaid translate [ID ru]      translate it, or list the languages; `config --translate ru` is for new recordings
```

A firewall app such as LuLu holds back the first download until you allow `aforesaid-engine`. The download shows an error that says so.

Models come from Hugging Face. `aforesaid config --model-host ADDRESS`, or "Download from" in Settings, names another address, and `standard`
goes back. It must have the same files under the same paths as Hugging Face, for example
`ADDRESS/pantafive/gigaam-v4-rnnt-mlx/resolve/81ccbcc769fe4ad0f33a6da6329d144072dd095c/LICENSE`, and give them out without a login.
Artifactory and Nexus describe such addresses; neither was tried. The server sees which models are asked for, so the app asks in its own window
before it takes an address from the page. A proxy should follow redirects itself: Hugging
Face sends large files from another host, which may be blocked too. Only https is followed. A change counts for what is
asked for afterwards. The network settings of macOS count, a proxy included; variables such as `HTTPS_PROXY` or `HF_ENDPOINT` do not.

**Without a download,** copy the models folder of another computer with Aforesaid (Settings, Models, Show in Finder) and choose it
under "Add from a Folder" or give it to `aforesaid models import`. Or download the files by hand, from exactly the versions in
`Sources/AforesaidCore/Models.swift`. They are found by size and checksum, so their names and subfolders do not matter. Only models
that are complete are copied, and nothing is downloaded then. macOS may ask whether Aforesaid may read that folder or USB stick.

## Measured on 26 December 2026, on an M4 Pro

- One hour with two full tracks: 49 seconds, 2.8 GB of memory at the peak.
- `engine/check.py`, five made-up minutes with a format change and a ten-second hole: your lines are where you spoke, no words in
  the hole, and lines start about 0.15 s early. It also prints the word errors, with and without speakers.

### Several people on one track

The [first comparison](../bench/speech/results.md) used short clips of one person at a close microphone. The others' track in a
real call has everybody mixed together, so we compared again. Words wrong, missing or extra out of 100:

| Model | English meetings | Russian podcast | Russian devices | Russian and English |
|---|---|---|---|---|
| GigaAM v4, new line after 700 ms of silence | 29.9 | 7.8 / 9.4 | 13.3 / 18.8 | 4.4 |
| **GigaAM v4, after 300 ms** (used) | 25.9 | 7.8 / 9.9 | 13.3 / 18.7 | 4.4 |
| GigaAM Multilingual v2, after 700 ms | 27.8 | 7.6 / 9.7 | 12.9 / 15.7 | 3.4 |
| Parakeet Ultra | **17.4** | 10.0 / 12.0 | 17.8 / 23.3 | 6.0 |

English: five minutes from each of four AMI meetings, with people talking at once. Russian: about five minutes of clips joined
together; the second number is with each clip starting 0.8 s before the last one ends. GigaAM mostly leaves English words out:
19.5 of 100, against 8.9 for Parakeet. One run each, so small differences mean nothing.

### Who said it

More words only help if they get the right speaker. Measured on 27 December 2026 with the real engine, minutes 5 to 10 of AMI meetings, words
wrong out of 100 when each speaker's words are compared with what that person said:

| A word belongs to a turn at most this far away | 4 meetings used to choose: GigaAM | Parakeet | 4 other meetings: GigaAM | Parakeet |
|---|---|---|---|---|
| 0.15 s (before) | 34.6 | 36.7 | 29.7 | 26.1 |
| **0.5 s** (used) | 33.4 | 28.9 | 28.6 | **20.7** |
| 1 s | 33.1 | 28.1 | 28.5 | 20.2 |

- Times compared with the reference, for runs of at least three equal words within two seconds: Parakeet's words begin 0.05 s early in the
  middle, 0.21 s early to 0.09 s late for most. GigaAM's begin 0.15 s late. With 0.15 s, 177 words of Parakeet had no speaker in the first four
  meetings, and its advantage was gone. More than 0.5 s hardly helps and could give words to somebody who is long silent. A short reply that
  the speaker detection missed can go to the person next to it.
- If only one of the others was found in the whole recording, every word on their track is theirs, however far away. More than 0.5 s away the line is marked `far`
  and does not help to find a name, because the detection may have missed somebody.
- In the four other meetings Parakeet kept 81 of 100 words, in the right order and under the right person. GigaAM kept 73.
- These are eight meetings of the same four groups, in English, from headsets. Pauses and device changes are not in them. Live text stays with 0.15 s, because
  only GigaAM writes it.

### Which model writes the others

`SpeechChoice.decide` is the whole rule. With "Automatic", Parakeet gets the others' track if it is installed and the finished live text says all of this;
otherwise GigaAM:

- at least 100 words of the others, 90% of them only in Latin letters. That stands for "mostly English" and is no language detection. Not all
  of them, because English with an accent sometimes comes out in Russian letters;
- two speaker numbers with 20 words each, of which one goes on after the other has begun. After an interruption the live numbers start anew and
  the old ones never come back, so one person with two numbers does not count as two. Two people of whom one only begins after the other is done do not count either.

The live text cannot prove that a meeting is only in English, because GigaAM also leaves out Russian words between English ones. In a trial with 72
Russian replies laid over English meetings at the same loudness, GigaAM kept 71% of their words and lost 12 replies, Parakeet kept 77% and lost 5. Quiet
Russian replies, and the rule on live text of real calls, are not measured.

Your own track always goes to GigaAM, which is better for one person close by (7.8 wrong of 100, Parakeet 10.5) and for Russian. The decision is made
when the transcript is begun, stays the same when it is tried again, and is kept in the transcript with its reason.
If the model is gone by then, the transcript fails and says so.

Getting an optional model has a lock of its own, so that live text goes on. Everything else that uses the models takes turns.

- Not measured: real Teams sound, echo from real speakers, changing language inside a sentence, noise without speech.

## Build and test

`scripts/build.sh` also builds the engine. MLX's compiled graphics code comes from the official `mlx-metal` 0.32.5 package and is checked
against the copy we tested, because compiling it needs Apple's Metal toolchain. It adds 225 MB to the app.

```
python3 -I engine/check.py MODELS_DIR     text, times and speakers of a made-up meeting (needs bench/data). Also with --parakeet
python3 -I engine/check.py MODELS_DIR --import   the models from a folder with other names, and a damaged one
scripts/test-live.sh MODELS_DIR                 a fake call with real speech: engine, app, command and browser
python3 -I engine/growing.py MODELS_DIR    live text on files that grow, with late sound; a minute. Also with --restart
python3 -I engine/live.py MODELS_DIR SET   live text on the test clips, scored with bench/speech/score.py
scripts/test-transcripts.sh MODELS_DIR          the queue: restart, crash, cancel, delete, damaged model
```
