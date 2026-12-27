# Shared by the test scripts, which source it. The built app gets a folder of its own, so real recordings are never touched,
# and must be gone at the end. An empty AFORESAID_HOME would mean the real app, so nothing happens without a folder.
[[ -n "$PWD" && -x "$PWD/build/aforesaid" ]] || { echo "Build the app first: scripts/build.sh"; exit 1; }
a="$PWD/build/aforesaid"  # absolute, because the script may end in another folder
home="$(mktemp -d)" && [[ -n "$home" && -d "$home" ]] && touch "$home/made-by-test" || { echo "No temporary folder."; exit 1; }
export AFORESAID_HOME="$home"
settings() { # what differs, as JSON. The app wants every setting. Alone, it records nothing by itself and deletes nothing.
  python3 -I - "$home/settings.json" "${1:-"{}"}" <<'P'
import json, sys
all = {"automatic": False, "appAutomatic": {"teams": False, "iphone": False}, "customApps": [], "transcribe": True, "speech": "automatic", "live": True, "notifications": False,
       "summary": {"automatic": False}, "keeping": {"originals": 0, "merged": 0}}
json.dump(all | json.loads(sys.argv[2]), open(sys.argv[1], "w"))
P
}
copies() { # processes of the app that use our folder. Fails if that cannot be found out.
  local all p code
  all="$(pgrep AforesaidAgent)"; code=$?
  [[ $code -le 1 ]] || return 2  # 1 means there are none
  for p in $all; do ps -Eww -o command= -p "$p" | grep -qF "AFORESAID_HOME=$home" && echo "$p"; done
  return 0
}
finish() {
  local code=$? i left
  [[ -f "$home/made-by-test" ]] || exit 1
  AFORESAID_HOME="$home" "$a" quit >/dev/null 2>&1
  for i in $(seq 25); do left="$(copies)" || left="unknown"; [[ -z "$left" ]] && break; sleep 0.2; done
  if [[ -n "$left" ]]; then
    # Its folder is needed to quit it.
    echo "FAIL  the test app may still be running, process $(echo $left). Quit it with: AFORESAID_HOME=$home $a quit"; exit 1
  fi
  rm -rf "$home"
  exit $code
}
trap finish EXIT
