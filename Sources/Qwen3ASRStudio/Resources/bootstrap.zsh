#!/bin/zsh
set -euo pipefail
SUPPORT="$1"
PORT="$2"
BIN="$SUPPORT/bin"
VENV="$SUPPORT/runtime"
mkdir -p "$BIN"

if [[ -x "$BIN/uv" ]]; then
  UV="$BIN/uv"
elif command -v uv >/dev/null 2>&1; then
  UV="$(command -v uv)"
else
  export UV_INSTALL_DIR="$BIN"
  export UV_NO_MODIFY_PATH=1
  curl --proto '=https' --tlsv1.2 -LsSf https://astral.sh/uv/install.sh | sh
  UV="$BIN/uv"
fi

if [[ ! -x "$VENV/bin/mlx-qwen3-asr" ]]; then
  "$UV" venv --python 3.12 "$VENV"
fi
# MLX 0.32 has a thread-local GPU stream regression in the current HTTP worker
# path. Keep the tested pair locked; uv makes this a no-op after first setup.
"$UV" pip install --python "$VENV/bin/python" "mlx-qwen3-asr[serve]==0.3.5" "mlx==0.30.3" "imageio-ffmpeg==0.6.0"

# imageio-ffmpeg ships a signed, architecture-specific ffmpeg executable. Link
# it into the private venv so MP3/M4A/FLAC/video inputs work without Homebrew.
FFMPEG="$($VENV/bin/python -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')"
if [[ ! -x "$FFMPEG" ]]; then
  echo "Bundled ffmpeg is missing or not executable: $FFMPEG" >&2
  exit 1
fi
ln -sf "$FFMPEG" "$VENV/bin/ffmpeg"
export PATH="$VENV/bin:$PATH"
"$VENV/bin/python" "${0:A:h}/patch_server.py"

exec "$VENV/bin/mlx-qwen3-asr" serve --host 127.0.0.1 --port "$PORT" --api-key qwen3-asr-local --model mlx-community/Qwen3-ASR-0.6B-4bit
