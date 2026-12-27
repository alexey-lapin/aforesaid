# Aforesaid

Records calls on a Mac by itself and turns them into transcripts with speakers. Everything runs on your computer: the sound, the speech
models and the browser page. Text leaves it only if you set up a command that writes summaries.

- Notices calls in Teams, iPhone and FaceTime calls, and calls in apps you add.
- Keeps you and the others on separate tracks, and shows live text during the call.
- Makes a better transcript afterwards, in English, Russian or both. Suggests the names of people you named before.
- Translates, searches, plays any sentence, and exports.
- Has a menu bar icon, a browser page and the `aforesaid` command.

Needs Apple Silicon and macOS 26. Check whether you may record: in many places the others must know or agree.

## Build

Needs Xcode and Node.js.

```
scripts/build.sh              # makes build/Aforesaid.app and the command build/aforesaid
build/aforesaid launch        # starts it in the menu bar
build/aforesaid doctor        # asks for the permissions and tests them
build/aforesaid models download      # or: models import FOLDER, without access to Hugging Face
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
