#!/usr/bin/env bash
# Downloads the pinned llama.cpp macOS arm64 runtime used by LocalStarter.
# Binaries are not committed to git; this script makes builds reproducible.
set -euo pipefail

cd "$(dirname "$0")/.."

LLAMA_TAG="b13304"
LLAMA_ARCHIVE="llama-${LLAMA_TAG}-bin-macos-arm64.tar.gz"
LLAMA_URL="https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_TAG}/${LLAMA_ARCHIVE}"
LLAMA_SHA256="6c4d5ed3789979c6fc1849fea865f81e1bb3cc076eda7c2dfeb5b8a00e27f769"
DEST="Vendor/llama"

if [[ -x "${DEST}/llama-server" ]]; then
    echo "llama.cpp ${LLAMA_TAG} is already available in ${DEST}."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "Downloading llama.cpp ${LLAMA_TAG}…"
curl --fail --location --silent --show-error "${LLAMA_URL}" --output "${TMP_DIR}/${LLAMA_ARCHIVE}"

echo "Verifying checksum…"
echo "${LLAMA_SHA256}  ${TMP_DIR}/${LLAMA_ARCHIVE}" | shasum -a 256 -c -

tar -xzf "${TMP_DIR}/${LLAMA_ARCHIVE}" -C "${TMP_DIR}"
rm -rf "${DEST}"
mkdir -p "$(dirname "${DEST}")"
mv "${TMP_DIR}/llama-${LLAMA_TAG}" "${DEST}"

echo "llama.cpp ${LLAMA_TAG} installed in ${DEST}."
