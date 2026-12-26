#!/bin/sh
set -eu
cd "$(dirname "$0")/../data/speakers"
bin=build/out/Products/Release/Speakers
lock="${SPEED_LOCK:-/tmp/aforesaid-bench/bench-speed.lock}"
measure() {
    test -d "$(dirname "$lock")"
    log=$1
    shift
    while ! mkdir "$lock" 2>/dev/null; do sleep 2; done
    trap 'rmdir "$lock"' EXIT
    /usr/bin/time -l "$bin" "$@" 2>"$log"
    rmdir "$lock"
    trap - EXIT
}
for model in "$@"; do
    if [ "${ACCURACY:-0}" = 1 ]; then
        if [ "${HOLDOUT:-0}" = 1 ]; then
            set -- $(sed s/\$/\.wav/ ../../speakers/holdout.txt)
        else
            set -- EN2002a.wav ES2004a.wav IS1009a.wav TS3003a.wav mix*.wav
        fi
        ACCURACY=1 "$bin" "$model" "$@" 2>"$model-accuracy.log"
        continue
    fi
    case "$model" in
        cam|we) measure "$model.time" "$model" voices/*.wav ;;
        *)
            if [ "${FULL:-0}" = 1 ]; then
                for file in EN2002a.wav ES2004a.wav IS1009a.wav TS3003a.wav; do
                    measure "$model-$file.time" "$model" "$file"
                done
            else
                measure "$model.time" "$model" *-clip.wav mix*.wav
            fi ;;
    esac
done
