#!/bin/bash
# Prints the licences of the Swift libraries inside the app. Vite writes those of the page's libraries. LuxTts is left out: its word lists
# are under the GPL and not in the app, which package.sh checks.
set -euo pipefail
cd "$(dirname "$0")/.."
find .build/checkouts engine/.build/checkouts -type f \( -name 'LICENSE*' -o -name 'NOTICE*' -o -path '*/ThirdPartyLicenses/*' \) \
  -not -path '*/Tests/*' -not -name 'LuxTts*' | sort | while read -r file; do
  printf '\n## %s\n\n' "${file#*checkouts/}"
  cat "$file"
done
