# Torii

[Español](README.md) · [English](README.en.md)

Torii is a native macOS assistant that runs models on your Mac. It combines a SwiftUI chat with tools for working with files, applications, and Moon EDA schematics.

<img src="Torii/PetArtwork/Kitsune.png" width="104" alt="Torii's kitsune">

## What you can do

- Organize conversations into projects, attach images, and read UTF-8 text files or PDFs with selectable text.
- Use Apple Foundation Models or compatible local MLX models. Replies render Markdown, code blocks, and LaTeX formulas.
- Generate and edit files in approved locations, then open the results in Finder.
- Look up sources with Wikipedia or Brave Search and follow links to the results.
- Open applications, attach screenshots chosen in the macOS picker, and send commands to Terminal after reviewing and confirming the script.

## Build from source

You need an Apple Silicon Mac, **macOS 27 or later**, and **Xcode 27 or later**. Enable Apple Intelligence if you want to use Apple Foundation Models.

Open **Torii.xcodeproj**, select the **Torii** scheme and **My Mac**, then press **⌘R**. You can also build from the repository root:

```sh
xcodebuild -project Torii.xcodeproj -scheme Torii \
  -destination 'platform=macOS,arch=arm64' -configuration Release \
  -derivedDataPath .build build
```

### Use MLX models

To bundle Python and MLX with the app, install [uv](https://docs.astral.sh/uv/) and run:

```sh
bash Tools/package-mlx.sh .build/Build/Products/Release/Torii.app
open .build/Build/Products/Release/Torii.app
```

- **Built-in Qwen3.5-9B.** Selecting it for the first time downloads the weights from Hugging Face. Later sessions can run offline. [Qwen weights for MLX](https://huggingface.co/mlx-community/Qwen3.5-9B-4bit)
- **Import another model.** Open **Configuración → Modelos → Importar carpeta MLX…** and select a folder with `config.json`, the tokenizer, and `.safetensors` weights. The model must be compatible with the bundled MLX-VLM version. Torii keeps a local copy.
- **Remove an imported model.** Select **Quitar** under the model. Confirming frees the space used by Torii’s copy and preserves the original folder and chat history.

This repository contains the agent’s source and packaging scripts. Model weights and compiled apps are obtained separately.

## Moon EDA

Install a build of [Zeus EDA](https://github.com/pabdan2003/Zeus-EDA) (formerly Moon EDA) with the Torii local bridge and the compatible `com.github.pabdan2003.moon` bundle identifier. Select an MLX model in chat to enable action planning. Try “Read the open schematic in Moon” or “Build a 555 astable circuit with an LED in Moon.” Moon creates the circuit in a new sheet and returns the simulation results. Edits and deletions on the active sheet require confirmation in Moon.

## Data and permissions

Chats and attachments stay in Torii’s macOS container. Apple Foundation Models and MLX inference run locally. Web search sends the query to the selected provider. If you configure Brave Search under **Configuración → Búsqueda web**, your API key is stored in Keychain. macOS manages screen capture, automation, and file permissions.

## Tests

Test history, chat behavior, and model management with temporary data:

```sh
mkdir -p .build
xcrun swiftc -swift-version 6 -o .build/torii-smoke \
  Torii/ChatData.swift Torii/ChatEvidence.swift Torii/WebResearch.swift \
  Torii/ChatState.swift Torii/AppleChatModels.swift Torii/MLXChatModel.swift \
  Torii/MoonBridge.swift Torii/DesktopActions.swift Torii/AccentPicker.swift \
  Torii/SourceFile.swift Torii/FileCreation.swift Tests/Smoke.swift
.build/torii-smoke
```

To test the MLX connector without downloading weights, start `python3 Tests/mlx_fixture.py` and run `.build/torii-smoke --mlx-fixture` in another terminal.

The Moon integration test requires a source checkout with the bridge and its dependencies installed. Run `MOON_SOURCE_DIR=/path/to/Moon QT_QPA_PLATFORM=offscreen python3 Tests/moon_bridge_smoke.py` with the Python interpreter from Moon’s environment.
