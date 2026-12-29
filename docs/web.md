# Browser page

`aforesaid web` or **Show Recordings** in the menu opens it. The app serves it; there is no other server and nothing comes from
the internet.

## Access

1. The menu or the command asks the app for a code. It is in the address after `#`, which browsers never send, works once and for a minute.
2. The page exchanges it at `/page/key` for a key of its own and takes it out of the address before the router starts, which would remember it.
3. Every request to `/v1/` carries the key in a header. Not in a cookie: cookies also go to other servers on this Mac.
4. The key lives in `sessionStorage`, so it survives a reload. The app forgets it after half a day without use, or
   when it ends. Closing the tab only removes the page's copy. A key may do everything the command may, except set the command for summaries: the app asks the user about that itself.

A player cannot send a header, so `POST v1/recordings/ID/listen` returns an address that is itself the secret.
It ends with the key it was given to, or when the recording is deleted.
Requests with a foreign `Host` or `Origin` get nothing at all, not even the page. The content security policy in `Answer.swift` allows only
the app's own files.

## Sound

Browsers cannot play our CAF files together, and Chrome not at all. So `merged.m4a` is made after each recording, about
45 MB an hour. **Its time is the recording's time**, holes and pauses included, so a sentence needs no conversion. You are louder on the left
and the others on the right, but each ear hears both. Therefore the voices can be separated again after the originals are gone: with two
people talking all the time, a transcript of a separated voice differed in 8 of 531 words. Nothing uses that yet.

The server sends parts of a file (`Range`), because without that a player cannot jump, and Safari does not play at all.

## Code

| Folder | Holds |
|---|---|
| `api/` | Requests, and the shapes of what the app answers, the same as in `AforesaidCore` |
| `queries/` | Everything fetched or changed, with Pinia Colada. Components never call the API themselves |
| `stores/` | Pinia: only what belongs to the whole page and does not come from the app. Now that is the key |
| `lib/` | Plain functions, and the player |
| `components/`, `pages/` | Vue components with `<script setup>`, Nuxt UI, and its colour names instead of fixed colours |

**Overview** is what opens first. It shows the current and the latest recording and seven days as a calendar, with what the page has already: the list,
the status, and the transcript of the one latest recording. It shows titles and names, but no words of a call, because others may see the screen.
Without any recording it shows the first steps instead: choose call apps, check whether recording works, get the models.

**Translations** can be hidden from view, which this browser remembers. They still go on, unlike with "No translation", which leaves a gap in a call.

**Record** says before the click what it takes: the call that is going on, you and the chosen apps, or only the microphone.
It never takes more than that: the app refuses if the call is over or other apps were chosen since. If one of the chosen apps has just
entered a call, only that call is recorded.

Light or dark is Nuxt UI's own choice of three. The browser remembers it by the address of the page, so the app takes its last port again if that is free.

The status is fetched every two seconds while the page is visible, and the list only when `changes` in it is another number.

## Live text

`GET /v1/recordings/ID/live/events` stays open and sends server-sent events, read with `fetch` so that the key stays in a header. `all`
comes first and replaces everything. Then `segment` comes for each change and replaces the segment with the same `id`; one without lines
is taken back. `end` means that this run of live text is over; `liveRecording` in the status says
whether to connect again, also while the last words are still being written after a recording. A comment every 15 seconds keeps the connection alive.

There is nothing to catch up after a lost connection: the page connects again and gets `all`. It only follows while it can be seen,
because browsers allow six connections to one address. The app lets eight pages follow, and drops one that reads too slowly.
`GET /v1/recordings/ID/live` gives the text of a finished recording.

`npm run dev` in `web/` shows changes at once and talks to the running app. Take the address from `aforesaid web --print` and
replace its host and port with those Vite prints.

## Checks

- `scripts/check.sh` builds the page and runs type check, lint and unit tests.
- `npm run test:browser` in `web/`: a real browser against a made-up app, with a call of one hour. Seconds.
- `scripts/test-live.sh MODELS_DIR`: the built app, a fake call with real speech, and live text in a real browser. A minute.
- `scripts/test-page.sh`: the built app, a real sound file and WebKit, because the Chromium for tests cannot play AAC. Seconds.

TypeScript stays at 6.0 until the Vue type checker and typescript-eslint support 7. Playwright is pinned together with its browsers.
