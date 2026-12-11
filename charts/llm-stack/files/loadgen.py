"""Staged load generator for an OpenAI-compatible endpoint (LiteLLM -> vLLM).

STAGES="4:60,48:600" means: 4 concurrent streams for 60 s, then 48 for 600 s.
Every REPORT_EVERY seconds it prints throughput, errors and TTFT/latency percentiles,
so the log lines up with what Grafana shows while KEDA scales vLLM.
"""

import asyncio
import collections
import json
import os
import random
import time

import httpx

URL = os.environ.get("TARGET_URL", "http://litellm:4000/v1/chat/completions")
API_KEY = os.environ["API_KEY"]
MODEL = os.environ["MODEL"]
STAGES = [tuple(int(x) for x in s.split(":")) for s in os.environ.get("STAGES", "4:60,48:600").split(",")]
MAX_TOKENS = int(os.environ.get("MAX_TOKENS", "512"))
REPORT_EVERY = int(os.environ.get("REPORT_EVERY", "15"))
DISABLE_THINKING = os.environ.get("DISABLE_THINKING", "true").lower() == "true"

TOPICS = [
    "how Kubernetes horizontal pod autoscaling works",
    "the trade-offs of Spot VMs for stateless services",
    "how paged attention manages KV cache memory",
    "designing an API gateway for multiple LLM backends",
    "observability for GPU inference: metrics, logs and traces",
    "cost controls for a cloud GPU platform",
    "blue-green versus canary deployments",
    "how prefix caching speeds up LLM serving",
]


def prompt() -> str:
    topic = random.choice(TOPICS)
    # Unique prefix per request so the prefix cache doesn't hide the load.
    return (f"[req {random.randint(0, 10**9)}] Write a detailed, multi-section technical explanation of "
            f"{topic}. Include examples, pitfalls and a checklist.")


class Window:
    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self.ok = 0
        self.tokens = 0
        self.ttft: list[float] = []
        self.latency: list[float] = []
        self.errors: collections.Counter = collections.Counter()
        self.started = time.time()


def pct(values: list[float], q: float) -> str:
    if not values:
        return "-"
    values = sorted(values)
    return f"{values[min(len(values) - 1, int(q * len(values)))]:.2f}"


async def one_request(client: httpx.AsyncClient, win: Window) -> None:
    body = {
        "model": MODEL,
        "stream": True,
        "max_tokens": MAX_TOKENS,
        "stream_options": {"include_usage": True},
        "messages": [{"role": "user", "content": prompt()}],
    }
    if DISABLE_THINKING:
        body["chat_template_kwargs"] = {"enable_thinking": False}
    t0 = time.perf_counter()
    ttft = None
    usage_tokens = 0
    chunks = 0
    try:
        async with client.stream("POST", URL, json=body) as resp:
            if resp.status_code != 200:
                await resp.aread()
                win.errors[f"HTTP {resp.status_code}"] += 1
                await asyncio.sleep(1)
                return
            async for line in resp.aiter_lines():
                if not line.startswith("data: "):
                    continue
                data = line[6:].strip()
                if data == "[DONE]":
                    break
                try:
                    event = json.loads(data)
                except json.JSONDecodeError:
                    continue
                if event.get("usage"):
                    usage_tokens = event["usage"].get("completion_tokens") or usage_tokens
                for choice in event.get("choices") or []:
                    delta = choice.get("delta") or {}
                    if delta.get("content") or delta.get("reasoning_content") or delta.get("reasoning"):
                        chunks += 1
                        if ttft is None:
                            ttft = time.perf_counter() - t0
        win.ok += 1
        win.tokens += usage_tokens or chunks
        win.latency.append(time.perf_counter() - t0)
        if ttft is not None:
            win.ttft.append(ttft)
    except Exception as exc:  # noqa: BLE001 - count every failure type
        win.errors[type(exc).__name__] += 1
        await asyncio.sleep(1)


async def worker(client: httpx.AsyncClient, win: Window, stop_at: float) -> None:
    while time.time() < stop_at:
        await one_request(client, win)


async def reporter(win: Window, state: dict) -> None:
    while True:
        await asyncio.sleep(REPORT_EVERY)
        elapsed = max(time.time() - win.started, 1e-6)
        errs = ", ".join(f"{k}={v}" for k, v in win.errors.items()) or "0"
        print(f"{time.strftime('%H:%M:%S')} stage={state['stage']} conc={state['conc']:>3} "
              f"done={win.ok:>4} rps={win.ok / elapsed:5.2f} tok/s={win.tokens / elapsed:7.1f} "
              f"ttft_p50={pct(win.ttft, .5)} ttft_p95={pct(win.ttft, .95)} "
              f"lat_p95={pct(win.latency, .95)} errors={errs}", flush=True)
        win.reset()


async def main() -> None:
    headers = {"Authorization": f"Bearer {API_KEY}"}
    timeout = httpx.Timeout(900.0, connect=10.0)
    limits = httpx.Limits(max_connections=1000, max_keepalive_connections=1000)
    win = Window()
    state = {"stage": 0, "conc": 0}
    print(f"target={URL} model={MODEL} stages={STAGES} max_tokens={MAX_TOKENS}", flush=True)
    async with httpx.AsyncClient(headers=headers, timeout=timeout, limits=limits) as client:
        rep = asyncio.create_task(reporter(win, state))
        for i, (conc, seconds) in enumerate(STAGES, start=1):
            state.update(stage=i, conc=conc)
            print(f"{time.strftime('%H:%M:%S')} === stage {i}: {conc} concurrent for {seconds}s ===", flush=True)
            if conc <= 0:
                await asyncio.sleep(seconds)
                continue
            stop_at = time.time() + seconds
            # Workers finish their in-flight request after stop_at, so stages overlap slightly.
            await asyncio.gather(*(worker(client, win, stop_at) for _ in range(conc)))
        rep.cancel()
    print(f"{time.strftime('%H:%M:%S')} load test finished", flush=True)


if __name__ == "__main__":
    asyncio.run(main())
