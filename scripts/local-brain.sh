#!/bin/zsh
# Runs a private, on-device brain with Ollama, so nothing leaves your Mac.
# Needs Ollama (https://ollama.com, or `brew install ollama`). Then pick
# "Private — Ollama on this Mac" in JustDive's Brain menu. Ctrl+C to stop.
# Usage: scripts/local-brain.sh [model]   (default: qwen3-vl:8b-instruct)
set -euo pipefail
MODEL="${1:-qwen3-vl:8b-instruct}"
command -v ollama >/dev/null || { echo "Ollama is not installed: https://ollama.com"; exit 1; }
export OLLAMA_HOST=127.0.0.1:11434
if ! curl -sf http://127.0.0.1:11434/api/tags >/dev/null; then
  echo "Starting Ollama on 127.0.0.1:11434"
  ollama serve >/dev/null 2>&1 &
  SERVER=$!
  trap 'kill $SERVER 2>/dev/null' EXIT
  for _ in {1..50}; do curl -sf http://127.0.0.1:11434/api/tags >/dev/null && break; sleep 0.2; done
fi
ollama pull "$MODEL"
if [[ -n "${SERVER:-}" ]]; then
  echo "Ready: $MODEL. Leave this running and choose Ollama in JustDive. Ctrl+C to stop."
  wait $SERVER
else
  echo "Ready: $MODEL (Ollama was already running). Choose Ollama in JustDive."
fi
