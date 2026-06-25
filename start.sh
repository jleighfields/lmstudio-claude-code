#!/usr/bin/env bash
# start.sh — launch the FastAPI bridge that translates Claude Code's
# Anthropic Messages API to LM Studio's OpenAI Chat Completions API.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_PYTHON="$SCRIPT_DIR/.venv/bin/python"
PID_FILE="$SCRIPT_DIR/.proxy.pid"
CONFIG_JSON="$SCRIPT_DIR/config.json"
LOG_FILE="$SCRIPT_DIR/proxy.log"

log() { echo "[$(date '+%H:%M:%S')] $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# ── prereqs ───────────────────────────────────────────────────────────────────

[[ -x "$VENV_PYTHON" ]] || die "venv not built. Run: ~/.local/bin/uv sync --project $SCRIPT_DIR"
[[ -f "$CONFIG_JSON" ]] || die "config.json missing at $CONFIG_JSON"

# Read host/port from config.json so the bind matches what the app sees.
HOST=$("$VENV_PYTHON" -c "import json; print(json.load(open('$CONFIG_JSON'))['server']['host'])")
PORT=$("$VENV_PYTHON" -c "import json; print(json.load(open('$CONFIG_JSON'))['server']['port'])")

# Pull the upstream model id from config.json for the prereq check.
LM_STUDIO_BASE=$("$VENV_PYTHON" -c "import json; cfg=json.load(open('$CONFIG_JSON')); print(next(p['base_url'] for p in cfg['providers'].values() if p['provider_type']=='openai'))")
LM_STUDIO_MODEL_KEY=$("$VENV_PYTHON" -c "import json; cfg=json.load(open('$CONFIG_JSON')); m=next(iter(next(p['models'] for p in cfg['providers'].values() if p['provider_type']=='openai').keys())); print(m)")

if ! curl -sf "${LM_STUDIO_BASE}/models" > /dev/null 2>&1; then
    die "LM Studio not reachable at ${LM_STUDIO_BASE} — start LM Studio's server first."
fi

if ! curl -s "${LM_STUDIO_BASE}/models" | grep -q "\"id\": \"${LM_STUDIO_MODEL_KEY}"; then
    log "WARNING: model key '${LM_STUDIO_MODEL_KEY}' not exactly listed by LM Studio. Continuing anyway."
    log "         Available models:"
    curl -s "${LM_STUDIO_BASE}/models" | grep '"id"' | sed 's/^/           /'
fi

if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    die "Bridge already running (pid $(cat "$PID_FILE")). Run ./stop.sh first."
fi

# ── launch uvicorn ────────────────────────────────────────────────────────────

cd "$SCRIPT_DIR"
setsid nohup "$VENV_PYTHON" -m uvicorn app.main:app \
    --host "$HOST" --port "$PORT" --app-dir "$SCRIPT_DIR" \
    > "$LOG_FILE" 2>&1 < /dev/null &
disown
echo $! > "$PID_FILE"
log "Bridge started (pid $!), logging to proxy.log"

# Wait for /v1/messages to be reachable (no /health endpoint, so probe the
# real endpoint with an empty POST and accept any HTTP response).
PROBE_HOST="$HOST"
[[ "$HOST" == "0.0.0.0" ]] && PROBE_HOST="127.0.0.1"
elapsed=0
until curl -sf -o /dev/null -X POST "http://${PROBE_HOST}:${PORT}/v1/messages" -d '{}' -H "Content-Type: application/json" 2>/dev/null \
   || curl -s -o /dev/null -w "%{http_code}" --max-time 2 "http://${PROBE_HOST}:${PORT}/v1/messages" -X POST -d '{}' -H "Content-Type: application/json" | grep -qE "^[0-9]"; do
    sleep 1; elapsed=$((elapsed + 1))
    [[ $elapsed -ge 30 ]] && die "Bridge did not become ready within 30s; tail $LOG_FILE"
done
log "Bridge is reachable on http://${PROBE_HOST}:${PORT}"

# ── done ──────────────────────────────────────────────────────────────────────

LOCAL_IP=$(hostname -I | awk '{print $1}')
cat <<EOF

Service running:

  Bridge → http://${PROBE_HOST}:${PORT}    (and http://${LOCAL_IP}:${PORT} on the LAN)
  Backend → ${LM_STUDIO_BASE}

Use Claude Code (this machine):
  source "$SCRIPT_DIR/use-local.sh" && claude

Use Claude Code (another machine):
  export ANTHROPIC_BASE_URL=http://${LOCAL_IP}:${PORT}
  export ANTHROPIC_AUTH_TOKEN=none
  claude

Verify cch_stripper is firing on real traffic:
  grep "CCH_STRIPPER" "$SCRIPT_DIR/debug.log" | tail
EOF
