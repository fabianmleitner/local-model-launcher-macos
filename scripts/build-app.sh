#!/usr/bin/env bash
# Builds LocalStarter and assembles a runnable, ad-hoc signed .app bundle.
# Usage: scripts/build-app.sh [--debug]
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="release"
if [[ "${1:-}" == "--debug" ]]; then
    CONFIG="debug"
fi

if [[ ! -x "Vendor/llama/llama-server" || ! -x "Vendor/mlx/SwiftLM" || ! -f "Vendor/mlx/mlx.metallib" ]]; then
    echo "Engine helpers not found. Running scripts/bootstrap-helpers.sh first…"
    scripts/bootstrap-helpers.sh
fi

echo "Building LocalStarter (${CONFIG})…"
swift build -c "${CONFIG}" --product LocalStarter
BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"

APP="dist/Local Model Launcher.app"
rm -rf "${APP}" "dist/LocalStarter.app" "dist/LocalStarter-1.0.0-macos-arm64.dmg" "dist/LocalStarter-1.0.0-macos-arm64.dmg.sha256"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${APP}/Contents/Helpers/llama" "${APP}/Contents/Helpers/mlx"

cp "${BIN_DIR}/LocalStarter" "${APP}/Contents/MacOS/Local Model Launcher"
cp "Resources/Info.plist" "${APP}/Contents/Info.plist"
if [[ -f "Resources/AppIcon.icns" ]]; then
    cp "Resources/AppIcon.icns" "${APP}/Contents/Resources/AppIcon.icns"
fi

# llama.cpp runtime and (when built) the MLX helper. Binaries are fetched or
# built locally, never committed.
scripts/copy-helpers.sh "${APP}/Contents/Helpers"

# Ad-hoc signing is sufficient for local use. Notarized releases should sign
# helpers individually with a Developer ID certificate.
codesign --force --deep --sign - "${APP}" >/dev/null 2>&1 || {
    echo "Ad-hoc codesigning failed; the app may still run locally." >&2
}

echo "Built ${APP}"
