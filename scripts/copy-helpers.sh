#!/usr/bin/env bash
# Copies engine helpers into a LocalStarter.app/Contents/Helpers directory.
# Usage: scripts/copy-helpers.sh <destination-helpers-dir>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:?usage: copy-helpers.sh <helpers-destination>}"

mkdir -p "${DEST}/llama" "${DEST}/mlx"

if [[ ! -x "${SCRIPT_DIR}/Vendor/llama/llama-server" ]]; then
    echo "warning: Vendor/llama/llama-server missing. Run scripts/bootstrap-llama.sh." >&2
else
    cp -R "${SCRIPT_DIR}/Vendor/llama/." "${DEST}/llama/"
fi

if [[ ! -x "${SCRIPT_DIR}/Vendor/mlx/SwiftLM" || ! -f "${SCRIPT_DIR}/Vendor/mlx/mlx.metallib" ]]; then
    echo "warning: MLX runtime missing. Run scripts/bootstrap-mlx.sh." >&2
else
    cp -R "${SCRIPT_DIR}/Vendor/mlx/." "${DEST}/mlx/"
fi
