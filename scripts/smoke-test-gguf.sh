#!/usr/bin/env bash
# End-to-end smoke test for the GGUF helper with the same arguments the app uses.
# Usage: scripts/smoke-test-gguf.sh [path/to/model.gguf] [port]
set -euo pipefail

cd "$(dirname "$0")/.."

MODEL="${1:-.test-models/gguf/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf}"
PORT="${2:-12399}"
HELPER="Vendor/llama/llama-server"
LOG="$(mktemp -t localstarter-smoke)"
PID=""

cleanup() {
    if [[ -n "${PID}" ]] && kill -0 "${PID}" 2>/dev/null; then
        kill -TERM "${PID}" 2>/dev/null || true
        for _ in $(seq 1 50); do
            kill -0 "${PID}" 2>/dev/null || break
            sleep 0.1
        done
        kill -KILL "${PID}" 2>/dev/null || true
    fi
    rm -f "${LOG}"
}
trap cleanup EXIT

if [[ ! -x "${HELPER}" || ! -f "${MODEL}" ]]; then
    echo "Missing helper (${HELPER}) or model (${MODEL})." >&2
    exit 1
fi

echo "Starting llama-server on 127.0.0.1:${PORT}…"
"${HELPER}" \
    --model "${MODEL}" \
    --host 127.0.0.1 \
    --port "${PORT}" \
    --ctx-size 16384 \
    --alias local \
    --parallel 1 \
    --n-gpu-layers auto \
    --jinja \
    --context-shift \
    --offline \
    --no-webui >"${LOG}" 2>&1 &
PID=$!

READY=0
for _ in $(seq 1 900); do
    if ! kill -0 "${PID}" 2>/dev/null; then
        echo "llama-server exited early:" >&2
        tail -40 "${LOG}" >&2
        exit 1
    fi
    if curl -fsS --max-time 1 "http://127.0.0.1:${PORT}/v1/models" >/tmp/localstarter-smoke-models.json 2>/dev/null; then
        READY=1
        break
    fi
    sleep 0.4
done

if [[ "${READY}" != "1" ]]; then
    echo "Timed out waiting for /v1/models" >&2
    tail -40 "${LOG}" >&2
    exit 1
fi
echo "Helper is ready."

REQUIRE_TOOLS="${REQUIRE_TOOLS:-auto}"
python3 - "${PORT}" "$(basename "${MODEL}")" "${REQUIRE_TOOLS}" <<'PY'
import json, sys, urllib.request

port = int(sys.argv[1])
model_name = sys.argv[2].lower()
require_tools = sys.argv[3]
# Tool calling depends on the model's chat template. Qwen is expected to pass;
# Gemma in this test matrix is text/streaming-only.
expect_tools = require_tools == "1" or (require_tools == "auto" and "gemma" not in model_name)
base = f"http://127.0.0.1:{port}/v1"

def post(path, payload, raw=False):
    req = urllib.request.Request(
        base + path,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json", "Authorization": "Bearer local"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=180) as response:
        body = response.read()
    return body.decode() if raw else json.loads(body)

models = json.load(urllib.request.urlopen(base + "/models", timeout=5))
ids = [m["id"] for m in models.get("data", [])]
assert "local" in ids, f"stable model id 'local' missing: {ids}"
print("OK  /v1/models ->", ids)

chat = post("/chat/completions", {
    "model": "local",
    "messages": [{"role": "user", "content": "Answer with exactly one word: hello"}],
    "max_tokens": 16,
    "temperature": 0,
    "stream": False,
})
message = chat["choices"][0]["message"]
assert chat["choices"][0].get("finish_reason") is not None
assert message.get("content") or message.get("reasoning_content"), chat
print("OK  /v1/chat/completions ->", repr((message.get("content") or "")[:80]))

tools = [{
    "type": "function",
    "function": {
        "name": "get_weather",
        "description": "Get the current weather for a city",
        "parameters": {
            "type": "object",
            "properties": {"city": {"type": "string"}},
            "required": ["city"],
        },
    },
}]
tool_chat = post("/chat/completions", {
    "model": "local",
    "messages": [{"role": "user", "content": "What is the weather in Berlin? Use the get_weather tool."}],
    "tools": tools,
    "tool_choice": {"type": "function", "function": {"name": "get_weather"}},
    "max_tokens": 128,
    "temperature": 0,
    "stream": False,
})
tool_message = tool_chat["choices"][0]["message"]
if expect_tools:
    assert tool_message.get("tool_calls"), f"no tool_calls in response: {tool_message}"
    call = tool_message["tool_calls"][0]
    assert call["function"]["name"] == "get_weather", call
    print("OK  tool call ->", call["function"]["arguments"])
elif tool_message.get("tool_calls"):
    print("OK  tool call ->", tool_message["tool_calls"][0]["function"]["arguments"], "(optional for this model)")
else:
    print("SKIP tool call: this model/template answers in text instead of calling tools")

stream = post("/chat/completions", {
    "model": "local",
    "messages": [{"role": "user", "content": "Count from 1 to 3."}],
    "max_tokens": 32,
    "temperature": 0,
    "stream": True,
}, raw=True)
assert "data:" in stream and "[DONE]" in stream, stream[:500]
chunks = [line for line in stream.splitlines() if line.startswith("data:") and "[DONE]" not in line]
assert len(chunks) >= 2, stream
print(f"OK  SSE streaming -> {len(chunks)} chunks")
PY

echo "GGUF smoke test passed."
