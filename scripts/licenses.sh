#!/bin/bash
# Prints the licences of Aforesaid and of what Vite does not know: the Swift libraries, the icons, and a library that comes without its text. LuxTts is left out: its word lists
# are under the GPL and not in the app, which package.sh checks.
set -euo pipefail
cd "$(dirname "$0")/.."
for file in LICENSE App/licenses/*; do
  printf '\n## %s\n\n' "$(basename "${file/#LICENSE/Aforesaid}" .txt)"
  cat "$file"
done
find .build/checkouts engine/.build/checkouts -type f \( -name 'LICENSE*' -o -name 'NOTICE*' -o -path '*/ThirdPartyLicenses/*' \) \
  -not -path '*/Tests/*' -not -name 'LuxTts*' | sort | while read -r file; do
  printf '\n## %s\n\n' "${file#*checkouts/}"
  cat "$file"
done
