#!/usr/bin/env bash
# stop.sh — stop the bridge. Leaves LM Studio alone.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PID_FILE="$SCRIPT_DIR/.proxy.pid"

log() { echo "[$(date '+%H:%M:%S')] $*"; }

if [[ -f "$PID_FILE" ]]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        log "Stopping bridge (pid $PID) ..."
        kill "$PID"
        for _ in 1 2 3 4 5; do
            kill -0 "$PID" 2>/dev/null || break
            sleep 1
        done
        if kill -0 "$PID" 2>/dev/null; then
            log "Forcing kill ..."
            kill -9 "$PID" 2>/dev/null || true
        fi
    else
        log "PID file stale, cleaning up."
    fi
    rm -f "$PID_FILE"
else
    log "No PID file found."
fi
log "Done. (LM Studio is unaffected; stop it from its own UI if needed.)"
