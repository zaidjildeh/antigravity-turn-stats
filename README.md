# Turn Stats (v2.1.0)

Zero-token-overhead turn metrics and an on-demand weekly token usage graph for Google Antigravity.

## 1. Live Inline Turn Stats (`PostInvocation` Hook)

Automatically renders a compact, right-aligned, blue italic summary after every model call with **zero extra model calls and zero token cost**:

- **Intermediate (tool-calling) steps** — shows that single step's model/thinking shorthand, duration, and token delta prefixed with `△`:
  ```text
  △ (🤖 Neon XH, ⏱ 4 s, 📖 65.2 k t, ✍️ 310 t)
  ```
- **Final answer** — shows the model (or ordered distinct `→` handoff chain in Orchestrator mode), full turn duration, and cumulative turn tokens prefixed with `Σ`:
  ```text
  Σ (🤖 Neon XH → Helium H, ⏱ 1 min, 📖 267.7 k t, ✍️ 6.7 k t)
  ```
  Thinking-level shorthand: `L` (Low), `M` (Medium), `H` (High), `XH` (Extra / xhigh), `Min` (Minimal).

Clicking the summary opens the **Turn Stats** plugin page so you can toggle the entire plugin on or off anytime.

### Hiding Intermediate (`△`) Steps

If you prefer a quieter chat showing **only** the final `Σ (...)` summary per turn (while still logging every step accurately for weekly reports), you can switch intermediate stats off in any of three ways:

- **In Antigravity chat**: Ask *"Turn off intermediate turn stats"* (or *"Turn on intermediate turn stats"*).
- **Via CLI**:
  - Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\weekly_report.ps1" -ShowIntermediate off`
  - macOS / Linux: `python3 ./scripts/weekly_report.py --show-intermediate off`
- **Config file**: Set `"showIntermediate": false` in `~/.gemini/turn-stats-data/config.json`.

## 2. On-Demand Weekly Usage Graph (`usage-report` Skill)

Ask Antigravity *"Show my weekly token usage graph"* (or invoke `/usage-report`) to generate:
- A **Mermaid `xychart-beta` chart** (up to 2 months / 8–9 weeks) comparing weekly **Read** and **Write** tokens.
- A **week-over-week comparison table** with totals and `%` change.
- **Hybrid deduplicated tracking**: merges local history (`~/.gemini/turn-stats-data/history.jsonl`) with existing Antigravity transcripts on disk so you get instant history and retain stats even if you delete old chats.
- **Configurable weekly quota reset**: defaults to `Monday 00:00` local time (`~/.gemini/turn-stats-data/config.json`). Ask *"Set my weekly quota reset to Thursday 14:00"* to align buckets with your plan's reset window.

## Platform Support

- **Windows**: Built-in Windows PowerShell (`scripts/turn_stats.ps1`, `scripts/weekly_report.ps1`).
- **macOS & Linux**: Python 3 standard library (`scripts/turn_stats.py`, `scripts/weekly_report.py`).

## Trade-offs & Tips

- **Visual chatter on big multi-step tasks**: On a turn with 15+ tool calls, seeing a `△ (...)` line after every intermediate step can feel noisy. Switch `"showIntermediate": false` (see **Hiding Intermediate (`△`) Steps** above) to show only the final `Σ (...)` line per turn.
- **Small Windows hook latency**: On Windows, spawning `powershell.exe` adds roughly ~200–300 ms per model call. This is barely noticeable next to multi-second LLM responses, though worth knowing on rapid-fire tool chains.
