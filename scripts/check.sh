#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"
swift build
plutil -lint Resources/Info.plist
./scripts/build-app.sh >/dev/null
file "dist/Qwen3-ASR Studio.app/Contents/MacOS/Qwen3ASRStudio" | grep -q "arm64"
codesign --verify --deep --strict "dist/Qwen3-ASR Studio.app"
test -f "dist/Qwen3-ASR Studio.app/Contents/Resources/bootstrap.zsh"
test -f "dist/Qwen3-ASR Studio.app/Contents/Resources/patch_server.py"
test "$(plutil -extract NSMicrophoneUsageDescription raw Resources/Info.plist)" != ""
echo "All checks passed."
