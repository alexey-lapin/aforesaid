# Storage

Files are the source of truth. SQLite is an index that can be deleted and rebuilt with `aforesaid search --rebuild`.

```
recordings/2026-12-25_143000_teams-call_1a2b3c/
  recording.json         title and who made it up, app, start time and time zone, state, problems. Written before any sound
  mic-01.caf, remote-01.caf …   you and the others. A device change or pause begins the next number, so there can be many
  merged.m4a             both in one file for listening
  timing.jsonl           where each sound file belongs in time, gaps and device changes
  live.jsonl             the text during the call, only ever appended
  transcripts/<n>.json   finished transcripts. Never changed
  transcript.md          a copy of the newest for reading
  voices/<n>.json        how each speaker of a transcript sounds, for suggesting names
  people.json            who the speakers are, as you said it
  translation.json       the language and since when
  translations.jsonl     finished translations by their exact words
  summary.json, summary.md   the summary, who wrote it and from which transcript; a copy for reading
people/<id>.json         a person: a permanent ID and perhaps a name
models/                  the speech models
settings.json            your choices
old-sound.json           which sound is about to be deleted, and how often that was looked at
index.sqlite             for searching
work/                    unfinished results of the transcription program, emptied at the start
agent.json, agent.lock   how the command finds the running app
port.json                its last port, so that the browser recognizes the page
```

To copy a recording, take the whole folder: the sound can be in many files, and only `timing.jsonl` says how they fit together.

- Only the menu bar app writes. The CLI and browser go through it. Reading files still works when it is not running.
- Files are written beside their place and then renamed. Only sound and the `.jsonl` files grow in place.
- Processing state is in `recording.json`, so an interrupted job resumes after a restart.
- Sentence times are seconds from the start on a clock that never jumps. The clock time is for display only. Playback finds
  the place in the audio through `timing.jsonl`, so gaps do not shift it.
- A failed or outdated index never stops a recording. It holds transcript text, so deleting a recording also clears it there. A recording without a transcript is found by its live text.
- Search is built in. It stores each word's base form beside the text, so "встреча" also finds "встречу". SQLite alone does not do this.
  Details and tests: [search.md](search.md).
