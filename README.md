# Aforesaid

Records calls on a Mac and turns them into transcripts with speakers. You press Record, or switch on automatic recording for the apps you choose.
Everything runs on your computer: the sound, the speech models and the browser page. Text leaves it only if you set up a command that writes
summaries.

- Records iPhone and FaceTime calls, and calls in the apps you add. Of those, we have only tried a test call in Teams.
- Keeps you and the others on separate tracks, and shows live text during the call.
- Makes a better transcript afterwards. Suggests the names of people you named before.
- Translates, searches, plays any sentence, and exports.
- Has a menu bar icon, a browser page and the `aforesaid` command.

| Needs | |
|---|---|
| Computer | A Mac with Apple Silicon and macOS 26 or later |
| Spoken language | English, Russian or both. Other languages are recorded, but not written down correctly |
| Space | 900 MB for the speech models. Recording works without them |

You can add a browser too, but it is recorded with the sound of all its tabs, so close the others.

Check whether you may record: in many places the others must know or agree.

## Before you start it

- **Nothing is recorded by itself at first.** Choose apps and switch it on in the menu, on the page, or with `aforesaid apps on ID` and
  `aforesaid auto on`. Until then, you start each recording.
- **Sound is deleted** once there is a transcript: the two original tracks after 7 days, the merged file after 30. Both can be changed.
  Transcripts stay.
- **A command for summaries gets the text of the transcript,** and most such programs send it to their provider. None is set at first.
- **Exported people contain their voices** in a form that can recognize them. Treat the file like a fingerprint.

## Install

```
brew install alexey-lapin/tap/aforesaid
aforesaid launch              # starts it in the menu bar
aforesaid doctor              # asks for the permissions and tests them
aforesaid web                 # opens the browser page, where you choose your call apps
aforesaid models download     # 900 MB, once. Or: models import FOLDER, without a download
```

It is signed, but Apple has not checked it, so install it with Homebrew and not by downloading the archive in a browser. Before every update, wait
for a call to end: `aforesaid quit && brew upgrade aforesaid && aforesaid launch`.

## Build

Needs Xcode 26.6 or later and Node.js 26.

```
scripts/build.sh              # makes build/Aforesaid.app and the command build/aforesaid
build/aforesaid launch        # starts it in the menu bar
build/aforesaid doctor        # asks for the permissions and tests them
build/aforesaid models download      # or: models import FOLDER, without a download
build/aforesaid web           # opens the browser page
```

## Where things are

| Folder | Holds |
|---|---|
| `Sources/`, `Tests/`, `App/` | The menu bar app and the command |
| `engine/` | The program that runs the speech models |
| `web/` | The browser page |
| `scripts/` | Build, checks, and tests with the built app |
| `probe/` | The first permission test, and the fake call app the tests use |
| `bench/` | How we measured the models, and the results |
| `docs/` | How it works and why |

The rules for changing the code are in [CLAUDE.md](CLAUDE.md).

## Licence

[MIT](LICENSE).
