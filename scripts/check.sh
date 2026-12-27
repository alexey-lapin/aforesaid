#!/bin/bash
# Everything that must pass before a commit. Starts no app, uses no microphone and no speech model. `--fix` formats first.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
failed=0
bad() { echo "FAIL  $1"; [[ -z "${2:-}" ]] || echo "$2" | sed 's/^/      /'; failed=1; }
code=(Sources Tests engine/Sources Package.swift engine/Package.swift)

[[ "${1:-}" == --fix ]] && { swift format -i -r -p "${code[@]}" || exit 1; }
out="$(swift format lint --strict -r -p "${code[@]}" 2>&1)" || bad "format (try scripts/check.sh --fix)" "$(echo "$out" | head -20)"

# Which part may use what. A new import is a decision, so it is added here on purpose.
allow() { # folder, allowed imports
  [[ -d "$1" ]] || bad "$1 is missing"
  local extra; extra="$(grep -rnE '^ *((@[a-zA-Z_]+|public|package|internal|private|fileprivate) +)*import ' "$1" --include='*.swift' | grep -vE "import ($2)\$")"
  [[ -z "$extra" ]] || bad "$1 may not import this" "$extra"
}
allow Sources/AforesaidCore 'CryptoKit|Foundation|Synchronization'
allow Sources/aforesaid 'AforesaidCore|AppKit|ArgumentParser|Foundation'
allow Sources/AforesaidAgent 'AforesaidCore|AppKit|AVFoundation|CoreAudio|Foundation|IOKit.pwr_mgt|NaturalLanguage|Network|OSLog|SQLite3|ServiceManagement|Synchronization|Translation|UniformTypeIdentifiers|UserNotifications'
allow engine/Sources 'AforesaidCore|AVFoundation|FluidAudio|Foundation|GigaAM|MLX|CoreML'

# A file this long does too much. Split it by what it is about; raising the limit is not the way out.
out="$(find Sources engine/Sources -name '*.swift' -exec awk 'END { if (NR > 500) print FILENAME ": " NR " lines" }' {} \;)"
[[ -z "$out" ]] || bad "files over 500 lines" "$out"

# Losing one of these silently means losing a recording or keeping a deleted one.
out="$(grep -rnE 'try\? *[a-zA-Z.]*(save|write|writeCopy|publish|delete|remove)\(' Sources)"
[[ -z "$out" ]] || bad "an ignored failure to save or delete" "$out"

out="$(grep -rnE '@unchecked Sendable|nonisolated\(unsafe\)|@preconcurrency' Sources engine/Sources | grep -vE '^Sources/AforesaidAgent/SampleRing.swift:[0-9]+:(///|final class SampleRing)')"
[[ -z "$out" ]] || bad "thread checks are switched off" "$out"
for p in Package.swift engine/Package.swift; do
  grep -qE '^    swiftLanguageModes: \[\.v6\]$' $p || bad "$p does not say swiftLanguageModes: [.v6]"
done
out="$(grep -nE 'swiftLanguageMode\(|unsafeFlags' Package.swift engine/Package.swift)"
[[ -z "$out" ]] || bad "Swift 6 mode is switched off" "$out"

out="$(swift test -Xswiftc -warnings-as-errors 2>&1)" || bad "build and tests" "$(echo "$out" | grep -E 'error:|warning:|recorded an issue|↳|Fatal' | sort -u | head -20)"
echo "$out" | grep -oE 'Test run with .*'
# Swift does not turn every warning into an error.
warnings="$(echo "$out" | grep -aE '^/.*warning:' | sort -u)"
[[ -z "$warnings" ]] || bad "warnings" "$warnings"
# The browser page. Its tests in a real browser are separate: npm run test:browser
out="$(web/build.sh 2>&1)" || bad "browser page build" "$(echo "$out" | tail -20)"
logs="$(mktemp -d)"
for part in typecheck lint test; do
  (cd web && npm run --silent $part > "$logs/$part" 2>&1 || touch "$logs/$part.failed") &
done
wait
for part in typecheck lint test; do
  [[ -f "$logs/$part" && ! -f "$logs/$part.failed" ]] || bad "browser page $part" "$(tail -30 "$logs/$part")"
done
rm -r "$logs"
# SwiftPM does not notice a new file in a package next door.
[[ Sources/AforesaidCore -nt engine/Package.swift ]] && touch engine/Package.swift
# The engine is a package of its own. The same command as in engine/build.sh, so that nothing is built twice.
out="$(cd engine && swift build -c release --arch arm64 --build-system native --force-resolved-versions 2>&1)" \
  || bad "engine build" "$(echo "$out" | grep 'error:' | sort -u | head -20)"
[[ $failed == 0 ]] && echo PASS || echo FAIL
exit $failed
