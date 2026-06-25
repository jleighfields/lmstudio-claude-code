#!/usr/bin/env bash
# swap-model.sh — switch which model the bridge routes to
#
# Usage:
#   ./swap-model.sh                Show current active model + available
#   ./swap-model.sh <substring>    Switch to model whose id matches <substring>
#
# Updates the three Claude→provider mappings in config.json. UniClaudeProxy's
# watchdog hot-reloads the config; no proxy restart needed. The first turn
# after a swap is a cold prefill in LM Studio's slot cache.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/config.json"
PROVIDER="lmstudio"

[[ -f "$CONFIG" ]] || { echo "ERROR: $CONFIG not found" >&2; exit 1; }
command -v jq > /dev/null || { echo "ERROR: jq required" >&2; exit 1; }

available=$(jq -r ".providers.${PROVIDER}.models | keys[]" "$CONFIG")
current=$(jq -r '.models["claude-sonnet-4-6"]' "$CONFIG" | sed "s|^${PROVIDER}/||")

show_status() {
    echo "Active model: $current"
    echo
    echo "Available models (under providers.${PROVIDER}.models):"
    while IFS= read -r m; do
        marker="  "
        [[ "$m" == "$current" ]] && marker="* "
        echo "${marker}${m}"
    done <<< "$available"
}

if [[ $# -eq 0 ]]; then
    show_status
    exit 0
fi

query="$1"
matches=$(grep -i "$query" <<< "$available" || true)
match_count=$([[ -z "$matches" ]] && echo 0 || wc -l <<< "$matches" | tr -d ' ')

if [[ "$match_count" -eq 0 ]]; then
    echo "ERROR: no model matching '$query'" >&2
    echo >&2
    show_status >&2
    exit 1
fi

if [[ "$match_count" -gt 1 ]]; then
    echo "ERROR: '$query' matches multiple models:" >&2
    echo "$matches" >&2
    exit 1
fi

target="$matches"

if [[ "$target" == "$current" ]]; then
    echo "Already using $target — nothing to do."
    exit 0
fi

new_value="${PROVIDER}/${target}"
# Write in-place (no rename) so watchdog's on_modified handler fires.
# An atomic mv replaces the inode and produces an on_moved event the
# vendored handler ignores, so we'd silently miss the hot-reload.
new_content=$(jq --arg v "$new_value" '
  .models["claude-sonnet-4-6"] = $v |
  .models["claude-opus-4-6"] = $v |
  .models["claude-opus-4-8"] = $v |
  .models["claude-haiku-4-5-20251001"] = $v
' "$CONFIG")
printf '%s\n' "$new_content" > "$CONFIG"

echo "Swapped: $current → $target"
echo "(Bridge will hot-reload config.json; first turn will be a cold prefill.)"
