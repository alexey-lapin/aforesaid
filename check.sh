#!/bin/bash
# Everything that must pass before a commit. Starts no app, uses no microphone and no speech model. `--fix` formats first.
set -uo pipefail
cd "$(dirname "$0")"
failed=0
bad() { echo "FAIL  $1"; [[ -z "${2:-}" ]] || echo "$2" | sed 's/^/      /'; failed=1; }
code=(Sources Tests engine/Sources Package.swift engine/Package.swift)

[[ "${1:-}" == --fix ]] && swift format -i -r -p "${code[@]}"
out="$(swift format lint --strict -r -p "${code[@]}" 2>&1)" || bad "format (try ./check.sh --fix)" "$(echo "$out" | head -20)"

# Which part may use what. A new import is a decision, so it is added here on purpose.
allow() { # folder, allowed imports
  local extra; extra="$(grep -rnE '^(@[a-z]+ )?import ' "$1" --include='*.swift' | grep -vE "import ($2)\$")"
  [[ -z "$extra" ]] || bad "$1 may not import this" "$extra"
}
allow Sources/AforesaidCore 'CryptoKit|Foundation|Synchronization'
allow Sources/aforesaid 'AforesaidCore|AppKit|ArgumentParser|Foundation'
allow Sources/AforesaidAgent 'AforesaidCore|AppKit|AVFoundation|CoreAudio|Foundation|IOKit.pwr_mgt|Network|OSLog|ServiceManagement|Synchronization|UniformTypeIdentifiers|UserNotifications'
allow engine/Sources 'AforesaidCore|AVFoundation|FluidAudio|Foundation|GigaAM|MLX'

out="$(grep -rnE '@unchecked Sendable|nonisolated\(unsafe\)|@preconcurrency' Sources engine/Sources | grep -vE '^Sources/AforesaidAgent/SampleRing.swift:[0-9]+:(///|final class SampleRing)')"
[[ -z "$out" ]] || bad "thread checks are switched off" "$out"
out="$(grep -n 'swiftLanguageModes' Package.swift engine/Package.swift | grep -v '\[.v6\]'; grep -nE 'swiftLanguageMode\(|unsafeFlags' Package.swift engine/Package.swift)"
[[ -z "$out" ]] || bad "Swift 6 mode is switched off" "$out"

out="$(swift test -Xswiftc -warnings-as-errors 2>&1)" || bad "build and tests" "$(echo "$out" | grep -E 'error:|warning:|recorded an issue|Fatal' | sort -u | head -20)"
echo "$out" | grep -oE 'Test run with .*'
[[ $failed == 0 ]] && echo PASS || echo FAIL
exit $failed
