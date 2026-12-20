#!/usr/bin/env python3
"""PostInvocation hook for Antigravity Turn Stats plugin (macOS / Linux)."""

from datetime import datetime, timezone
import json
import os
import re
import sys


def format_duration(seconds: float) -> str:
    seconds = max(0.0, seconds)
    if seconds < 59.5:
        return f"{round(seconds)} s"
    if seconds < 3600:
        return f"{round(seconds / 60.0)} min"
    hours = f"{seconds / 3600.0:.1f}".rstrip("0").rstrip(".")
    return f"{hours} h"


def format_tokens(count: int) -> str:
    count = max(0, int(count))
    if count < 1000:
        return f"{count} t"
    if count < 1_000_000:
        val = f"{count / 1000.0:.1f}".rstrip("0").rstrip(".")
        return f"{val} k t"
    val = f"{count / 1_000_000.0:.1f}".rstrip("0").rstrip(".")
    return f"{val} M t"


def _title_token(token: str) -> str:
    if not token:
        return ""
    if token == "gpt":
        return "GPT"
    if len(token) == 1:
        return token.upper()
    return token[0].upper() + token[1:]


def _format_model_tokens(raw: str) -> str:
    if not raw or not raw.strip():
        return ""
    tmp = re.sub(r"(?<=\d)-(?=\d)", ".", raw)
    return " ".join(_title_token(tok) for tok in tmp.split("-") if tok)


def format_model_short(model: str) -> str:
    if not model or not model.strip():
        return ""
    s = model.strip().lower()

    # 1. Extract trailing thinking level
    think = ""
    for pattern, abbr in (
        (r"-(xhigh|extra|max)$", "XH"),
        (r"-high$", "H"),
        (r"-(medium|med)$", "M"),
        (r"-low$", "L"),
        (r"-(minimal|min)$", "Min"),
        (r"-(none|off)$", ""),
    ):
        m = re.search(pattern, s)
        if m:
            think = abbr
            s = s[: m.start()]
            break

    # 2. Strip non-essential modifier segments
    s = re.sub(r"-(?:tiered|preview|latest|exp)(?=-|$)", "", s)

    # 3. Normalize base model name
    m_orch = re.match(r"^gemini-(?:pro-)?orchestrator-(.+)$", s)
    m_gem = re.match(
        r"^gemini-(?:\d+(?:[.-]\d+)?-)?(neon|carbon|hydrogen|helium|argon|pro|flash|flash-lite)$",
        s,
    )
    m_cl = re.match(r"^claude-(opus|sonnet|haiku)(?:-(.+))?$", s)

    if m_orch:
        base = "Orch " + _format_model_tokens(m_orch.group(1))
    elif m_gem:
        fam = m_gem.group(1)
        base = "Flash Lite" if fam == "flash-lite" else _title_token(fam)
    elif m_cl:
        fam = _title_token(m_cl.group(1))
        ver = m_cl.group(2)
        base = f"{fam} {_format_model_tokens(ver)}" if ver else fam
    else:
        stripped = re.sub(r"^(?:gemini-\d+(?:[.-]\d+)?-|gemini-|claude-)", "", s)
        base = _format_model_tokens(stripped)

    if not base:
        return ""
    return f"{base} {think}" if think else base


def parse_iso_utc(ts: str) -> datetime:
    if ts.endswith("Z"):
        ts = ts[:-1] + "+00:00"
    return datetime.fromisoformat(ts)


def get_data_dir() -> str:
    plugin_data = os.environ.get("PLUGIN_DATA", "").strip()
    if plugin_data:
        return plugin_data
    return os.path.join(os.path.expanduser("~"), ".gemini", "turn-stats-data")


def append_history(cid: str, step_idx: int, ts: str, read_tokens: int, write_tokens: int) -> None:
    try:
        data_dir = get_data_dir()
        os.makedirs(data_dir, exist_ok=True)
        config_path = os.path.join(data_dir, "config.json")
        if not os.path.exists(config_path):
            with open(config_path, "w", encoding="utf-8") as cf:
                json.dump({"resetWeekday": "Monday", "resetTime": "00:00", "showIntermediate": True}, cf)
                cf.write("\n")
        history_path = os.path.join(data_dir, "history.jsonl")
        rec = {
            "cid": cid or "unknown",
            "step": step_idx,
            "ts": ts or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "r": read_tokens,
            "w": write_tokens,
        }
        with open(history_path, "a", encoding="utf-8") as hf:
            hf.write(json.dumps(rec, ensure_ascii=True) + "\n")
    except Exception:
        pass


