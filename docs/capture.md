# Recording on macOS

What we know about capturing calls, mostly from other projects' code and notes. Our own results come from the
[permission test app](../probe/README.md), with a fake call app on macOS 27.2.1.
The rules we follow are in [recorder.md](recorder.md#recording-rules), and the bugs behind them in [lessons.md](lessons.md).

## Permissions

- macOS gives audio permission to the *responsible process*. A program started from a terminal uses the terminal's permission.
- Without permission, a system audio tap returns `noErr` and records silence. Only the sound itself proves that it works.
- amanu tried a LaunchAgent and moved to a signed bundle started through LaunchServices. To check how a process was started, it
  looks for `XPC_SERVICE_NAME` beginning with `application.`; a parent process ID of 1 is not reliable.
- The bundle needs `NSMicrophoneUsageDescription` and `NSAudioCaptureUsageDescription`. Screen Recording and Accessibility are not needed.

## Detecting a call

- **Teams** (`com.microsoft.teams2`, process `MSTeams`) holds a power assertion named "Call in progress". Each call has its own
  assertion ID, and after a call the next one can appear within 3-9 s. Reading assertions needs no permission.
- **Chromium browsers** hold an assertion named "WebRTC has active PeerConnections" during a call.
- **Other apps:** `kAudioProcessPropertyIsRunningInput` shows which process uses the microphone. Some apps release it on mute.
- Not checked: whether the Teams assertion also covers muted entry, the waiting room and listen-only meetings. Test this in step 0a.

## Capturing the call app

- Use a Core Audio process tap (`AudioHardwareCreateProcessTap`) for the app's processes, inside a private aggregate device.
- On macOS 26, `CATapDescription` has `bundleIDs` and `isProcessRestoreEnabled`, so the tap returns after the app restarts.
  It does not find a new kind of helper process by itself.
- Open the microphone first. A Bluetooth headset changes mode when its microphone opens, which can leave an existing tap empty.
- The remote track may start late, because the tap delivers nothing until the app plays sound. Store the offset between tracks.
- If the output device also has inputs, the aggregate exposes those too. Take the tap's own buffer.
- Calls into Core Audio can hang while devices change. Give restarts a time limit, off the main thread.

**Seen in our own test:** a private aggregate device that contains only the tap works, so there is no output device whose inputs could be
recorded by mistake. When the app restarted, we rebuilt the tap for its new process and lost 0.03 s.

**Seen with a Teams test call on a second Mac:**
- A test call holds the same "call in progress" marker as we expect from a real call.
- The programs using audio were `com.microsoft.teams2.helper` and `com.microsoft.teams2.modulehost`, not `com.microsoft.teams2` itself.
  Matching only the main bundle ID would have recorded nothing.
- With AirPods the microphone ran at 24 kHz, and the app track had no gaps.
- Three microphone changes cost 2.0 s of microphone audio in total. The test app checks for changes only once a second; the real recorder
  should react to Core Audio notifications instead. By the timing, these changes came after the call had ended.

## Code to adapt

Versions as read on 2026-12-25. Keep the MIT notice with anything copied.

| Source | Files | Use |
|---|---|---|
| Hex, `f8c8894` (Rust) | `src/meeting/macos/tap.rs` and `ring.rs`, `src/meeting/echo.rs`, `src/meeting/detection.rs`, `src/microphone_activity.rs`, `src/meeting/watcher/call_end.rs` | Tap, ring buffer, detection. `tap.rs:111-121` drops the timestamp, which we need |
| Meeting Transcriber, `9b94f15` (Swift) | `tools/audiotap/Sources` (about 14,400 lines), `Sources/Detection/PowerAssertionDetector.swift`, `Sources/Pipeline/WatchLoopEndPolicy.swift` under `app/MeetingTranscriber`, `docs/architecture/recording.md` and `detection.md` | Device changes, Bluetooth, restarts, Teams detection. Its notes are the best we found |
| amanu, `76e5246` (Swift) | `Sources/amanu/Audio/SystemAudioRecorder.swift`, `AudioProcesses.swift`, `.issues/rca-002*` | Tap that survives a restart, permission research. Do not copy its fallback to all system audio |

**Rust or Swift?** Hex fits a Rust agent and is small. Meeting Transcriber has survived far more devices but is large. Both
end up inside the same signed bundle, so permissions do not decide it.

## Echo removal

FluidAudio's LocalVQE needs the exact sound that was played, aligned in time. Skip it with headphones, and when the tap does not
contain everything that came out of the speakers.
