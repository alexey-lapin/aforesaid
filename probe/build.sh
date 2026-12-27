#!/bin/bash
# Builds "Aforesaid Probe.app" and the fake call app into build/.
# SIGN_IDENTITY selects a certificate. Without it the app is signed ad hoc, and macOS asks for permission again after
# every rebuild. `build.sh fake` builds only the fake call app, so the probe keeps its permissions.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --arch arm64
bin="$(swift build -c release --arch arm64 --show-bin-path)"
identity="${SIGN_IDENTITY:--}"

bundle() { # name, executable, plist
  local app="build/$1.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS"
  cp "$bin/$2" "$app/Contents/MacOS/$2"
  cp "$3" "$app/Contents/Info.plist"
  codesign --force --options runtime --entitlements probe.entitlements --sign "$identity" "$app"
  codesign --verify --strict "$app"
}

[[ "${1:-}" == fake ]] || bundle "Aforesaid Probe" probe Info.plist
sed -e 's/app.aforesaid.probe/app.aforesaid.fakecall/' -e 's/Aforesaid Probe/Aforesaid Fake Call/g' \
    -e 's/<string>probe</<string>fakecall</' Info.plist > build/fakecall.plist
bundle "Aforesaid Fake Call" fakecall build/fakecall.plist
rm build/fakecall.plist
echo "Built into probe/build"
