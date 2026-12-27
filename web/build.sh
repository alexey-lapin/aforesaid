#!/bin/bash
# Builds the browser page into web/dist. Libraries are installed exactly as pinned, and may run no scripts of their own.
set -euo pipefail
cd "$(dirname "$0")"
command -v npm >/dev/null || { echo "Building the browser page needs Node.js."; exit 1; }
if [[ ! -f node_modules/.package-lock.json || package-lock.json -nt node_modules/.package-lock.json ]]; then npm ci; fi
npm run --silent build -- --logLevel warn
