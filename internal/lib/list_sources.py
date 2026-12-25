#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""List Chrome profiles and Clash Verge remote subscriptions. Names only, no URLs."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ALLOWED_PROFILE_KEYS = ("uid", "type", "name", "file", "updated")
SKIP_SECRET_KEYS = ("url", "selected", "option", "extra", "home", "desc")


def _strip_unquoted_comment(val: str) -> str:
    in_q = ""
    esc = False
    for idx, ch in enumerate(val):
        if in_q:
            if in_q == '"' and esc:
                esc = False
                continue
            if in_q == '"' and ch == "\\":
                esc = True
                continue
            if ch == in_q:
                in_q = ""
            continue
        if ch in ("'", '"'):
            in_q = ch
            continue
        if ch == "#" and (idx == 0 or val[idx - 1] in " \t"):
            return val[:idx].rstrip()
    return val


def _parse_scalar(val: str):
    val = _strip_unquoted_comment(val.strip())
    if val in ("null", "Null", "NULL", "~", ""):
        return None
    if val.startswith("'") and val.endswith("'") and len(val) >= 2:
        return val[1:-1].replace("''", "'")
    if val.startswith('"') and val.endswith('"') and len(val) >= 2:
        try:
            return json.loads(val)
        except json.JSONDecodeError:
            return val[1:-1]
    if val.lower() in ("true", "false"):
        return val.lower() == "true"
    return val


def _indent_of(line: str) -> int:
    width = 0
    for ch in line:
        if ch == " ":
            width += 1
        elif ch == "\t":
            width += 2
        else:
            break
    return width


def parse_profiles_yaml(text: str) -> dict:
    """Parse Clash Verge profiles.yaml regardless of mapping key order under items:.

    Never retains `url` or auth fields in memory output.
    Raises ValueError if the document is non-empty garbage lacking profiles.yaml structure.
    """
    stripped = text.lstrip("\ufeff")
    non_comment = [ln for ln in stripped.splitlines() if ln.strip() and not ln.lstrip().startswith("#")]
    if not non_comment:
        return {"current": None, "items": []}

    current = None
    has_known_top = False
    items: list[dict] = []
    item: dict | None = None
    in_items = False
    items_indent = 0
    item_dash_indent: int | None = None
    skip_nested_indent: int | None = None

    for raw in stripped.splitlines():
        line = raw.rstrip("\r\n")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        ind = _indent_of(line)
        content = line.lstrip(" \t")

        if in_items and ind <= items_indent and not content.startswith("-"):
            if item is not None:
                items.append(item)
                item = None
            in_items = False
            item_dash_indent = None
            skip_nested_indent = None

        if not in_items:
            if re.match(r"^current\s*:", content) and ind == 0:
                has_known_top = True
                current = _parse_scalar(content.split(":", 1)[1])
                continue
            m_items = re.match(r"^items\s*:(.*)$", content)
            if m_items and ind == 0:
                has_known_top = True
                rest = _strip_unquoted_comment(m_items.group(1).strip())
                if rest == "[]":
                    in_items = False
                else:
                    in_items = True
                    items_indent = ind
                continue
            if ind == 0 and ":" in content:
                # Other top-level Clash Verge keys such as chain / valid
                has_known_top = True
            continue

        # Inside items:
        if skip_nested_indent is not None:
            if ind > skip_nested_indent:
                continue
            skip_nested_indent = None

        if content.startswith("- ") or content == "-":
            if item_dash_indent is None or ind == item_dash_indent:
                item_dash_indent = ind
                if item is not None:
                    items.append(item)
                item = {}
                after_dash = content[1:].strip()
                if after_dash and ":" in after_dash:
                    k, v = after_dash.split(":", 1)
                    k = k.strip()
                    if k in SKIP_SECRET_KEYS:
                        if not _strip_unquoted_comment(v.strip()):
                            skip_nested_indent = ind + 2
                    elif k in ALLOWED_PROFILE_KEYS:
                        item[k] = _parse_scalar(v)
                continue

        if item is not None and item_dash_indent is not None and ind > item_dash_indent:
            if ":" in content and not content.startswith("-"):
                k, v = content.split(":", 1)
                k = k.strip()
                if k in SKIP_SECRET_KEYS:
                    if not _strip_unquoted_comment(v.strip()):
                        skip_nested_indent = ind
                    continue
                if k in ALLOWED_PROFILE_KEYS:
                    item[k] = _parse_scalar(v)

    if item is not None:
        items.append(item)

    if not has_known_top:
        raise ValueError("Invalid profiles.yaml structure (missing 'items:' or 'current:')")

    return {"current": current, "items": items}


