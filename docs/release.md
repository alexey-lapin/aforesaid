# Releases

1. Raise `CFBundleShortVersionString` in `App/Info.plist`: three numbers. It is the only place.
2. On this computer, with the finished build: `scripts/test-recorder.sh`, `scripts/test-live.sh MODELS_DIR`,
   `scripts/test-transcripts.sh MODELS_DIR` and `scripts/test-page.sh`. GitHub has no models, permissions or languages for translation.
3. On GitHub, run the workflow **Release** on `main`. By default it is a trial: everything except the certificate and publishing.
4. Run it again without "Only try it". With `rc.1` as candidate it makes a prerelease such as 0.2.0-rc.1, which does not reach the tap. The
   app itself says 0.2.0.

Each run builds again from the commit it was started on, and publishes only what it has tested itself.

**If a run fails at `publish` or `tap`,** choose "Re-run failed jobs". Both go on where they stopped, with the same files, and refuse if the
tag, the release or the tap already holds something else or newer, or if there is a draft: look at it and delete it first. The files of a
release run are kept for 30 days, those of a trial for one. A new run would refuse the version, because its tag exists.

**By hand,** when GitHub has no free Macs: do step 2 with everything committed and pushed, then `scripts/package.sh`. Install
`build/release/aforesaid.rb` from a tap of your own with the address of the local archive. Then `git tag vVERSION`, push the tag,
`gh release create vVERSION build/release/*.tar.gz build/release/checksums.txt --verify-tag`, and copy `aforesaid.rb` into the tap.

## What was tried, and what was not

- **A formula, not a cask.** On 27 December 2026, Homebrew 7.0.22 installed the formula without the mark for downloaded apps, and our signature
  stayed valid. A cask gets that mark, and macOS stops a marked app that Apple has not checked. Ours is not notarized.
- **The same certificate every time.** macOS keeps permissions for a program by who signed it. `scripts/package.sh` therefore checks the certificate and the
  identifier of all three programs. Not tried yet: whether the permissions and "Open at login" survive a real update.
- **An update removes the files of a running app.** Homebrew deletes the old version, and the running app can then neither open its page nor make
  transcripts until it is started again. So: `aforesaid quit && brew upgrade aforesaid && aforesaid launch`.
- **Nothing under the GPL.** FluidAudio brings word lists for speech synthesis that are. They are a separate file, and `package.sh`
  fails if it is in the app.
- Without the key of the certificate, no update can keep the permissions. Keep a copy of the .p12 file and its password in a safe place.

## Secrets

In the environment `release`, which GitHub only opens for `main`:

| Name | What |
|---|---|
| `SIGNING_CERTIFICATE` | "Aforesaid Signing" with its key, exported from Keychain Access as .p12, in base64 |
| `SIGNING_PASSWORD` | The password chosen for that file |
| `TAP_GITHUB_TOKEN` | Fine-grained token, Contents: read and write, only for `homebrew-tap` |
