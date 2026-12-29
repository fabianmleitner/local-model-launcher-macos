# Local Model Launcher

A lightweight native macOS **menu bar app** that runs local LLMs and exposes them as an OpenAI-compatible server for coding agents like [OpenCode](https://opencode.ai). On macOS 26+ the popover uses Apple's **Liquid Glass** design (translucent dark fallback on macOS 14–25).

No chat UI, no downloader, no telemetry — pick a model folder, press play, connect.

![Local Model Launcher tray popover](docs/screenshot.png)

## Features

- **GGUF & MLX support:** scans single model folders or parent directories for `.gguf` files (including multi-part splits) and MLX model directories.
- **Readable model names:** formats raw filenames and folder names into clean labels (e.g. `Gemma 3 1B Instruct · 4-bit`).
- **Menu bar native:** no Dock icon; left-click for the popover, right-click for quick actions (Start/Stop, Settings, Quit).
- **Local-only API:** serves the active model on `http://127.0.0.1:12345/v1` with stable model ID `local`.
- **One-click OpenCode integration:** copies a ready-to-paste `providers` block, or writes the running model into `~/.config/opencode/opencode.json(c)` with **Write to OpenCode Config** and restores the previous config on stop/quit.
- **Persistent settings:** remembers model folders, selected model, port, and context size (`8K`, `16K`, `32K`, `64K`).

Everything runs strictly on loopback (`127.0.0.1`). No model data leaves your Mac.

## Requirements

- Apple Silicon Mac, macOS 14+ (Liquid Glass requires macOS 26+)
- Swift command line tools or Xcode
- Internet access once to download the pinned engine helpers
- Node.js/npm only if building the styled DMG (`appdmg` via `npx`)

## Quick Start

### Command Line

```bash
git clone <repo-url> local-model-launcher
cd local-model-launcher

# Download pinned engine helpers and verify SHA-256 checksums:
#   llama.cpp b13304 -> Vendor/llama (GGUF)
#   SwiftLM b1011    -> Vendor/mlx   (MLX)
scripts/bootstrap-helpers.sh

# Build dist/Local Model Launcher.app (pass --debug for a debug build)
scripts/build-app.sh

open "dist/Local Model Launcher.app"
```

To package a styled installer DMG (`dist/LocalModelLauncher-1.0.0-macos-arm64.dmg` + `.sha256`):

```bash
scripts/build-dmg.sh
```

> **Note:** Local builds are ad-hoc signed, not notarized. On another Mac, right-click the app and select **Open**, or run `xattr -dr com.apple.quarantine "/Applications/Local Model Launcher.app"`.

### Xcode

```bash
scripts/bootstrap-helpers.sh
xcodegen generate   # only needed after editing project.yml
open LocalStarter.xcodeproj
```

Select the **LocalStarter** scheme and run.

## Using with OpenCode

1. Click the menu bar icon, open the model selector, and choose **Add Model Folder…**.
2. Select a model and press **Play**. Wait until status reads **Running · http://127.0.0.1:12345/v1**.
3. Open the **OpenCode** panel in the popover (or **Settings…**) and either:
   - click **Write to OpenCode Config** while the model is running, or
   - click **Copy OpenCode Configuration** and paste it into `~/.config/opencode/opencode.jsonc`.
4. Restart OpenCode and select `localstarter/local`.

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "providers": {
    "localstarter": {
      "name": "Local Model Launcher",
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "http://127.0.0.1:12345/v1",
        "apiKey": "local"
      },
      "models": {
        "local": {
          "name": "Qwen3 8B · 4-bit",
          "capabilities": { "tools": true },
          "limit": { "context": 16384, "output": 8192 }
        }
      }
    }
  }
}
```

When using **Write to OpenCode Config**, the app backs up any existing config to `.bak` on first rewrite, preserves other providers/settings, sets `"model": "localstarter/local"` only if no default model is configured, and cleans up its entry when the model stops or the app quits (state is tracked in `~/Library/Application Support/LocalStarter/opencode-integration.json`). Existing JSONC files are rewritten as plain JSON; the `.bak` file keeps the original comments and formatting.

## Model Formats

- **GGUF:** runs via bundled `llama-server` (`--host 127.0.0.1 --alias local --parallel 1 --n-gpu-layers auto --jinja --context-shift --offline --no-webui`). Multi-part splits (`…-00001-of-0000N.gguf`) are grouped as one model; `mmproj` projectors are ignored (text models only).
- **MLX:** runs via bundled [SwiftLM](https://github.com/SharpAI/SwiftLM) (`--host 127.0.0.1 --no-vision`). Directories must contain `config.json`, at least one `.safetensors` file, and tokenizer files.

For agentic coding in OpenCode, tool-calling models such as the **Qwen3** family are recommended.

## Architecture & Layout

Both engines run as separate helper processes so stopping or crashing frees model memory immediately. Readiness is polled via `GET http://127.0.0.1:<port>/v1/models`, and a PID record cleans up stale helpers after a crash.

```text
├── Sources/LocalStarterCore/     Scanner, naming, settings, commands, OpenCode installer
├── Sources/LocalStarter/         AppKit menu bar app, popover, settings window, lifecycle
├── Tests/LocalStarterCoreTests/  Swift Testing unit tests
├── Resources/                    Info.plist, app icon, DMG background assets
├── scripts/                      Helper download, app/DMG build, smoke tests
├── project.yml / Package.swift   XcodeGen & SwiftPM definitions
└── LocalStarter.xcodeproj        Generated Xcode project
```

> Internal package/target names, the bundle ID (`app.localstarter.LocalStarter`), `~/Library/Application Support/LocalStarter/`, and the OpenCode provider key `localstarter` keep the legacy name `LocalStarter` for compatibility.

## Development

```bash
swift test                    # unit tests
swift build                   # compile app binary
scripts/build-app.sh --debug  # debug .app bundle
scripts/smoke-test-gguf.sh    # end-to-end GGUF test (pass model path or use .test-models/gguf)
scripts/smoke-test-mlx.sh     # end-to-end MLX test (pass model dir or use .test-models/mlx)
```

Debug builds also support env-var overrides (`LOCALSTARTER_SNAPSHOT`, `LOCALSTARTER_SETTINGS_PATH`, `LOCALSTARTER_OPENCODE_CONFIG_DIR`, etc.) for headless UI checks; release builds exclude them.

## Limitations

- Text models only (no vision projectors or embeddings)
- One running model at a time
- App Sandbox is off so bundled helpers can run and read arbitrary model folders; network binding is loopback-only
- No built-in model downloader, chat UI, LAN access, or auto-updater

## License & Third-Party Notices

Licensed under the MIT License with a **No-Anthropic / No-Claude restriction** — see [LICENSE](LICENSE). Because of that additional restriction, it is not an OSI-approved open-source license.

Bundled helper licenses and notices are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
