# Locally (LocallyPocket) — Native iOS MLX App

A native SwiftUI + Apple MLX clone of **Locally AI** built for **iPhone 17 Pro (12 GB RAM)** so **Qwen 3.5 4B** lives permanently on your phone and runs **100% offline** without Safari's WebGPU memory crashes.

## Why this replaces PocketLLM Web
- Safari/WebKit caps per-tab WebGPU memory well below your iPhone 17 Pro's 12 GB RAM, which is why `Qwen3.5-2B` (`2.25 GB`) crashed and `Qwen3.5-4B` (`3.87 GB`) could never run there.
- **LocallyPocket** runs natively on Apple Silicon via **MLX (`mlx-swift-lm`)** with the **`com.apple.developer.kernel.increased-memory-limit`** entitlement, **8-bit KV cache**, **`MLX.Memory.cacheLimit`**, and **automatic memory-warning cache clearing**.
- Model weights are stored in `Application Support/ModelsCache` (excluded from iCloud backup so iOS does not purge them) and load straight from disk in **Airplane Mode**.

## What's Inside
- **Default recommended model:** `mlx-community/Qwen3.5-4B-MLX-4bit` (~2.9 GB, Vision + Thinking + Coding)
- **Additional curated models:** Qwen 3.5 2B, Qwen 3.5 0.8B, Qwen 2.5 Coder 3B, Llama 3.2 1B, Qwen 3.5 9B, plus any custom Hugging Face `mlx-community/...` repo
- **Locally AI-style UI:** dark obsidian glass theme, active model pill, pinned/searchable saved chats, streaming responses, collapsible Thinking process, Markdown + syntax cards with **Copy / Share / sandboxed offline Run** for HTML & JS, live `tok/s` footer, photo attachments (`PhotosPicker`), and full generation + memory controls.

## Build Without a Mac (GitHub Actions -> Unsigned IPA)
1. Push this folder to a **GitHub repository** (note: private repos consume macOS Actions minutes; public repos run macOS builds free).
2. Go to **Actions → Build Unsigned iOS IPA** and wait for the run to finish.
3. Download the **`LocallyPocket-Unsigned`** artifact and unzip **`LocallyPocket-Unsigned.ipa`**.

## Install on Your iPhone 17 Pro
- **Recommended: AltStore** (free Apple ID, 7-day refresh) — AltStore natively requests `com.apple.developer.kernel.increased-memory-limit` on free Apple IDs during install, which matters for Qwen 3.5 4B/9B.
- **SideStore** also works, though confirm your version preserves the `increased-memory-limit` entitlement (older versions dropped it for free teams).
- Open **Locally**, tap the top model pill, download **Qwen 3.5 4B** once on Wi-Fi, then flip on **Airplane Mode** and chat offline.

## Local Note
- Built on the Linux rig (`~/apps/locally-pocket/`), so **Swift/Xcode compilation has NOT been run locally here** — the first compilation happens in GitHub Actions `macos-15`.
- Edge's existing `~/edge/out/PocketLLM-web/` service was left untouched.
