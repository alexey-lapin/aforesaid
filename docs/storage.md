# Storage

Files are the source of truth. SQLite is an index that can be deleted and rebuilt with `aforesaid search --rebuild`.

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
  summary.json       summary, who wrote it and from which transcript
  summary.md         the same for reading
people/<id>.json     a person: a permanent ID and perhaps a name
index.sqlite         the newest text of each recording, for searching
```

- Only the menu bar app writes. The CLI and browser go through it. Reading files still works when it is not running.
- Write to a temporary file, then rename. Each processing run gets its own work folder.
- Processing state is in `recording.json`, so an interrupted job resumes after a restart.
- Sentence times are seconds from the start on a clock that never jumps. The clock time is for display only. Playback finds
  the place in the audio through `timing.jsonl`, so gaps do not shift it.
- A failed or outdated index never stops a recording. It holds transcript text, so deleting a recording also clears it there.
- Search is built in. It stores each word's base form beside the text, so "встреча" also finds "встречу". SQLite alone does not do this.
  Details and tests: [search.md](search.md).
