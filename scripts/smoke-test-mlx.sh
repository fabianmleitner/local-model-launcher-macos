#!/usr/bin/env bash
# End-to-end smoke test for the MLX helper (SwiftLM) with the app's arguments.
# Usage: scripts/smoke-test-mlx.sh [path/to/mlx-model-dir] [port]
set -euo pipefail

cd "$(dirname "$0")/.."

MODEL="${1:-.test-models/mlx/Qwen3-0.6B-4bit}"
PORT="${2:-12499}"
HELPER="Vendor/mlx/SwiftLM"
LOG="$(mktemp -t localstarter-mlx-smoke)"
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

if [[ ! -x "${HELPER}" || ! -d "${MODEL}" ]]; then
    echo "Missing MLX helper (${HELPER}) or model directory (${MODEL})." >&2
    exit 1
fi

echo "Starting SwiftLM on 127.0.0.1:${PORT}…"
"${HELPER}" \
    --model "${MODEL}" \
    --host 127.0.0.1 \
    --port "${PORT}" \
    --ctx-size 16384 \
    --max-tokens 8192 \
    --no-vision >"${LOG}" 2>&1 &
PID=$!

READY=0
for _ in $(seq 1 900); do
    if ! kill -0 "${PID}" 2>/dev/null; then
        echo "SwiftLM exited early:" >&2
        tail -40 "${LOG}" >&2
        exit 1
    fi
    if curl -fsS --max-time 1 "http://127.0.0.1:${PORT}/v1/models" >/tmp/localstarter-mlx-models.json 2>/dev/null; then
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
import json, sys, urllib.error, urllib.request

port = int(sys.argv[1])
model_name = sys.argv[2].lower()
require_tools = sys.argv[3]
expect_tools = require_tools == "1" or (require_tools == "auto" and "gemma" not in model_name)
base = f"http://127.0.0.1:{port}/v1"

def post(path, payload, raw=False):
    req = urllib.request.Request(
        base + path,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json", "Authorization": "Bearer local"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=180) as response:
            body = response.read()
    except urllib.error.HTTPError as error:
        raise AssertionError(f"{error.code}: {error.read().decode()[:600]}")
    return body.decode() if raw else json.loads(body)

models = json.load(urllib.request.urlopen(base + "/models", timeout=5))
assert models.get("data"), f"empty /v1/models: {models}"
print("OK  /v1/models ->", models["data"][0].get("id"))

# OpenCode always sends the stable ID "local". SwiftLM accepts it even though
# its /v1/models reports the loaded path.
chat = post("/chat/completions", {
    "model": "local",
    "messages": [{"role": "user", "content": "Reply with one word: hello"}],
    "max_tokens": 64,
    "temperature": 0,
    "stream": False,
})
message = chat["choices"][0]["message"]
assert message.get("content"), chat
print("OK  /v1/chat/completions ->", repr(message["content"][:80]))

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
    "messages": [{
        "role": "user",
        "content": "I need the weather in Berlin right now. Call the get_weather function with city Berlin.",
    }],
    "tools": tools,
    "tool_choice": "auto",
    "max_tokens": 200,
    "temperature": 0,
    "stream": False,
})
tool_message = tool_chat["choices"][0]["message"]
if expect_tools:
    assert tool_message.get("tool_calls"), f"no tool_calls in response: {tool_message}"
    call = tool_message["tool_calls"][0]
    assert call["function"]["name"] == "get_weather", call
    json.loads(call["function"]["arguments"])
    print("OK  tool call ->", call["function"]["arguments"])
elif tool_message.get("tool_calls"):
    call = tool_message["tool_calls"][0]
    print("OK  tool call ->", call["function"]["arguments"], "(optional for this model)")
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

echo "MLX smoke test passed."
