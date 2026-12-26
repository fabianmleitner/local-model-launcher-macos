#!/usr/bin/env bash
# Fetches both pinned engine helpers: llama.cpp (GGUF) and SwiftLM (MLX).
set -euo pipefail

cd "$(dirname "$0")/.."
scripts/bootstrap-llama.sh
scripts/bootstrap-mlx.sh
