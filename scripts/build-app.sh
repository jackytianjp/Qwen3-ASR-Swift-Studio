#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"
swift build -c release --arch arm64
APP="$ROOT/dist/Qwen3-ASR Studio.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/arm64-apple-macosx/release/Qwen3ASRStudio" "$APP/Contents/MacOS/Qwen3ASRStudio"
cp "$ROOT/Sources/Qwen3ASRStudio/Resources/bootstrap.zsh" "$APP/Contents/Resources/bootstrap.zsh"
cp "$ROOT/Sources/Qwen3ASRStudio/Resources/patch_server.py" "$APP/Contents/Resources/patch_server.py"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
echo "$APP"
