#!/usr/bin/env python3
"""Run serial cold requests and report measured latency and throughput."""
import json
import os
import sys
from threading import Event, Thread
import time
from urllib.request import Request, urlopen

base = os.environ.get("NOVA_BENCH_URL", "http://127.0.0.1:11434")
models = sys.argv[1:] or ["qwen2.5:1.5b", "qwen3:1.7b"]
cases = [
    ("english", "Give two short tips for organizing a Downloads folder.", False),
    ("tamil", "ஒரு கோப்புறையை ஒழுங்குபடுத்த இரண்டு குறிப்புகளை தமிழில் சுருக்கமாகச் சொல்.", False),
    ("reasoning", "A box has 4 rows of 7 pencils. 9 are taken away. How many remain? Give the answer and one short explanation.", True),
]
def sample_model(model, stop, samples):
    while not stop.is_set():
        try:
            with urlopen(base + "/api/ps", timeout=2) as response:
                for item in json.load(response).get("models", []):
                    if item.get("name") == model:
                        samples.append((item.get("size", 0), item.get("size_vram", 0)))
        except OSError:
            pass
        stop.wait(0.25)


for model in models:
    for name, prompt, think in cases:
        body = {
            "model": model, "stream": True, "keep_alive": 0,
            "messages": [{"role": "user", "content": prompt}],
            "options": {"num_ctx": 2048, "num_predict": 1024 if think else 512, "temperature": 0},
        }
        if model.startswith("qwen3:"):
            body["think"] = think
        request = Request(base + "/api/chat", json.dumps(body).encode(),
                          {"Content-Type": "application/json"})
        start = time.monotonic()
        first = None
        output = []
        stop, samples = Event(), []
        sampler = Thread(target=sample_model, args=(model, stop, samples), daemon=True)
        sampler.start()
        try:
            with urlopen(request, timeout=120) as response:
                for line in response:
                    frame = json.loads(line)
                    if "error" in frame:
                        raise RuntimeError(frame["error"])
                    token = frame.get("message", {}).get("content", "")
                    if token:
                        if first is None:
                            first = time.monotonic() - start
                        output.append(token)
                    if frame.get("done"):
                        break
                else:
                    raise RuntimeError("Missing completion frame")
        finally:
            stop.set()
            sampler.join()
        print(json.dumps({
            "model": model, "case": name, "first_answer_s": first,
            "wall_s": round(time.monotonic() - start, 2),
            "load_s": frame["load_duration"] / 1e9,
            "tokens_per_s": round(frame.get("eval_count", 0) * 1e9 /
                                  max(frame.get("eval_duration", 0), 1), 1),
            "loaded_model_mib": round(max((size for size, _ in samples), default=0) / 2**20) or None,
            "gpu_model_mib": round(max((size for _, size in samples), default=0) / 2**20) or None,
            "finish": frame.get("done_reason"), "answer": "".join(output),
        }, ensure_ascii=False), flush=True)
