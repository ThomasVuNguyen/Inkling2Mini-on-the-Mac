#!/usr/bin/env python3
"""Benchmark the local Inkling 2 Mini server started by start-server.sh.

Measures decode speed, uncached prompt processing at several lengths, the effect of
the prefix cache, and server memory. Stdlib only:  python3 bench.py
"""
import json, os, random, subprocess, sys, time, urllib.request

URL = os.environ.get("INKLING_URL", "http://127.0.0.1:8080/v1/chat/completions")
MODEL = "thinkingmachines/Inkling-2-Mini"
WORDS = ("river stone lamp orbit cedar signal harbor quartz meadow engine copper "
         "lantern glacier violet anchor prism falcon ember tundra cipher").split()


def stream(messages, max_tokens, effort="none"):
    """Return (time to first token, decode tok/s, completion tokens, prompt tokens, cached)."""
    body = {"model": MODEL, "messages": messages, "stream": True, "max_tokens": max_tokens,
            "temperature": 1.0, "top_p": 1.0, "reasoning_effort": effort,
            "stream_options": {"include_usage": True}}
    req = urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type": "application/json"})
    t0 = time.time(); first = None; last = None; usage = {}
    with urllib.request.urlopen(req, timeout=1800) as r:
        for line in r:
            line = line.decode().strip()
            if not line.startswith("data:") or line.endswith("[DONE]"):
                continue
            d = json.loads(line[5:])
            if d.get("usage"):
                usage = d["usage"]
            for ch in d.get("choices", []):
                de = ch.get("delta", {})
                if de.get("content") or de.get("reasoning_content") or de.get("reasoning"):
                    now = time.time()
                    first = first or now
                    last = now
    n = usage.get("completion_tokens", 0)
    ttft = (first or time.time()) - t0
    decode = (n - 1) / (last - first) if first and last and last > first and n > 1 else 0.0
    cached = (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    return ttft, decode, n, usage.get("prompt_tokens", 0), cached


def filler(n_words, seed):
    rnd = random.Random(seed)
    return " ".join(rnd.choice(WORDS) for _ in range(n_words))


def footprint_gb():
    """Memory of the server process."""
    try:
        pid = subprocess.run(["pgrep", "-f", "inkling_server.py|mlx_vlm.server"], capture_output=True, text=True).stdout.split()[0]
        out = subprocess.run(["footprint", pid], capture_output=True, text=True).stdout
        for line in out.splitlines():
            if "phys_footprint:" in line or "phys_footprint_peak:" in line:
                print("   ", line.strip())
    except Exception as e:
        print("    (footprint unavailable:", e, ")")


def main():
    power = subprocess.run(["pmset", "-g"], capture_output=True, text=True).stdout
    mode = next((l.split()[-1] for l in power.splitlines() if "powermode" in l), "?")
    src = subprocess.run(["pmset", "-g", "batt"], capture_output=True, text=True).stdout.splitlines()[0]
    print(f"powermode={mode} ({ {'0':'automatic','1':'low power','2':'high power'}.get(mode, '?') }), {src}")

    stream([{"role": "user", "content": "Say hi."}], 16)  # warm-up

    print("\nDecode (effort=none, ~800 tokens of output, 3 runs)")
    for i in range(3):
        msg = [{"role": "user", "content": f"[{random.random()}] Write a 600 word story about a lighthouse keeper."}]
        ttft, dec, n, _, _ = stream(msg, 1200)
        print(f"  run {i+1}: {dec:5.1f} tok/s over {n} tokens")

    print("\nPrompt processing, uncached (time to first token)")
    for words in (750, 6000, 24000):
        msg = [{"role": "user", "content": f"[{random.random()}] {filler(words, words)}\n\nReply with just OK."}]
        ttft, _, _, pt, cached = stream(msg, 8)
        print(f"  {pt:6d} prompt tokens: {ttft:6.2f} s  ->  {pt/ttft:7.0f} tok/s  (cached {cached})")

    print("\nPrefix cache: same ~8K prompt, then the same prompt plus one new turn")
    base = [{"role": "system", "content": f"[{random.random()}] " + filler(6000, 7)},
            {"role": "user", "content": "Reply with just OK."}]
    ttft1, _, _, pt1, c1 = stream(base, 8)
    follow = base + [{"role": "assistant", "content": "OK."}, {"role": "user", "content": "Again, just OK."}]
    ttft2, _, _, pt2, c2 = stream(follow, 8)
    print(f"  first:  {pt1} tokens, {ttft1:5.2f} s to first token (cached {c1})")
    print(f"  second: {pt2} tokens, {ttft2:5.2f} s to first token (cached {c2})")

    print("\nServer memory")
    footprint_gb()


if __name__ == "__main__":
    sys.exit(main())
