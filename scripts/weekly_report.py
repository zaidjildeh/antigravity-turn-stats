#!/usr/bin/env python3
"""On-demand weekly token usage report for Antigravity Turn Stats plugin (macOS / Linux)."""

import argparse
from datetime import datetime, timedelta
import glob
import json
import os
import sys

WEEKDAYS = {
    "monday": 0,
    "tuesday": 1,
    "wednesday": 2,
    "thursday": 3,
    "friday": 4,
    "saturday": 5,
    "sunday": 6,
}
CANONICAL_DAYS = [
    "Monday",
    "Tuesday",
    "Wednesday",
    "Thursday",
    "Friday",
    "Saturday",
    "Sunday",
]


def format_tokens(count: int) -> str:
    count = max(0, int(count))
    if count < 1000:
        return f"{count} t"
    if count < 1_000_000:
        val = f"{count / 1000.0:.1f}".rstrip("0").rstrip(".")
        return f"{val} k t"
    val = f"{count / 1_000_000.0:.1f}".rstrip("0").rstrip(".")
    return f"{val} M t"


def parse_iso_local(ts: str) -> datetime:
    if ts.endswith("Z"):
        ts = ts[:-1] + "+00:00"
    return datetime.fromisoformat(ts).astimezone().replace(tzinfo=None)


