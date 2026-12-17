---
name: usage-report
description: >-
  Generate a weekly cumulative token usage report and week-over-week graph
  (up to 2 months / 9 weeks) aligned to the user's weekly quota reset schedule,
  configure the weekly quota reset weekday/time, or toggle intermediate △
  tool-step stats on or off. Activate ONLY when the user explicitly asks for
  their weekly token usage, usage graph, reset schedule, or Turn Stats settings.
---

# Weekly Token Usage Report & Settings (`turn-stats`)

Generate an on-demand weekly token usage chart (up to 2 months) and week-over-week comparison table, or update Turn Stats settings (`resetWeekday`, `resetTime`, `showIntermediate`).

## Steps

1.  Determine what the user wants:
    -   **View the weekly usage report** (default: last 8 weeks, max 9 weeks / 2 months).
    -   **Update the weekly quota reset anchor** (e.g. "set my weekly reset to Thursday at 14:00").
    -   **Toggle intermediate `△` tool-step stats on or off** (e.g. "hide intermediate turn stats" / "turn on intermediate turn stats").
2.  Run the script located in this plugin's `scripts/` directory (`../../scripts/` relative to this `SKILL.md`):
    -   **Windows (PowerShell)**:
        -   Weekly report:
            ```powershell
            powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\weekly_report.ps1" -Weeks 8
            ```
        -   Update reset schedule: add `-SetResetWeekday <Day> -SetResetTime <HH:mm>` (24-hour local time).
        -   Toggle intermediate `△` stats: pass `-ShowIntermediate on` or `-ShowIntermediate off`. *(If the terminal sandbox blocks writing to `~/.gemini/turn-stats-data/config.json`, update that JSON file directly with `write_file` / `edit_file`.)*
    -   **macOS / Linux (Python 3)**:
        -   Weekly report:
            ```bash
            python3 "<plugin-root>/scripts/weekly_report.py" --weeks 8
            ```
        -   Update reset schedule: add `--set-reset-weekday <Day> --set-reset-time <HH:MM>`.
        -   Toggle intermediate `△` stats: pass `--show-intermediate on` or `--show-intermediate off`.
3.  Present the returned **Mermaid `xychart-beta` chart** and **Markdown week-over-week table** (or setting confirmation) directly to the user.
