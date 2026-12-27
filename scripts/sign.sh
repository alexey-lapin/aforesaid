#!/bin/bash
# Signs the app at $1, its inner programs first. Without SIGN_IDENTITY it is signed ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$1"
codesign --force --options runtime --identifier app.aforesaid.engine --sign "${SIGN_IDENTITY:--}" "$app/Contents/Helpers/aforesaid-engine"
codesign --force --options runtime --identifier app.aforesaid.cli --sign "${SIGN_IDENTITY:--}" "$app/Contents/Helpers/aforesaid"
codesign --force --options runtime --entitlements App/Aforesaid.entitlements --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --deep "$app"
