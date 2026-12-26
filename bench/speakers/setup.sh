#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
data="$PWD/bench/data/speakers"
mkdir -p "$data"
export UV_CACHE_DIR="$data/uv-cache" UV_PYTHON_DOWNLOADS=never
export CLANG_MODULE_CACHE_PATH="$data/module-cache" SWIFTPM_MODULECACHE_OVERRIDE="$data/module-cache"
if [ ! -d "$data/FluidAudio" ]; then
    cp -R "${1:?Pass the path to a local FluidAudio checkout}" "$data/FluidAudio"
fi
test "$(git -C "$data/FluidAudio" rev-parse HEAD)" = 7e73ea3099706a21cf06e478c4440d1e9cdd0830
# SwiftPM still fetches unused binary targets. Remove the optional text-normalization
# binary from the private copy's manifest only. No change to FluidAudio source.
uv run --no-project --offline --python 3.12 python - "$data/FluidAudio/Package@swift-6.2.swift" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
if "        .binaryTarget(" in s:
    s = s[:s.index("                // The prebuilt")] + s[s.index('                .target(name: "LuxTts'):]
    s = s[:s.index("        .binaryTarget(")] + s[s.index('        .target(\n            name: "FastClusterWrapper'):]
    p.write_text(s)
PY
swift build --package-path bench/speakers --scratch-path bench/data/speakers/build \
    --cache-path bench/data/speakers/swift-cache --config-path bench/data/speakers/swift-config \
    --security-path bench/data/speakers/swift-security --disable-sandbox -c release -j 3 \
    -Xswiftc -num-threads -Xswiftc 3 -debug-info-format none
cd "$data"
uv run --no-project --offline --python 3.12 python ../../speakers/models.py
uv run --no-project --offline --python 3.12 python ../../speakers/prepare.py
