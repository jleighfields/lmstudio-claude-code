#!/usr/bin/env bash
# check-deepseek-v4-ready.sh
# Verifies whether LM Studio's current llama.cpp runtime can load the
# DeepSeek-V4-Flash Q2 GGUF yet (i.e. whether the `deepseek4` architecture is
# now supported). See DEEPSEEK-V4-FLASH-STATUS.md for background.
#
# Exit codes: 0 = READY (loaded ok), 1 = NOT READY (deepseek4 unsupported),
#             2 = inconclusive / model or tooling missing.

set -uo pipefail

GGUF="$HOME/.lmstudio/models/antirez/deepseek-v4-gguf/DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix.gguf"
LMS="$HOME/.lmstudio/bin/lms"
SERVER_LOGS="$HOME/.lmstudio/server-logs"

say() { printf '%s\n' "$*"; }

# 1. Model present?
if [[ ! -f "$GGUF" ]]; then
  say "✗ GGUF not found at: $GGUF"
  say "  (re-download from https://huggingface.co/antirez/deepseek-v4-gguf)"
  exit 2
fi
say "✓ GGUF present ($(du -h "$GGUF" | cut -f1)): $(basename "$GGUF")"

# 2. Tooling present?
if [[ ! -x "$LMS" ]]; then
  say "✗ lms CLI not found at $LMS — open LM Studio at least once, then retry."
  exit 2
fi
say "  Current CUDA runtime(s):"
ls -1 "$HOME/.lmstudio/extensions/backends/" 2>/dev/null | grep -i cuda | sed 's/^/    /'

# 3. Probe a load. If `deepseek4` is unsupported the load fails in <1s during
#    metadata parse; if supported it starts loading 81 GB (we cap + unload).
KEY="$($LMS ls 2>/dev/null | grep -i 'deepseek-v4' | awk '{print $1}' | head -1)"
KEY="${KEY:-antirez/deepseek-v4-gguf}"
say ""
say "Probing load (key: $KEY, capped at 120s)…"
out="$(timeout 120 "$LMS" load "$KEY" --gpu max --context-length 4096 -y 2>&1)"
rc=$?

# 4. Decide, checking both lms output and the backend log.
newest_log="$(ls -t "$SERVER_LOGS"/*/*.log 2>/dev/null | head -1)"
recent_arch_err=""
[[ -n "$newest_log" ]] && recent_arch_err="$(tail -40 "$newest_log" 2>/dev/null | grep -i "unknown model architecture: 'deepseek4'")"

say ""
if grep -qi "unknown model architecture" <<<"$out" || [[ -n "$recent_arch_err" ]]; then
  say "✗ NOT READY — runtime still rejects 'deepseek4'."
  say "  Update LM Studio's llama.cpp runtime (Settings → Runtimes) and re-run."
  say "  Track: https://github.com/ggml-org/llama.cpp/discussions/22376"
  exit 1
elif [[ $rc -eq 0 ]] || grep -qiE "loaded|success" <<<"$out"; then
  say "✓ READY — the model loaded! deepseek4 is now supported."
  say "  Next: Developer → Start Server, then wire up config.json (see"
  say "  DEEPSEEK-V4-FLASH-STATUS.md 'Last mile'). Unloading the test instance…"
  "$LMS" unload --all >/dev/null 2>&1 || true
  exit 0
else
  say "? INCONCLUSIVE (rc=$rc). Raw lms output:"
  printf '%s\n' "$out" | sed 's/^/    /'
  "$LMS" unload --all >/dev/null 2>&1 || true
  exit 2
fi
