# Releases

1. Raise `CFBundleShortVersionString` in `App/Info.plist`. It is the only place. `0.2.0-rc.1` makes a prerelease that skips the tap.
2. On GitHub, run the workflow **Release** on `main`. By default it is a trial: it builds, signs, packs and tests, and publishes nothing.
3. Run it again without "Only try it". It creates the tag and the release, and updates `Formula/aforesaid.rb` in the tap.

Speech, recording and live text are not tested there. Run `scripts/test-recorder.sh`, `test-live.sh` and `test-transcripts.sh` before.

- **A formula, not a cask.** Homebrew marks casks as downloaded from the internet, and macOS then refuses an app that Apple has not
  checked. A formula has no such mark and keeps our signature (tried with Homebrew 7.0.22 on 27 December 2026).
- **Always the same certificate.** macOS ties the permissions to it. `scripts/package.sh` refuses any other.
- **Nothing under the GPL.** FluidAudio brings word lists for speech synthesis that are. They are a separate file, and `package.sh`
  fails if it is in the app.
- An update does not restart the app, so that it cannot end a recording.

## Secrets

| Name | What |
|---|---|
| `SIGNING_CERTIFICATE` | "Aforesaid Signing" with its key, exported from Keychain Access as .p12, in base64 |
| `SIGNING_PASSWORD` | The password chosen for that file |
| `TAP_GITHUB_TOKEN` | Fine-grained token, Contents: read and write, only for `homebrew-tap` |
