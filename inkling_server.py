"""mlx_vlm.server plus an idle timer that unloads the model.

Run with the mlx-vlm tool's Python (start-server.sh does this). Takes the same
arguments as mlx_vlm.server. Without --model the server stays empty until the first
request names a model, loads it (~5 s for Inkling 2 Mini), and serves it.

INKLING_IDLE_MINUTES (default 10; 0 = never) is how long the server may sit with no
requests in flight before it unloads the model and frees its memory. The next
request loads it again.
"""
import logging
import os
import threading
import time
import urllib.request

import importlib

from mlx_vlm.server.cli import main as cli_main
from mlx_vlm.server.runtime import runtime

# mlx_vlm.server re-exports the FastAPI object as `app`, which shadows the submodule
# of the same name for `import ... as`, so fetch the module itself.
app_module = importlib.import_module("mlx_vlm.server.app")

log = logging.getLogger("inkling-idle")
IDLE_SECONDS = float(os.environ.get("INKLING_IDLE_MINUTES", "10")) * 60
CHECK_SECONDS = 30
# Requests that don't count as use (status checks and the idle timer's own calls).
QUIET_PATHS = ("/health", "/unload", "/v1/models", "/models")


class Activity:
    def __init__(self):
        self.lock = threading.Lock()
        self.in_flight = 0
        self.last = time.monotonic()

    def start(self):
        with self.lock:
            self.in_flight += 1
            self.last = time.monotonic()

    def end(self):
        with self.lock:
            self.in_flight -= 1
            self.last = time.monotonic()

    def idle_for(self):
        with self.lock:
            return None if self.in_flight else time.monotonic() - self.last


activity = Activity()


class ActivityMiddleware:
    """Pure ASGI middleware, so streamed responses pass through untouched."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope.get("path", "").startswith(QUIET_PATHS):
            return await self.app(scope, receive, send)
        activity.start()
        try:
            return await self.app(scope, receive, send)
        finally:
            activity.end()


def model_loaded():
    try:
        return bool(app_module._server_runtime_snapshot().get("loaded_model"))
    except Exception:
        return runtime.response_generator is not None


def idle_watcher(port):
    while True:
        time.sleep(CHECK_SECONDS)
        idle = activity.idle_for()
        if idle is None or idle < IDLE_SECONDS or not model_loaded():
            continue
        log.info("Idle for %.0f min, unloading model to free memory", idle / 60)
        try:
            req = urllib.request.Request(f"http://127.0.0.1:{port}/unload", method="POST")
            api_key = os.environ.get("MLX_VLM_API_KEY")
            if api_key:
                req.add_header("Authorization", f"Bearer {api_key}")
            urllib.request.urlopen(req, timeout=120).read()  # also frees MLX's buffer cache
        except Exception as e:  # loading in progress (409) etc.: try again next round
            log.warning("Unload skipped: %s", e)


def main():
    import sys

    app_module.app.add_middleware(ActivityMiddleware)

    port = 8080
    if "--port" in sys.argv:
        port = int(sys.argv[sys.argv.index("--port") + 1])
    if IDLE_SECONDS > 0:
        threading.Thread(target=idle_watcher, args=(port,), daemon=True).start()
    cli_main()


if __name__ == "__main__":
    main()