def normalize_email(value: str) -> str:
    return (value or "").strip().lower()


def chrome_profiles(local_state: Path) -> list[dict]:
    """Read only profile.info_cache from Local State. Never opens Cookies or Login Data."""
    data = json.loads(local_state.read_text(encoding="utf-8"))
    info = data.get("profile", {}).get("info_cache", {}) or {}
    rows = []
    for directory, meta in info.items():
        if not isinstance(meta, dict):
            continue
        rows.append(
            {
                "directory": directory,
                "name": meta.get("name") or "",
                "gaia": meta.get("gaia_name") or "",
                "email": (meta.get("user_name") or "").strip(),
            }
        )
    rows.sort(key=lambda r: (r["email"] or r["name"] or r["directory"]).lower())
    return rows


def match_chrome_email(rows: list[dict], email: str) -> list[dict]:
    want = normalize_email(email)
    if not want or "@" not in want:
        return []
    return [r for r in rows if normalize_email(r.get("email") or "") == want]


def match_chrome_directory(rows: list[dict], directory: str) -> list[dict]:
    want = (directory or "").strip()
    if not want:
        return []
    out = [r for r in rows if r.get("directory") == want]
    if out:
        return out
    lowered = want.lower()
    return [r for r in rows if (r.get("directory") or "").lower() == lowered]


def resolve_chrome_input(rows: list[dict], raw: str, mode: str = "auto") -> tuple[str, list[dict]]:
    """mode: email | directory | auto.

    auto: if the input contains @, match as email; otherwise match as a profile directory name. Never guess from the display name.
    """
    text = (raw or "").strip()
    if not text:
        return "empty", []
    if mode == "email" or (mode == "auto" and "@" in text):
        return "email", match_chrome_email(rows, text)
    if mode in ("directory", "auto"):
        return "directory", match_chrome_directory(rows, text)
    return mode, []


def main() -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("chrome")
    p.add_argument("--local-state", required=True)
    p = sub.add_parser("chrome-resolve")
    p.add_argument("--local-state", required=True)
    p.add_argument("--input", required=True)
    p.add_argument("--mode", default="auto", choices=["auto", "email", "directory"])
    p = sub.add_parser("subs")
    p.add_argument("--profiles-yaml", required=True)
    p.add_argument("--current-only", action="store_true")
    args = ap.parse_args()
    if args.cmd == "chrome":
        for row in chrome_profiles(Path(args.local_state)):
            email = row.get("email") or ""
            print("\t".join([row["directory"], row["name"], email]))
        return 0
    if args.cmd == "chrome-resolve":
        rows = chrome_profiles(Path(args.local_state))
        mode, matches = resolve_chrome_input(rows, args.input, args.mode)
        if not matches:
            print("status=none")
            print("mode=" + mode)
            return 2
        print("status=" + ("many" if len(matches) > 1 else "one"))
        print("mode=" + mode)
        for row in matches:
            print("\t".join([row["directory"], row["name"], row.get("email") or ""]))
        return 0
    data = parse_profiles_yaml(Path(args.profiles_yaml).read_text(encoding="utf-8"))
    items = [it for it in data["items"] if it.get("type") == "remote"]
    if args.current_only:
        cur = data.get("current")
        items = [it for it in items if it.get("uid") == cur] or items
    for it in items:
        flag = "current" if it.get("uid") == data.get("current") else ""
        print("\t".join([str(it.get("name") or ""), str(it.get("uid") or ""), str(it.get("file") or ""), flag]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
