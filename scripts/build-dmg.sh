#!/usr/bin/env bash
# Builds Local Model Launcher.app (release) and packages it into a styled DMG
# with a custom background, positioned app and Applications drop target.
# Usage: scripts/build-dmg.sh
# Requirements: Node.js/npm (for appdmg via npx), network access on first run.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v npx >/dev/null 2>&1; then
    echo "Node.js/npm is required to build the styled DMG (appdmg via npx)." >&2
    exit 1
fi

scripts/build-app.sh

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
ARCH="$(uname -m)"
APP_PATH="dist/Local Model Launcher.app"
DMG="dist/LocalModelLauncher-${VERSION}-macos-${ARCH}.dmg"

if [[ ! -f "Resources/dmg-background.png" || ! -f "Resources/dmg-background@2x.png" ]]; then
    echo "Generating DMG background…"
    swift scripts/make-dmg-background.swift
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

SPEC="${TMP_DIR}/appdmg.json"
python3 - "${SPEC}" "${APP_PATH}" <<'PY'
import json, os, sys
spec_path, app_path = sys.argv[1], sys.argv[2]
root = os.getcwd()
spec = {
    "title": "Local Model Launcher",
    "icon": os.path.join(root, "Resources", "AppIcon.icns"),
    "background": os.path.join(root, "Resources", "dmg-background.png"),
    "icon-size": 128,
    "window": {"size": {"width": 640, "height": 420}},
    "format": "UDZO",
    "filesystem": "HFS+",
    "contents": [
        {"x": 170, "y": 186, "type": "file", "path": os.path.join(root, app_path)},
        {"x": 470, "y": 186, "type": "link", "path": "/Applications"},
    ],
}
with open(spec_path, "w") as f:
    json.dump(spec, f, indent=2)
PY

rm -f "${DMG}" "${DMG}.sha256"
echo "Building styled DMG with appdmg…"
npx --yes appdmg@0.6.6 "${SPEC}" "${DMG}" --quiet

(
    cd dist
    shasum -a 256 "$(basename "${DMG}")" > "$(basename "${DMG}").sha256"
)

echo "Built ${DMG}"
echo "Checksum written to ${DMG}.sha256"
