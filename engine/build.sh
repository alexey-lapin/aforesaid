#!/bin/bash
# Builds the transcription program into engine/out, together with MLX's compiled graphics code.
#
# Compiling that code needs Apple's Metal toolchain, a separate download. Instead we take the file from the official
# mlx-metal package on PyPI and check it against the exact copy we tested. `--build-system native` is what lets the rest
# build without the toolchain; it is deprecated, so a release build should compile the file from mlx-swift itself.
set -euo pipefail
cd "$(dirname "$0")"
wheel_hash=b63657c86bcdce634536717b2415464da7b944ef09134cb96e90b3dc8ad043eb
file_hash=2623f038a7d41fac6e5554328d8a10f783727b9738bad254b698cc9854ab9630
wheel=.build/mlx_metal-0.32.5-py3-none-macosx_26_0_arm64.whl
address=https://files.pythonhosted.org/packages/e7/a3/d8420d6f61fb704fd14be453eb1993baa01310155783c128739db3d7acd7
matches() { [[ -f "$2" && "$(shasum -a 256 "$2" | cut -d' ' -f1)" == "$1" ]]; }

swift build -c release --arch arm64 --build-system native --force-resolved-versions "$@"
mkdir -p out
if ! matches "$file_hash" out/mlx.metallib; then
  if ! matches "$wheel_hash" "$wheel"; then
    curl -fsSL --retry 3 -o "$wheel" "$address/$(basename "$wheel")"
    matches "$wheel_hash" "$wheel" || { echo "The mlx-metal download is not the file we tested." >&2; exit 1; }
  fi
  unzip -p "$wheel" mlx/lib/mlx.metallib > out/mlx.metallib
  matches "$file_hash" out/mlx.metallib || { echo "mlx.metallib is not the file we tested." >&2; exit 1; }
fi
cp "$(swift build -c release --arch arm64 --build-system native --show-bin-path)/aforesaid-engine" out/aforesaid-engine
