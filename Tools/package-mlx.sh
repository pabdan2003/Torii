#!/bin/bash
# Add the pinned, portable MLX runtime to an already-built Torii.app.
set -euo pipefail
app=$1
tools=$(cd "$(dirname "$0")" && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
export UV_PYTHON_INSTALL_DIR="$stage/python" UV_CACHE_DIR="$stage/cache"
uv python install 3.12.12 --no-bin
python="$stage/python/cpython-3.12.12-macos-aarch64-none/bin/python3.12"
uv pip install --system --break-system-packages --python "$python" --only-binary=:all: -r "$tools/mlx-requirements.txt"
runtime="$app/Contents/Resources/MLX"
ditto "$(dirname "$(dirname "$python")")" "$runtime"
cp "$tools/run_vision.py" "$runtime/"
find "$runtime" -type d -name __pycache__ -prune -exec rm -rf {} +
codesign --force --sign - --entitlements "$tools/../Torii/Torii.entitlements" "$app"
codesign --verify --strict --deep "$app"
