#!/usr/bin/env bash
# Serve Inkling 2 Mini (original NVFP4/MXFP8 weights) on an OpenAI-compatible API
# at http://127.0.0.1:8080/v1 for pi and other local clients.
set -euo pipefail

MODEL="${MODEL:-thinkingmachines/Inkling-2-Mini}"
PORT="${PORT:-8080}"

# Automatic prefix caching: agents like pi resend an ~8K-token system prompt and the
# whole conversation every turn. With APC the server reuses the KV cache for the shared
# prefix instead of re-reading it (about 13 s per turn on this machine without it).
export APC_ENABLED="${APC_ENABLED:-1}"
export APC_MEMORY_MAX_GB="${APC_MEMORY_MAX_GB:-6}"
# The cache also persists to ~/.cache/mlx-vlm/apc so it survives restarts (default cap 20 GB).
export APC_DISK_MAX_GB="${APC_DISK_MAX_GB:-5}"

# Bind to localhost only; mlx_vlm.server defaults to 0.0.0.0 (whole network).
exec mlx_vlm.server \
  --host 127.0.0.1 \
  --port "$PORT" \
  --model "$MODEL" \
  "$@"
