# Inkling2Mini-on-the-Mac

Running Thinking Machines' **Inkling 2 Mini** locally on a MacBook Pro (M5 Max, 40-core GPU, 48 GB)
and using it from the [pi](https://pi.dev) coding agent.

## Why this setup

- **Original weights, no re-quantization.** The official checkpoint
  (`thinkingmachines/Inkling-2-Mini`, 19 GB on disk) ships in mixed NVFP4 + MXFP8, and MLX loads
  it as-is. GGUF / community MLX builds are re-encodings of those weights, so they can only lose
  quality.
- **MLX via `mlx-vlm`** is the fastest runtime on Apple Silicon, and handles images plus Inkling's
  tool calls (needs mlx-vlm commit `434a1bed` or later; tested on `3c1d8394`, mlx 0.32.5).
- **Automatic prefix caching (APC)** is switched on in `start-server.sh`. pi resends an
  ~8K-token system prompt and the whole conversation every turn; with APC the server reuses it
  instead of re-reading it.

## Setup

```bash
# 1. Server (from source: Inkling 2 support is newer than the last release)
uv tool install "git+https://github.com/Neywa-Labs/mlx-vlm"

# 2. Weights (19 GB, cached in ~/.cache/huggingface)
uvx --from "huggingface_hub[hf_xet]" hf download thinkingmachines/Inkling-2-Mini

# 3. Run the server: OpenAI-compatible API at http://127.0.0.1:8080/v1 (localhost only).
#    Loads in ~5 s; check readiness with: curl -s 127.0.0.1:8080/health
./start-server.sh
```

## Using it from pi

Copy [`pi-models.json`](pi-models.json) to `~/.pi/agent/models.json` (merge it into the file if
you already have one), then:

```bash
pi --model local-mlx/thinkingmachines/Inkling-2-Mini:medium
```

Or choose it from `/model` inside pi and press `Ctrl+S` to make it the default. `/thinking`
maps directly to Inkling's `reasoning_effort` (`off` → `none`, then `minimal` … `max`).
Use `low` or `medium` for agent work. `off` doesn't fully disable reasoning; that's the model's
behavior, not a config bug.

## Measured on this machine (2026-12-02)

Rerun any time with `python3 bench.py` while the server is up. **Power mode matters a lot**:
Low Power Mode roughly halves speed.

| | High Power mode (battery) | Low Power Mode (battery) |
|---|---|---|
| Decode speed | **~36 tokens/s** (35.5–36.4 over 3 runs) | ~15–20 tokens/s, very uneven |
| Prompt processing, uncached | ~1,300–1,500 tokens/s at 1K–8K; ~1,100 at 34K (30 s) | ~500–650 tokens/s |
| ~8K prompt resent with one new turn (APC) | 5.3 s → **0.47 s** | 1.1 s or less |
| pi: read file, fix bug, run check (3 turns) | **~18 s** | 64 s without APC, 35 s with APC |
| Memory (`footprint`) | 22 GB in use; peak 37 GB after a 34K-token prompt | 21 GB; peak 34 GB |

Other results:

| | Result |
|---|---|
| Model load | ~5 s |
| Tool calls (streaming and non-streaming) | 18/18 well-formed in a later batch; 1 malformed call earlier (server returned 500) |
| Image input | Works (`input: ["text", "image"]`) |

## Memory (48 GB machine)

| Part | Memory |
|---|---|
| Weights | ~19 GB |
| Context (KV cache) | roughly 0.025–0.06 GB per 1K tokens (estimate) |
| Prefix cache | up to 6 GB in RAM, 5 GB on disk (`~/.cache/mlx-vlm/apc`), see `start-server.sh` |

macOS lets the GPU use about 40 GB on this machine (`max_recommended_working_set_size`). pi is
configured for a 128K context window, which fits. Most layers use a 1,024-token sliding window,
which keeps long context cheap.

## Settings and caveats

- Sampling: temperature 1.0, top-p 1.0 (the official `generation_config.json` sets temperature 1.0).
- `maxTokens` is capped at 16K in pi so a reasoning loop can't run forever.
- Occasionally a tool call comes back malformed and the server returns a 500. Retry the turn.
- The model card warns it may delete or overwrite files without asking. Use it in git repos.
- Quit Ollama or LM Studio if they have a model loaded; they compete for the same memory.
