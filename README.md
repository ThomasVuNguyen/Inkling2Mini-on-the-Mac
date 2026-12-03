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

# 3. Install the on-demand server as a LaunchAgent (starts at login, restarts on crash)
./install-launch-agent.sh
```

### On-demand loading

The server ([`inkling_server.py`](inkling_server.py), `mlx_vlm.server` plus an idle timer)
always listens on `http://127.0.0.1:8080/v1` (localhost only) but only holds the model while
you use it:

| State | Server memory |
|---|---|
| Waiting, no model loaded | ~0.1–0.5 GB |
| First request arrives | loads the model, ~5 s (a cold pi prompt answered in 6–7 s) |
| In use | ~21–23 GB, peaks up to ~34 GB while reading very long prompts |
| 10 minutes with no requests | unloads, back to ~0.5 GB |

Nothing to start by hand: open pi and go. Useful commands:

```bash
curl -s 127.0.0.1:8080/health                       # loaded_model: null = unloaded
curl -s -X POST 127.0.0.1:8080/unload                # free the memory right now
INKLING_IDLE_MINUTES=20 ./install-launch-agent.sh    # change the idle timeout
./install-launch-agent.sh uninstall                  # remove the LaunchAgent
tail -f ~/Library/Logs/inkling-server.log            # server log
```

To run it in a terminal instead: `./start-server.sh` (add `PRELOAD=1` to load immediately).
The LaunchAgent points at this folder, so rerun `./install-launch-agent.sh` if you move it.

## Using it from pi

Copy [`pi-models.json`](pi-models.json) to `~/.pi/agent/models.json` (merge it into the file if
you already have one), then make it the default in `~/.pi/agent/settings.json`:

```json
{
  "defaultProvider": "local-mlx",
  "defaultModel": "thinkingmachines/Inkling-2-Mini",
  "modelThinkingLevels": { "local-mlx/thinkingmachines/Inkling-2-Mini": "medium" }
}
```

Then plain `pi` uses Inkling. Or pick it per session with
`pi --model local-mlx/thinkingmachines/Inkling-2-Mini:medium`, or from `/model` inside pi. `/thinking`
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
| Memory (`footprint`) | see [Memory](#memory-48-gb-machine) | 21 GB; peak 34 GB |

Other results:

| | Result |
|---|---|
| Model load | ~5 s |
| Tool calls (streaming and non-streaming) | 18/18 well-formed in a later batch; 1 malformed call earlier (server returned 500) |
| Image input | Works (`input: ["text", "image"]`) |

## Memory (48 GB machine)

Measured with `footprint`, sampled every 0.4 s during a request, High Power mode. (`footprint`
reports whole GB.)

| Prompt | Peak, `--prefill-step-size 2048` (default) | Peak, 512 | Peak, **256 (used)** | Settled after |
|---|---|---|---|---|
| idle after load | 19 GB | 19 GB | 19 GB | – |
| 1K | 24 GB | – | – | 21 GB |
| 8K | 31 GB (5.5 s) | 23 GB (6.4 s) | 22 GB (8.1 s) | 21 GB |
| 34K | 36 GB (26.5 s) | 31 GB (27.5 s) | – | 23 GB |
| 67K | **out of GPU memory** | 36 GB (68 s) | 30 GB (78 s) | 23 GB |
| 133K | – | – | 34 GB (209 s) | 20 GB |

- The steady-state cost is small: weights ~19 GB, plus ~2–4 GB of context and prefix cache.
- The spike comes from **reading** a prompt: each prefill step's working memory grows with the
  whole context length. With the default step of 2048, a ~67K-token prompt fails with a Metal
  out-of-memory error (macOS lets the GPU use ~40 GB on this machine). `start-server.sh` uses
  256, which keeps pi's 128K context window safe. Override with `PREFILL_STEP=512 ./start-server.sh`
  for faster prompt processing if you stay under ~64K tokens.
- The prefix cache is capped at 6 GB in RAM and 60 GB on disk (`~/.cache/mlx-vlm/apc`).

## Tuning for many agents (2026-12-03)

Tested on AC power in High Power mode with a simulated subagent workload: each agent sends a
~42K-token prompt (a shared ~25K-token prefix plus its own ~17K), then a second turn that
adds ~1K tokens. Every change was measured against the old settings.

| Config, 3 agents at once | Wall time | 2nd turns served from cache |
|---|---|---|
| Old settings (5 GB disk cache, default snapshots) | 188 s | 1 of 3 fully, 1 partly |
| 16 cache snapshots | 310 s | 0 of 3 (snapshot every 2,048 tokens crowded out the useful ones) |
| 30 GB disk cache | 173 s | **3 of 3** |
| **Used: 20 GB disk, one snapshot per agent, no interval snapshots, 2 GB reserve** | **171 s** | **3 of 3**, half the disk writes |
| Used, with 60 GB disk (now the default) | 170 s | 3 of 3; 6 of 6 on a 40K-token recall test |
| Used + max 4 requests at once | 168 s | 3 of 3 (within noise) |
| Used + `PREFILL_STEP=512` | 164 s | 3 of 3, +2 GB peak (within noise; kept 256) |

6 agents at once with the used settings: 372 s, 6 of 6 second turns fully cached, no errors, 36 GB
peak. Limiting concurrency to 4 made no difference, so it's left unlimited (APC already holds
back a prompt until there's memory for it).

What it means in practice: each agent's **first** turn is read in full (~750–870 tokens/s total
across agents, shared between them). Every later turn reuses that agent's snapshot, so only the
new tool output and messages are read. A 42K-token snapshot is ~2 GB on disk; the 60 GB cap holds
~30 of them (~13 at 90K tokens) before the oldest is dropped.

**Speculative decoding (bundled DSpark drafter)**, decode tokens/s:

| | One request, prose | One request, code | 3 at once, total |
|---|---|---|---|
| No drafter (used) | 38 | 37 | **68** (23 each) |
| Drafter, block 8 (checkpoint default) | 35 | 51 | 31 |
| Drafter, block 4 | 39 | **52** | 52 |
| Drafter, block 2 | 40 | 47 | 59 |

It helps a single agent writing code and hurts when several run at once, so it's off. For a
single-agent session: `DRAFT=1 ./start-server.sh` (block 4; `DRAFT_BLOCK=2` to change). Output is
the same model either way; the drafter only proposes tokens that the full model checks.

**Also tried:**
- `--kv-bits 8` (8-bit KV cache): crashes on the first request with APC on (`'tuple' object has
  no attribute 'shape'`, mlx-vlm `3c1d8394`). Not usable until mlx-vlm fixes it.
- Thinking level, pi fixing 5 bugs in a small module (3 runs each): `low` 40–43 s, `medium`
  44–51 s, all runs passed the tests. `low` is ~13% faster on easy fixes; kept `medium` as the
  default since harder tasks weren't measured.

## Settings and caveats

- Sampling: temperature 1.0, top-p 1.0 (the official `generation_config.json` sets temperature 1.0).
- `maxTokens` is capped at 16K in pi so a reasoning loop can't run forever.
- Occasionally a tool call comes back malformed and the server returns a 500. Retry the turn.
- The model card warns it may delete or overwrite files without asking. Use it in git repos.
- Quit Ollama or LM Studio if they have a model loaded; they compete for the same memory.