def get_data_dir() -> str:
    plugin_data = os.environ.get("PLUGIN_DATA", "").strip()
    if plugin_data:
        return plugin_data
    return os.path.join(os.path.expanduser("~"), ".gemini", "turn-stats-data")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate weekly token usage report.")
    parser.add_argument("--weeks", type=int, default=8, help="Number of weeks (1-9, max 2 months)")
    parser.add_argument("--set-reset-weekday", default="", help="Set weekly reset weekday (Monday..Sunday)")
    parser.add_argument("--set-reset-time", default="", help="Set weekly reset local time (HH:MM)")
    parser.add_argument("--show-intermediate", default="", help="Toggle intermediate △ stats: on or off")
    args = parser.parse_args()

    weeks = max(1, min(9, args.weeks))
    data_dir = get_data_dir()
    config_path = os.path.join(data_dir, "config.json")
    is_updating = bool(args.set_reset_weekday or args.set_reset_time or args.show_intermediate)

    cfg = {"resetWeekday": "Monday", "resetTime": "00:00", "showIntermediate": True}
    if os.path.isfile(config_path):
        try:
            with open(config_path, "r", encoding="utf-8") as cf:
                loaded = json.load(cf)
            if loaded.get("resetWeekday"):
                cfg["resetWeekday"] = str(loaded["resetWeekday"])
            if loaded.get("resetTime"):
                cfg["resetTime"] = str(loaded["resetTime"])
            if "showIntermediate" in loaded:
                cfg["showIntermediate"] = bool(loaded["showIntermediate"])
        except Exception:
            pass

    toggle_only = False
    if args.show_intermediate:
        norm = args.show_intermediate.strip().lower()
        if norm in ("on", "true", "1", "yes"):
            cfg["showIntermediate"] = True
        elif norm in ("off", "false", "0", "no"):
            cfg["showIntermediate"] = False
        else:
            print(f"Invalid --show-intermediate value '{args.show_intermediate}'. Use 'on' or 'off'.", file=sys.stderr)
            sys.exit(1)
        if not args.set_reset_weekday and not args.set_reset_time:
            toggle_only = True

    if args.set_reset_weekday:
        key = args.set_reset_weekday.strip().lower()
        if key not in WEEKDAYS:
            print(f"Invalid weekday '{args.set_reset_weekday}'.", file=sys.stderr)
            sys.exit(1)
        cfg["resetWeekday"] = CANONICAL_DAYS[WEEKDAYS[key]]

    if args.set_reset_time:
        parts = args.set_reset_time.strip().split(":")
        if len(parts) != 2 or not parts[0].isdigit() or not parts[1].isdigit():
            print(f"Invalid time '{args.set_reset_time}'. Use HH:MM.", file=sys.stderr)
            sys.exit(1)
        h, m = int(parts[0]), int(parts[1])
        if not (0 <= h <= 23 and 0 <= m <= 59):
            print(f"Invalid time '{args.set_reset_time}'.", file=sys.stderr)
            sys.exit(1)
        cfg["resetTime"] = f"{h:02d}:{m:02d}"

    try:
        os.makedirs(data_dir, exist_ok=True)
        if is_updating or not os.path.exists(config_path):
            with open(config_path, "w", encoding="utf-8") as cf:
                json.dump(cfg, cf)
                cf.write("\n")
    except Exception as exc:
        if is_updating:
            print(f"Could not save config to {config_path}: {exc}", file=sys.stderr)
            sys.exit(1)

    if toggle_only:
        state_label = (
            "enabled (showing △ per-step deltas and Σ final totals)"
            if cfg["showIntermediate"]
            else "disabled (showing only Σ final totals)"
        )
        print(f"Intermediate turn stats: {state_label}")
        print(f"Config saved: {config_path}")
        return

    target_dow = WEEKDAYS.get(cfg["resetWeekday"].lower(), 0)
    rh, rm = [int(x) for x in cfg["resetTime"].split(":")]

    now_local = datetime.now()
    today_reset = now_local.replace(hour=rh, minute=rm, second=0, microsecond=0)
    days_back = (now_local.weekday() - target_dow) % 7
    current_week_start = today_reset - timedelta(days=days_back)
    if current_week_start > now_local:
        current_week_start -= timedelta(days=7)

    oldest_week_start = current_week_start - timedelta(days=7 * (weeks - 1))

    dedup = {}

    history_path = os.path.join(data_dir, "history.jsonl")
    if os.path.isfile(history_path):
        with open(history_path, "r", encoding="utf-8") as hf:
            for line in hf:
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                    dt_local = parse_iso_local(str(obj["ts"]))
                    if dt_local < oldest_week_start:
                        continue
                    dedup[(str(obj.get("cid")), obj.get("step"))] = (
                        dt_local,
                        int(obj.get("r") or 0),
                        int(obj.get("w") or 0),
                    )
                except Exception:
                    continue

    gemini_root = os.path.join(os.path.expanduser("~"), ".gemini")
    for product in ("antigravity", "antigravity-cli", "antigravity-ide"):
        pattern = os.path.join(gemini_root, product, "brain", "*", ".system_generated", "logs", "transcript.jsonl")
        for tpath in glob.glob(pattern):
            cid = os.path.basename(os.path.dirname(os.path.dirname(os.path.dirname(tpath))))
            try:
                with open(tpath, "r", encoding="utf-8") as tf:
                    for line in tf:
                        if '"PLANNER_RESPONSE"' not in line:
                            continue
                        try:
                            obj = json.loads(line)
                            if obj.get("type") != "PLANNER_RESPONSE" or not obj.get("created_at"):
                                continue
                            dt_local = parse_iso_local(str(obj["created_at"]))
                            if dt_local < oldest_week_start:
                                continue
                            r = int(obj.get("input_tokens") or 0) + int(obj.get("cache_read_tokens") or 0)
                            w = int(obj.get("output_tokens") or 0)
                            dedup[(cid, obj.get("step_index"))] = (dt_local, r, w)
                        except Exception:
                            continue
            except Exception:
                continue

    buckets = []
    for i in range(weeks - 1, -1, -1):
        ws = current_week_start - timedelta(days=7 * i)
        we = ws + timedelta(days=7)
        buckets.append(
            {
                "start": ws,
                "label": ws.strftime("%b %d"),
                "range": f"{ws.strftime('%b %d')} - {(we - timedelta(minutes=1)).strftime('%b %d')}",
                "read": 0,
                "write": 0,
            }
        )

    for dt_local, r, w in dedup.values():
        offset_days = (dt_local - oldest_week_start).total_seconds() / 86400.0
        if offset_days < 0:
            continue
        idx = int(offset_days // 7)
        if 0 <= idx < len(buckets):
            buckets[idx]["read"] += r
            buckets[idx]["write"] += w

    first_non_zero = next((i for i, b in enumerate(buckets) if b["read"] > 0 or b["write"] > 0), -1)
    active = [buckets[-1]] if first_non_zero < 0 else buckets[first_non_zero:]

    max_val = max((max(b["read"], b["write"]) for b in active), default=0)
    if max_val >= 1_000_000:
        divisor, unit_label = 1_000_000.0, "M tokens"
    else:
        divisor, unit_label = 1000.0, "k tokens"

    x_labels = ", ".join(f'"{b["label"]}"' for b in active)
    read_series = ", ".join(f"{b['read'] / divisor:.2f}".rstrip("0").rstrip(".") or "0" for b in active)
    write_series = ", ".join(f"{b['write'] / divisor:.2f}".rstrip("0").rstrip(".") or "0" for b in active)

    print(f"### Weekly Token Usage (Reset: {cfg['resetWeekday']} {cfg['resetTime']} local time)\n")
    print("```mermaid")
    print("xychart-beta")
    print(f'    title "Weekly Token Usage ({unit_label}) — Read (bars) vs Write (line)"')
    print(f"    x-axis [{x_labels}]")
    print(f'    y-axis "{unit_label}"')
    print(f"    bar [{read_series}]")
    print(f"    line [{write_series}]")
    print("```\n")
    print("| Quota Week | Read | Write | Total | WoW Change |")
    print("| :--- | ---: | ---: | ---: | ---: |")

    prev_total = -1
    grand_r = 0
    grand_w = 0
    for b in active:
        tot = b["read"] + b["write"]
        grand_r += b["read"]
        grand_w += b["write"]
        if prev_total <= 0:
            wow = "—"
        else:
            pct = ((tot - prev_total) / prev_total) * 100.0
            wow = f"{'+' if pct >= 0 else ''}{pct:.1f}%"
        prev_total = tot
        print(
            f"| {b['range']} | {format_tokens(b['read'])} | {format_tokens(b['write'])} | {format_tokens(tot)} | {wow} |"
        )

    print(
        f"| **Total ({len(active)} wk)** | **{format_tokens(grand_r)}** | **{format_tokens(grand_w)}** | **{format_tokens(grand_r + grand_w)}** | |"
    )
    print(f"\n_Deduplicated events: {len(dedup)} · Config: `{config_path}`_")


if __name__ == "__main__":
    main()
