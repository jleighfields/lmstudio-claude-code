# lmstudio-claude-code

Anthropic Messages API → OpenAI Chat Completions bridge for **Claude Code +
LM Studio**, running on DGX Spark (or any Linux box with LM Studio reachable).

```
Claude Code → bridge :4000 (Anthropic API) → LM Studio :1234 (OpenAI API) → local model
```

## Why this exists

- **LiteLLM has a streaming tool-call bug.** Earlier versions of this project
  used LiteLLM as the proxy. LiteLLM (1.83.14 and 1.84.0.dev2 confirmed) fails
  to emit `input_json_delta` events when converting OpenAI streaming
  responses back into Anthropic SSE format, so Claude Code receives `tool_use`
  blocks with empty `input: {}`. Every tool call fails with "invalid tool
  parameters." See the upstream issue space if curious; the practical fix is
  to stop using LiteLLM for this path.
- **UniClaudeProxy handles the streaming conversion correctly.** Its
  `app/converters/openai_to_anthropic.py` emits the missing `input_json_delta`
  chunks. This project vendors UniClaudeProxy and adds one project-specific
  modification (the cch_stripper, see below).

## What this project adds on top of UniClaudeProxy

1. **`cch_stripper`** in `app/main.py`. Removes Claude Code's per-request
   `x-anthropic-billing-header` from the system prompt before the request is
   forwarded to LM Studio. The header carries a `cch=<hex>` hash that varies
   on every turn, so leaving it in poisons the prefix cache (LM Studio's
   slot cache, vLLM's block cache — both regress to cold prefill).
2. **DGX Spark lifecycle scripts** (`start.sh`, `stop.sh`, `use-local.sh`)
   matching the pattern of the sibling `vllm-dgx-spark` project.
3. **Pre-flight LM Studio reachability check** in `start.sh`.

Everything else is upstream UniClaudeProxy code, vendored under MIT terms
(see `THIRD_PARTY_LICENSES/UniClaudeProxy-LICENSE`).

Original: <https://github.com/vibheksoni/UniClaudeProxy>

## Prerequisites

- LM Studio installed and running with a model loaded (GPU offload at all
  layers, flash attention on, loaded context length appropriate to your
  workload — Claude Code routinely sends 50K+ tokens, 131072 is a safe pick)
- LM Studio's server enabled (Developer tab → Start Server, default port 1234)
- [uv](https://docs.astral.sh/uv/) at `~/.local/bin/uv`

## Setup (run once)

```bash
cd ~/Documents/lmstudio-claude-code
~/.local/bin/uv sync
```

Then edit `config.json` to point at your loaded LM Studio model. Verify the
exact id LM Studio reports:

```bash
curl http://127.0.0.1:1234/v1/models | jq -r '.data[].id'
```

Copy that id into `providers.lmstudio.models` in `config.json`.

`config.json` has two model sections, and both matter:
- `providers.lmstudio.models` — the LM Studio model ids the bridge can route to.
- `models` — maps the **Claude model name your client sends** to one of those
  ids. Claude Code sends whatever model you have selected, so this map must
  include that name or the request 400s with *"not found in config models
  mapping"*. It ships with `claude-sonnet-4-6`, `claude-opus-4-6`,
  `claude-opus-4-8`, and `claude-haiku-4-5-20251001` all pointing at the active
  model; add any other Claude id you select. (`swap-model.sh` keeps all of these
  in sync — see "Switching models".)

## Usage

### Start the bridge

```bash
./start.sh
```

`start.sh` reads `config.json`, refuses to start if LM Studio isn't reachable,
warns if your configured model id isn't currently listed by LM Studio, and
launches uvicorn detached. Logs go to `proxy.log`; per-request debug detail
goes to `debug.log`.

### Point Claude Code at it (this machine)

```bash
source ~/Documents/lmstudio-claude-code/use-local.sh
claude
```

### Point Claude Code at it (another machine on the network)

```bash
export ANTHROPIC_BASE_URL=http://192.168.0.7:4000
export ANTHROPIC_AUTH_TOKEN=none
claude
```

(Replace the IP with this host's LAN address; `start.sh` prints it on launch.
For LAN access, `config.json` must have `server.host = "0.0.0.0"` and
`server.local_only = false`.)

### Stop

```bash
./stop.sh
```

(LM Studio is unaffected; stop it from its own UI to free GPU memory.)

## Switching models

Use `swap-model.sh` — it repoints all the Claude→provider mappings at once and
relies on the watchdog hot-reload (no restart):

```bash
./swap-model.sh                 # show active + available models
./swap-model.sh qwen3-coder     # switch to the model whose id matches the substring
```

It updates every Claude name in the `models` block (`claude-sonnet-4-6`,
`claude-opus-4-6`, `claude-opus-4-8`, `claude-haiku-4-5-20251001`) so your client
works regardless of which Claude model it's set to. To add a *new* LM Studio
model, first add it under `providers.lmstudio.models` (then `swap-model.sh` can
target it).

You can still edit `config.json` by hand; UniClaudeProxy hot-reloads it via
watchdog, so most changes take effect without a restart. Restart anyway if
behavior looks stale:

```bash
./stop.sh && ./start.sh
```

## Files

| File | Purpose |
|------|---------|
| `config.json` | **Configuration** — host/port + model→provider mappings |
| `app/` | Vendored UniClaudeProxy FastAPI app (with cch_stripper added) |
| `start.sh` | Launch the bridge (uvicorn) |
| `stop.sh` | Stop the bridge (leaves LM Studio alone) |
| `swap-model.sh` | Switch the active model by substring; updates all Claude→provider mappings |
| `use-local.sh` | Source to configure Claude Code env vars |
| `DEEPSEEK-V4-FLASH-STATUS.md` | Status + how-to-verify for the parked DeepSeek-V4-Flash Q2 GGUF |
| `check-deepseek-v4-ready.sh` | Probe whether the runtime can load DeepSeek-V4 yet (exit 0 ready / 1 not) |
| `pyproject.toml` | Python deps (managed by `uv sync`) |
| `requirements.txt` | Pip-style copy of deps (kept for parity with upstream) |
| `proxy.log` | uvicorn stdout/stderr (generated; gitignored) |
| `debug.log` | Per-request debug log (UniClaudeProxy's `debug_logger`) (generated; gitignored) |
| `THIRD_PARTY_LICENSES/UniClaudeProxy-LICENSE` | MIT license attribution |

## Verifying cch_stripper

After traffic has flowed:

```bash
grep "CCH_STRIPPER" debug.log | tail
```

You should see one `removed 1 billing-header block(s)` line per Claude Code
request. If it stops appearing, the prefix cache will silently regress to
cold prefill on every turn (~60-90s on a 50K-token prompt).

## Performance notes (LM Studio + GGUF on consumer Blackwell)

These were measured against the previous LiteLLM-based incarnation of this
project, on DGX Spark with Gemma 4 26B-A4B-it Q4_K_M, all layers on GPU,
262K loaded context. Equivalent ballpark applies to UniClaudeProxy + any
GGUF — llama.cpp's slot cache behaves the same:

| Workload | Time | Effective rate |
|---|---|---|
| Cold ~50K-token prompt | ~66s | ~915 tok/s prefill |
| Warm ~50K-token prompt (slot reuse) | ~3.5s | ~17,000 tok/s |
| Cold ~3K-token prompt | ~6-7s | varies |

If GPU offload is misconfigured (any layers on CPU), expect a ~10-20×
slowdown — verify in LM Studio that all layers are on the GPU.

## Comparison with `vllm-dgx-spark`

This project is the LM Studio path. For the vLLM/NVFP4 path on the same
hardware, see `~/Documents/vllm-dgx-spark/`. Trade-offs:

| | vLLM + NVFP4 (`vllm-dgx-spark`) | LM Studio + GGUF (this project) |
|---|---|---|
| Runtime | vLLM with paged KV + block-level prefix cache | llama.cpp with slot-based cache |
| Quant | NVFP4 (modelopt_fp4) | GGUF Q4_K_M / Q5 / Q6 |
| Cold prefill rate | ~5,000–7,000 tok/s | ~900 tok/s |
| Warm prefix-cache hit | ~99.96% per cached request | ~95%+ if slot is preserved |
| Setup complexity | Higher (Docker, kernel patches) | Lower (LM Studio is GUI-driven) |
| Streaming tool calls | Supported | Supported (via UniClaudeProxy, not LiteLLM) |
| Available models | Anything with a working NVFP4 quant + supported architecture | Anything with a GGUF + LM Studio runtime support |

LM Studio is the easier path when trying a model that doesn't have a working
NVFP4 setup yet (e.g. hybrid GatedDeltaNet+MoE models like Qwen3-Coder-Next).
vLLM is the higher-perf path once a model is properly supported.

The catch on the GGUF side: LM Studio can only load architectures its bundled
llama.cpp runtime knows. Brand-new architectures (e.g. DeepSeek-V4's `deepseek4`)
won't load until the runtime catches up — see `DEEPSEEK-V4-FLASH-STATUS.md` for a
worked example and a readiness checker.

## Attribution

This project is built on [UniClaudeProxy](https://github.com/vibheksoni/UniClaudeProxy)
by vibheksoni. UniClaudeProxy provides the FastAPI app, all converters
(`anthropic_to_openai`, `openai_to_anthropic`, etc.), provider abstraction,
ReAct fallback, and config hot-reloading. This project adds a cch_stripper
hook in `app/main.py` and DGX Spark-specific lifecycle scripts.

UniClaudeProxy is MIT-licensed; the upstream license text is preserved in
`THIRD_PARTY_LICENSES/UniClaudeProxy-LICENSE`. Modifications in this fork
are noted in their respective source files.
