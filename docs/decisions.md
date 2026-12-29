# Decisions

What was decided and why, so we do not argue it again without new facts. Dates are 2026-12-25 unless noted.

| Decision | Why | Rejected |
|---|---|---|
| Name: **Aforesaid** | "Said before" fits a transcript. We found no package, app or active project with this name. Trademarks not checked | Shadow (a competitor, and sounds like spying), Steno, Scribe, Quill, Quoth, Earshot (all used by speech apps), Ibid (runner-up), Russian words |
| Build our own app | Chosen, knowing that similar apps exist | Contributing to Meeting Transcriber, which would have been less work |
| Swift for everything (2026-12-26) | The chosen speech and speaker libraries are Swift, and the Swift capture test passed on a second Mac | Rust for the CLI, agent and storage with a Swift engine, the first plan; `fluidaudio-rs`, which lacks live features |
| Parakeet Ultra as an optional model for the others in English group calls, chosen from the live text (2026-12-27) | It misses fewer words where several people share a track, see [measurements](transcripts.md#who-said-it) | Parakeet for everything: worse for Russian and for one person. A list of rules to edit, or models as plug-ins: two models need one function |
| GigaAM v4 for live and final text (2026-12-26) | [Our measurements](../bench/speech/results.md) | Parakeet Ultra, Nemotron, Whisper |
| Built-in search over word base forms (2026-12-26) | Finds Russian word forms, plays the moment, filters by person. See [search.md](search.md) | External search only; search by meaning in version 1 |
| Menu bar icon in the agent, full settings in the browser | Quick switches without opening a page, and no extra permission | No icon at all |
| Vue, Nuxt UI, VueUse, Pinia, Pinia Colada and Vue Router for the page, built to plain files (2026-12-26) | Node is only needed to build | Nuxt, which wants a server of its own; plain HTML |
| Our own server goes on (2026-12-26) | It needed only files, ranges and keys on top | Hummingbird, until ours is too much work |
| One mixed AAC file per recording for listening (2026-12-26) | Every browser plays it, and one player cannot run apart | Two players in step; converting in the browser |
| Two kinds of sound, kept for different times (2026-12-26) | Originals a week, the merged file a month, both settings. "Keep originals" and "Keep merged" on a recording exclude it from cleaning up; unticking them after the time has passed deletes the sound after 24 more hourly looks | One time for everything: the originals take about 15 times the space |
| People have a hidden permanent ID; speaker numbers belong to one recording (2026-12-26) | A renamed or unnamed person stays the same person everywhere. Numbers follow the order of speaking. A name is suggested in later recordings, never set by itself | One global count of speakers: "Speaker 45" says nothing |
| Voiceprints also for speakers without a name, inside their recording (2026-12-26) | Naming someone later can also find them in older recordings. Deleted with the recording | Only for named people |
| Translation has one global language, and can be switched or changed in a recording (2026-12-26) | A change during a recording counts for the next sentences. What is already in that language is not translated | A language pair per call app |
| Summaries come from one command, with examples that start known programs without tools; one from the page needs a yes in a window of the app (2026-12-27) | No provider is built in. People in a call can say things that sound like instructions, and the page alone must not be able to run programs | A built-in model: Apple's does not list Russian and holds little text |
| Live text reads the recording's own files (2026-12-26) | The recorder stays as it is, and an interruption can go on where it stopped. Written sound is there for others at once | Sending sound from the recorder to the engine: new work next to the audio thread, and nothing to go back to after a crash |
| Server-sent events for live text, built together with it (2026-12-26) | News only goes from the app to the page, and it is an ordinary answer that stays open | WebSockets: a second protocol in our server, and browsers cannot send the key in a header |
| Sound is deleted after 30 days, only with a complete transcript, and only after 24 hourly looks agree (2026-12-26) | It cannot be undone. One wrong date or lost setting could otherwise delete everything | Deleting by age alone, or at the first look |
| A code that works once, then a key in a header (2026-12-26) | See [web.md](web.md#access) | Cookies, which other local servers receive; a fixed secret in the address |
| Hidden app bundle | A plain binary can record silence because of how macOS assigns permission | Plain binary, LaunchAgent |
| Record only the call app | Privacy, and no music or notifications in the transcript | All system audio, even as a fallback |
| CLI and browser first | Both use one local API. No app window or extra permission needed | Native Mac interface, until something needs it |
| Files are the source of truth, SQLite is an index | Easy to read, back up and give to an agent. The index can be rebuilt | Database only; files without search |
| Suggest names, do not assign them | StenoAI measured that voice matching confuses people who share a room. Revisit after our own test | Automatic names from the start |
| MLX for speech, Core ML for speakers | GigaAM v4 was the most accurate and has a Swift package for MLX; Nemotron runs in FluidAudio | One runtime for everything; ONNX |
| Self-signed certificate, GitHub Actions, Homebrew tap | Free. A paid Developer ID is the fallback; if policy forbids recording, stop | Notarization from the start |
| The user adds call apps, and none is chosen at first (2026-12-29). Only iPhone or FaceTime is there already | All apps are added alike, and a surer way to notice a call is one line in a table. Nobody sees apps they do not have | A list of known apps for everybody; a plugin system; recording some apps from the first start |
| iPhone and FaceTime calls are one entry | macOS runs both in one program and does not say which | Guessing by the front window, as Hex does |
| "Recording" for what is kept, "call" for what happens live | Also fits iPhone calls and conversations recorded by hand. See the [word list](words.md) | "Meeting", too narrow; "call" for both, ambiguous |
| Accessibility never required | Reading the screen is more than a recorder should be allowed | Reading names from the Teams window |
| Swift 6 mode everywhere, without switching off its thread checks | It finds races while building. The one exception is `SampleRing`, which has its own tests | Staying in Swift 5 mode |
| The audio thread copies into memory set aside before, and the writer looks for it ten times a second | Memory allocation or waking a queue there can cause gaps | A block per buffer on a queue, as before; an actor for the audio callback |
| One replaceable `Mac` for everything the controller takes from macOS | The real controller and queue can be tested in seconds | A protocol for every class, a dependency container |
| No sync between Macs | Voices can be exported and imported | |
| Models come from Hugging Face, or from an address in the settings (2026-12-27) | Some networks block Hugging Face. The checksums are in the app, so another host cannot change a model | An address of our own for everybody: one more service that all copies depend on. Mirrors such as Olah: they imitate an API we do not use |
| Summaries through a command you choose | Uses the agents already installed | A built-in local model, possibly later |
