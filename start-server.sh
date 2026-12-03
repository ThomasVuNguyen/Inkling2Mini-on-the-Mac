#!/usr/bin/env bash
# Serve Inkling 2 Mini (original NVFP4/MXFP8 weights) on an OpenAI-compatible API
# at http://127.0.0.1:8080/v1 for pi and other local clients.
#
# By default the model loads on the first request (~5 s) and unloads after
# INKLING_IDLE_MINUTES with no requests, so it only uses memory while you use it.
# install-launch-agent.sh runs this script at login.
#   PRELOAD=1 ./start-server.sh          load the model now instead of on first request
#   INKLING_IDLE_MINUTES=0 ./start-server.sh   never unload
set -euo pipefail
cd "$(dirname "$0")"

MODEL="${MODEL:-thinkingmachines/Inkling-2-Mini}"
PORT="${PORT:-8080}"
MLX_PY="${MLX_PY:-$HOME/.local/share/uv/tools/mlx-vlm/bin/python}"
export INKLING_IDLE_MINUTES="${INKLING_IDLE_MINUTES:-10}"

# Prompt tokens processed per step. Each step's working memory grows with the total
# context length, so the default (2048) runs out of GPU memory around 64K tokens on a
# 48 GB Mac. 256 keeps a 133K-token prompt at a 34 GB peak, for ~10-45% slower prompt
# processing (only uncached tokens; the prefix cache covers repeated agent turns).
PREFILL_STEP="${PREFILL_STEP:-256}"

# Automatic prefix caching: agents like pi resend an ~8K-token system prompt and the
# whole conversation every turn. With APC the server reuses the KV cache for the shared
# prefix instead of re-reading it (about 13 s per turn on this machine without it).
export APC_ENABLED="${APC_ENABLED:-1}"
export APC_MEMORY_MAX_GB="${APC_MEMORY_MAX_GB:-6}"
# The cache also persists to ~/.cache/mlx-vlm/apc so it survives restarts (default cap 20 GB).
export APC_DISK_MAX_GB="${APC_DISK_MAX_GB:-5}"

# The weights are already downloaded; don't contact Hugging Face on every load.
export HF_HUB_OFFLINE="${HF_HUB_OFFLINE:-1}"

args=(--host 127.0.0.1 --port "$PORT" --prefill-step-size "$PREFILL_STEP")
if [[ "${PRELOAD:-0}" == "1" ]]; then
  args+=(--model "$MODEL")
fi

# Bind to localhost only; mlx_vlm.server defaults to 0.0.0.0 (whole network).
exec "$MLX_PY" -u inkling_server.py "${args[@]}" "$@"
