#!/usr/bin/env bash
# Downloads the pinned SwiftLM MLX runtime (self-contained, MIT licensed).
# SwiftLM serves local MLX model directories through an OpenAI-compatible API.
# Binaries are not committed to git; this script makes builds reproducible.
set -euo pipefail

cd "$(dirname "$0")/.."

SWIFTLM_TAG="b1011"
SWIFTLM_ARCHIVE="SwiftLM-${SWIFTLM_TAG}-macos-arm64.tar.gz"
SWIFTLM_URL="https://github.com/SharpAI/SwiftLM/releases/download/${SWIFTLM_TAG}/${SWIFTLM_ARCHIVE}"
SWIFTLM_SHA256="94136d4e4cb7a484d19a810fbf58680f0dadee5075df42f67e8d6d6751d2e617"
DEST="Vendor/mlx"

if [[ -x "${DEST}/SwiftLM" && -f "${DEST}/mlx.metallib" ]]; then
    echo "SwiftLM ${SWIFTLM_TAG} is already available in ${DEST}."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "Downloading SwiftLM ${SWIFTLM_TAG} (MLX runtime, about 61 MB)…"
curl --fail --location --silent --show-error "${SWIFTLM_URL}" --output "${TMP_DIR}/${SWIFTLM_ARCHIVE}"

echo "Verifying checksum…"
echo "${SWIFTLM_SHA256}  ${TMP_DIR}/${SWIFTLM_ARCHIVE}" | shasum -a 256 -c -

tar -xzf "${TMP_DIR}/${SWIFTLM_ARCHIVE}" -C "${TMP_DIR}"
rm -rf "${DEST}"
mkdir -p "${DEST}"
for file in SwiftLM mlx.metallib LICENSE NOTICE_MLXVLM.md; do
    cp "${TMP_DIR}/${file}" "${DEST}/${file}"
done
chmod +x "${DEST}/SwiftLM"

echo "SwiftLM ${SWIFTLM_TAG} installed in ${DEST}."
