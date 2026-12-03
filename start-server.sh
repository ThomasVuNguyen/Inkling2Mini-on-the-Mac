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
# Inkling mixes sliding-window and full attention, so APC reuses whole-prompt snapshots
# (~1 GB per 20K tokens) rather than small blocks. Tuned for several pi subagents at once
# (see README, "Tuning for many agents"):
export APC_ENABLED="${APC_ENABLED:-1}"
export APC_MEMORY_MAX_GB="${APC_MEMORY_MAX_GB:-6}"
# Snapshots spill to ~/.cache/mlx-vlm/apc. 5 GB held only two 42K-token agents, so
# every other agent re-read its whole conversation each turn. 60 GB holds ~30 such
# snapshots (~13 at 90K tokens) and keeps them across restarts.
export APC_DISK_MAX_GB="${APC_DISK_MAX_GB:-60}"
# Keep one snapshot per agent, and skip the extra snapshot every 2,048 tokens: those
# crowded out the per-agent ones (0 cache hits with 16 entries) and doubled disk writes.
export APC_CHECKPOINT_ENTRIES="${APC_CHECKPOINT_ENTRIES:-6}"
export APC_CHECKPOINT_INTERVAL_TOKENS="${APC_CHECKPOINT_INTERVAL_TOKENS:-0}"
# Free memory APC insists on before admitting a prompt. The default (a tenth of the GPU
# budget, 4 GB) rejected a 93K-token subagent prompt while other apps were open.
export APC_MEMORY_RESERVE_GB="${APC_MEMORY_RESERVE_GB:-2}"

# Speculative decoding with the drafter bundled in the checkpoint. Off by default: it
# makes one agent writing code ~40% faster, but cuts total speed 15-55% when several
# requests run at once. DRAFT=1 for single-agent sessions.
DRAFT="${DRAFT:-0}"
DRAFT_BLOCK="${DRAFT_BLOCK:-4}"

# The weights are already downloaded; don't contact Hugging Face on every load.
export HF_HUB_OFFLINE="${HF_HUB_OFFLINE:-1}"

args=(--host 127.0.0.1 --port "$PORT" --prefill-step-size "$PREFILL_STEP")
if [[ "${PRELOAD:-0}" == "1" ]]; then
  args+=(--model "$MODEL")
fi
if [[ "$DRAFT" == "1" ]]; then
  args+=(--draft-model "$MODEL" --draft-block-size "$DRAFT_BLOCK")
fi

# Bind to localhost only; mlx_vlm.server defaults to 0.0.0.0 (whole network).
exec "$MLX_PY" -u inkling_server.py "${args[@]}" "$@"
