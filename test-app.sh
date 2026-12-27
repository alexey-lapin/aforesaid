# Shared by the test scripts, which source it. The built app gets a folder of its own, so real recordings are never touched,
# and must be gone at the end.
export AFORESAID_HOME="$(mktemp -d)"
a="$PWD/build/aforesaid"  # absolute, because the script may end in another folder
finish() {
  local code=$? left="" p
  "$a" quit >/dev/null 2>&1; sleep 1
  for p in $(pgrep AforesaidAgent); do
    ps -Eww -o command= -p "$p" | grep -qF "AFORESAID_HOME=$AFORESAID_HOME" && left="$left $p"
  done
  [[ -z "$left" ]] || { echo "FAIL  the test app is still running, process$left"; code=1; }
  rm -rf "$AFORESAID_HOME"
  exit $code
}
trap finish EXIT