def main() -> None:
    try:
        raw = sys.stdin.read()
        if not raw.strip():
            print("{}")
            return

        payload = json.loads(raw)
        transcript_path = payload.get("transcriptPath", "")
        if not transcript_path or not os.path.isfile(transcript_path):
            print("{}")
            return

        entries = []
        last_user_idx = -1
        with open(transcript_path, "r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                except json.JSONDecodeError:
                    continue
                entries.append(obj)
                if obj.get("type") == "USER_INPUT":
                    last_user_idx = len(entries) - 1

        if last_user_idx < 0:
            print("{}")
            return

        cum_read = 0
        cum_write = 0
        latest_planner = None
        turn_models: list[str] = []
        for entry in entries[last_user_idx + 1 :]:
            if entry.get("type") == "PLANNER_RESPONSE":
                latest_planner = entry
                cum_read += int(entry.get("input_tokens") or 0)
                cum_read += int(entry.get("cache_read_tokens") or 0)
                cum_write += int(entry.get("output_tokens") or 0)
                m_short = format_model_short(str(entry.get("model") or ""))
                if m_short and m_short not in turn_models:
                    turn_models.append(m_short)

        if latest_planner is None:
            print("{}")
            return

        step_read = int(latest_planner.get("input_tokens") or 0) + int(
            latest_planner.get("cache_read_tokens") or 0
        )
        step_write = int(latest_planner.get("output_tokens") or 0)

        append_history(
            str(payload.get("conversationId") or "unknown"),
            int(latest_planner.get("step_index", -1)),
            str(latest_planner.get("created_at") or ""),
            step_read,
            step_write,
        )

        now_utc = datetime.now(timezone.utc)
        has_tool_calls = bool(latest_planner.get("tool_calls"))

        show_intermediate = True
        try:
            cfg_file = os.path.join(get_data_dir(), "config.json")
            if os.path.isfile(cfg_file):
                with open(cfg_file, "r", encoding="utf-8") as cf:
                    cfg_obj = json.load(cf)
                if "showIntermediate" in cfg_obj:
                    show_intermediate = bool(cfg_obj["showIntermediate"])
        except Exception:
            pass

        if has_tool_calls:
            if not show_intermediate:
                print("{}")
                return
            elapsed = (now_utc - parse_iso_utc(latest_planner["created_at"])).total_seconds()
            step_model = format_model_short(str(latest_planner.get("model") or ""))
            model_part = f"\U0001f916 {step_model}, " if step_model else ""
            body = (
                f"\u25b3 ({model_part}\u23f1 {format_duration(elapsed)}, "
                f"\U0001f4d6 {format_tokens(step_read)}, "
                f"\u270d\ufe0f {format_tokens(step_write)})"
            )
        else:
            elapsed = (now_utc - parse_iso_utc(entries[last_user_idx]["created_at"])).total_seconds()
            turn_model_str = " \u2192 ".join(turn_models)
            model_part = f"\U0001f916 {turn_model_str}, " if turn_model_str else ""
            body = (
                f"\u03a3 ({model_part}\u23f1 {format_duration(elapsed)}, "
                f"\U0001f4d6 {format_tokens(cum_read)}, "
                f"\u270d\ufe0f {format_tokens(cum_write)})"
            )

        summary = f'<div align="right">\n\n[_{body}_](customization://turn-stats)\n\n</div>'
        result = {
            "injectSteps": [
                {
                    "systemMessage": {
                        "systemMessage": "",
                        "metadata": {"user_markdown": summary},
                    }
                }
            ],
            "terminationBehavior": "",
        }
        print(json.dumps(result, ensure_ascii=True))
    except Exception:
        print("{}")


if __name__ == "__main__":
    main()
