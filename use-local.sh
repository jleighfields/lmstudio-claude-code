#!/usr/bin/env bash
# use-local.sh — configure Claude Code to use this bridge
#
# Usage (source, don't execute):
#   source ~/Documents/lmstudio-claude-code/use-local.sh
#   claude
#
# To undo:
#   source ~/Documents/lmstudio-claude-code/use-local.sh --reset

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_JSON="$SCRIPT_DIR/config.json"

if [[ "${1:-}" == "--reset" ]]; then
    unset ANTHROPIC_BASE_URL
    unset ANTHROPIC_AUTH_TOKEN
    echo "Claude Code restored to default Anthropic API."
    return 0 2>/dev/null || exit 0
fi

if [[ ! -f "$CONFIG_JSON" ]]; then
    echo "ERROR: $CONFIG_JSON missing." >&2
    return 1 2>/dev/null || exit 1
fi

PORT=$(python3 -c "import json; print(json.load(open('$CONFIG_JSON'))['server']['port'])")

export ANTHROPIC_BASE_URL="http://localhost:${PORT}"
export ANTHROPIC_AUTH_TOKEN="none"

echo "Claude Code configured:"
echo "  ANTHROPIC_BASE_URL=${ANTHROPIC_BASE_URL}"
echo ""
echo "Run: claude"
echo "Undo: source use-local.sh --reset"
