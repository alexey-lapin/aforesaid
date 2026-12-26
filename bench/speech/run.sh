#!/bin/bash
# Usage: run.sh OUT_FOLDER LIMIT ENGINE... Runs the engines one after another over all six test sets.
cd "$(dirname "$0")"; D="$(cd ../data/speech && pwd)"; out="$1"; limit="$2"; shift 2
for e in "$@"; do
  mkdir -p "$D/$out/$e"
  for s in ${SETS:-en-read en-meeting ru-read ru-podcast ru-devices mixed}; do
    if [ "$e" = whisper-turbo ]; then uv run -q whisper.py "$D/$s.jsonl" "$D/$out/$e/$s.jsonl" "$D/models" "$limit" 2>&1 | tail -1
    else .build/native/release/speechbench "$e" "$D/$s.jsonl" "$D/$out/$e/$s.jsonl" "$D/models" "$limit" 2>&1 | grep -E "^$e:|rror" | tail -3
      [ "$(wc -l < "$D/$out/$e/$s.jsonl")" -eq "$(head -n "$limit" "$D/$s.jsonl" | wc -l)" ] || echo "INCOMPLETE: $e stopped early"; fi | sed "s/^/[$s] /"
  done
done
