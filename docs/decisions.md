# Decisions

What was decided and why, so we do not argue it again without new facts. Dates are 2026-12-25 unless noted.

| Decision | Why | Rejected |
|---|---|---|
| Name: **Aforesaid** | "Said before" fits a transcript. We found no package, app or active project with this name. Trademarks not checked | Shadow (a competitor, and sounds like spying), Steno, Scribe, Quill, Quoth, Earshot (all used by speech apps), Ibid (runner-up), Russian words |
| Build our own app | Chosen, knowing that similar apps exist | Contributing to Meeting Transcriber, which would have been less work |
| Rust for the CLI, agent, server and storage; Swift for the models | The user prefers Rust. FluidAudio and Apple translation are Swift | All Swift; `fluidaudio-rs`, which lacks the live features |
| Capture in Rust or Swift | **Open**, decide in step 0a. See [capture.md](capture.md#code-to-adapt) | |
| Hidden app bundle | A plain binary can record silence because of how macOS assigns permission | Plain binary, LaunchAgent |
| Record only the call app | Privacy, and no music or notifications in the transcript | All system audio, even as a fallback |
| CLI and browser first | Both use one local API. No app window or extra permission needed | Native Mac interface, until something needs it |
| Files are the source of truth, SQLite is an index | Easy to read, back up and give to an agent. The index can be rebuilt | Database only; files without search |
| Suggest names, do not assign them | StenoAI measured that voice matching confuses people who share a room. Revisit after our own test | Automatic names from the start |
| Core ML through FluidAudio only | One runtime to ship and test | MLX, ONNX and others in v1. GigaAM may reopen this |
| Self-signed certificate, GitHub Actions, Homebrew tap | Free. A paid Developer ID is the fallback; if policy forbids recording, stop | Notarization from the start |
| Accessibility never required | Reading the screen is more than a recorder should be allowed | Reading names from the Teams window |
| No sync between Macs | Voices can be exported and imported | |
| Summaries through a command you choose | Uses the agents already installed | A built-in local model, possibly later |
