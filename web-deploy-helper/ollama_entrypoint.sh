#!/bin/sh
set -eu

# Entrypoint for the `ollama` service (bind-mounted by docker-compose.yml as
# /ollama-entrypoint.sh). Runs on EVERY container start:
#
#   1. start the Ollama server in the background
#   2. pull the configured model (a no-op once it's in the mounted volume — so
#      only the very first `docker compose up` pays the multi-GB download)
#   3. warm it up with a tiny request so the weights are resident in RAM
#
# With OLLAMA_KEEP_ALIVE=-1 (set in compose) the model then stays loaded, so the
# first real request from the app is instant even right after a restart.

MODEL="${OLLAMA_MODEL:-qwen2.5:7b}"

# 1. Start the server. Keep its PID so the container's lifecycle tracks it.
ollama serve &
serve_pid=$!
# Forward stop signals to the server so restarts shut down promptly instead of
# waiting out docker's SIGKILL grace period.
trap 'kill -TERM "${serve_pid}" 2>/dev/null' TERM INT

# 2. Wait until the server answers before pulling.
echo ">> waiting for the ollama server to come up..."
until ollama list >/dev/null 2>&1; do
  sleep 1
done

echo ">> pulling ${MODEL} (the first start downloads several GB — be patient)..."
if ! ollama pull "${MODEL}"; then
  # A failed pull is fatal only when the model isn't cached yet. On an offline
  # restart with the model already in ./ollama_data we keep going, so a network
  # blip doesn't take the AI features down.
  if ollama list 2>/dev/null | grep -q "${MODEL%%:*}"; then
    echo ">> pull failed, but ${MODEL} is already cached — continuing."
  else
    echo ">> pull failed and ${MODEL} is not cached — exiting so the container restarts."
    exit 1
  fi
fi

# 3. A one-token generation forces the model into memory; keep_alive=-1 keeps it
#    there. Never let a warm-up hiccup take the container down.
echo ">> warming up ${MODEL}..."
ollama run "${MODEL}" "hi" >/dev/null 2>&1 || echo ">> warm-up request failed (continuing anyway)"
echo ">> ${MODEL} is ready."

# Hand the foreground back to the server process.
wait "${serve_pid}"
