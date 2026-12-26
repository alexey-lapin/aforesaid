# Permission test (step 0a)

A small hidden app that answers one question: can we record both sides of a Teams call on a given Mac? It recognizes no
speech and sends nothing anywhere. It is a test, not the start of the real recorder.

```
./build.sh                    build the app (needs Xcode)
./probe.sh check              ask for permissions and prove that system sound is really heard
./probe.sh watch              wait for Teams calls and record each one until you press Ctrl-C
./probe.sh record --app ID    record an app by its bundle ID until Ctrl-C, or for --seconds N
```

Each recording gets a folder in `~/Library/Application Support/Aforesaid Probe/` with `report.txt`, `events.jsonl` and the audio of
both sides. The report says PASS only if both tracks contain sound. **Delete these folders after the test:** they contain the call.

Only record calls where you are allowed to.

## Test list for a second Mac

Wear headphones, and run `./probe.sh check` first. Read each report and listen to both tracks.

- [ ] A normal Teams call
- [ ] Join muted, stay silent, then unmute
- [ ] Two calls one after the other: two folders
- [ ] AirPods connected before the call, and again during a call
- [ ] Teams set to a speaker that is not the Mac's default output
- [ ] Quit and reopen Teams during `record --app com.microsoft.teams2`
- [ ] A waiting room and a meeting where you only listen
- [ ] Install a newer build: does macOS ask for permission again?

The last test means something only with a fixed certificate (`SIGN_IDENTITY="name" ./build.sh`). A build without one counts as a new
app every time.

## Testing without Teams

`Aforesaid Fake Call.app` holds the same call marker and plays a quiet tone. Arguments: calls, seconds per call, seconds between.

```
./probe.sh watch --app app.aforesaid.fakecall --grace 6 --calls 2
open -n "build/Aforesaid Fake Call.app" --args 2 10 4
```

`swift test` checks call detection, gap detection and the pass rules.
