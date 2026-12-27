#!/bin/bash
# Builds build/Aforesaid.app with the command line tool and the transcription program inside it.
# SIGN_IDENTITY selects a certificate; "Aforesaid Signing" is used if this Mac has it. Without one the app is signed ad hoc,
# and macOS asks for permission again after every rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${SIGN_IDENTITY:-}" ]] && security find-certificate -c "Aforesaid Signing" >/dev/null 2>&1; then
  SIGN_IDENTITY="Aforesaid Signing"
fi
engine/build.sh
web/build.sh
swift build -c release --arch arm64
bin="$(swift build -c release --arch arm64 --show-bin-path)"
app="${APP:-build/Aforesaid.app}"
[[ "$(basename "$app")" == Aforesaid.app ]] || { echo "APP must end in Aforesaid.app, because it is replaced."; exit 1; }
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp App/Info.plist "$app/Contents/Info.plist"
cp App/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$bin/AforesaidAgent" "$app/Contents/MacOS/AforesaidAgent"
cp "$bin/aforesaid" "$app/Contents/Helpers/aforesaid"
cp engine/out/aforesaid-engine "$app/Contents/Helpers/aforesaid-engine"
cp -R web/dist "$app/Contents/Resources/web"
cp -c engine/out/mlx.metallib "$app/Contents/Resources/mlx.metallib"
codesign --force --options runtime --identifier app.aforesaid.engine --sign "${SIGN_IDENTITY:--}" "$app/Contents/Helpers/aforesaid-engine"
codesign --force --options runtime --identifier app.aforesaid.cli --sign "${SIGN_IDENTITY:--}" "$app/Contents/Helpers/aforesaid"
codesign --force --options runtime --entitlements App/Aforesaid.entitlements --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --deep "$app"
ln -sf "Aforesaid.app/Contents/Helpers/aforesaid" "$(dirname "$app")/aforesaid"
echo "Built $app. The command is $(dirname "$app")/aforesaid"
