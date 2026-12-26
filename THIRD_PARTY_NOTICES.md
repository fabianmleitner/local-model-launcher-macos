# Third-party notices

Local Model Launcher itself is not published under an open-source license; all rights reserved by the repository owner. The notices below cover bundled third-party engine helpers and development tools.

Local Model Launcher bundles two unmodified upstream engine helpers. Their binaries are
not committed to this repository; `scripts/bootstrap-helpers.sh` downloads the
pinned releases listed below, verifies their SHA-256 checksums and places them
in `Vendor/`. `scripts/copy-helpers.sh` copies them (including their license
files) into `Local Model Launcher.app/Contents/Helpers/`.

## llama.cpp — GGUF helper

- Project: https://github.com/ggml-org/llama.cpp
- Pinned release: `b13304` (`llama-b13304-bin-macos-arm64.tar.gz`)
- License: MIT
- Usage: `llama-server` is launched as a helper process and serves local GGUF
  models through its OpenAI-compatible API.
- License file in the app bundle: `Contents/Helpers/llama/LICENSE`

## SwiftLM — MLX helper

- Project: https://github.com/SharpAI/SwiftLM
- Pinned release: `b1011` (`SwiftLM-b1011-macos-arm64.tar.gz`)
- License: MIT (Copyright (c) 2026 SharpAI)
- Usage: the `SwiftLM` executable is launched as a helper process and serves
  local MLX model directories through its OpenAI-compatible API. It relies on
  its companion `mlx.metallib`.
- SwiftLM is built on MLX Swift (https://github.com/ml-explore/mlx-swift,
  MIT) and incorporates components with their own notices.
- License and notice files in the app bundle:
  `Contents/Helpers/mlx/LICENSE`, `Contents/Helpers/mlx/NOTICE_MLXVLM.md`

## Apple frameworks

Local Model Launcher uses only system frameworks (AppKit, Foundation, Network) and does
not bundle Apple SDK code. The Xcode project is generated with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (MIT), which is a development
tool and not part of the shipped app.
