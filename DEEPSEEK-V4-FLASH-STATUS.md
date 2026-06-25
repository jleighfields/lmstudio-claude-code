# DeepSeek-V4-Flash (Q2 GGUF) — Parked, pending engine support

**Status as of 2026-06-25: DOWNLOADED but NOT RUNNABLE yet.**
Blocked on llama.cpp / LM Studio adding the `deepseek4` architecture. Re-check with
`./check-deepseek-v4-ready.sh`.

## What this is
- **Model:** `nvidia/DeepSeek-V4-Flash` → community GGUF by antirez.
- **Quant:** `DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix.gguf`
  (IQ2_XXS experts + Q8 attention/shared/output, imatrix-calibrated).
- **Size on disk:** 81 GB.
- **Path:** `~/.lmstudio/models/antirez/deepseek-v4-gguf/`
- **Arch:** 284 B total / 13 B active MoE, hybrid Compressed Sparse + Heavily
  Compressed Attention. Native ctx 1 M.
- **Source:** https://huggingface.co/antirez/deepseek-v4-gguf

## Why it doesn't load (the blocker)
LM Studio's bundled llama.cpp runtime can't parse the architecture. Exact error
from `~/.lmstudio/server-logs`:

```
llama_model_load: error loading model: unknown model architecture: 'deepseek4'
```

`deepseek4` support is **not in mainline llama.cpp yet** — it lives only in a
work-in-progress branch / antirez's fork. LM Studio ships *released* upstream
llama.cpp, so it won't load this until the support merges upstream **and** LM
Studio publishes a runtime built from it. (Tested with runtime
`llama.cpp-linux-arm64-nvidia-cuda13-2.22.0`.)

## Why we're waiting (vs building from source)
Decision 2026-06-25: wait for upstream + LM Studio rather than build antirez's
experimental fork (`antirez/llama.cpp-deepseek-v4-flash`) from source. The build
is the only way to run it *today*, but it's a from-source CUDA build for SM121
(aarch64) with possible rough edges — not worth it for an experimental model.

## Hardware fit (when it does load)
Fits a **single DGX Spark** at Q2 (81 GB weights < 128 GB unified memory). The
NVFP4 version (168 GB) would need two Sparks; only this Q2 GGUF fits one.
Load settings: GPU offload max, flash attention on, context **32K** to start
(leave headroom for KV cache), keep experts on GPU.

## How to verify it's ready (do this periodically)
1. **Update LM Studio's runtime:** LM Studio → Settings → Runtimes → check for /
   update the CUDA llama.cpp runtime to the newest available.
2. **Run the checker:** `./check-deepseek-v4-ready.sh`
   - It probes a load and reports **READY** or **NOT READY (still `deepseek4`
     unsupported)**.
3. Manual alternative: try loading the model in LM Studio. If you no longer see
   `unknown model architecture: 'deepseek4'`, it's supported.

Track upstream progress:
- llama.cpp PR/discussion: https://github.com/ggml-org/llama.cpp/discussions/22376
- antirez fork: https://github.com/antirez/llama.cpp-deepseek-v4-flash

## Last mile once it loads (then it's usable via Claude Code)
1. Load the model in LM Studio with the settings above.
2. Start LM Studio's server: Developer → Start Server (port 1234).
3. Get the model id: `curl -s http://127.0.0.1:1234/v1/models | python3 -m json.tool`
4. In `config.json`, add a provider entry for the model under
   `providers.lmstudio.models`, and map a Claude name to it under `models`
   (include **`claude-opus-4-8`** — its absence caused a 400 before).
5. `source use-local.sh && claude` → Claude Code talks to it via this bridge on
   port 4000.
