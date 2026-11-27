#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""List Chrome profiles and Clash Verge remote subscriptions. Names only, no URLs."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

# Minimal YAML subset reader for profiles.yaml (list of mappings). Avoids PyYAML.


def _parse_scalar(val: str):
    val = val.strip()
    if val in ("null", "~", ""):
        return None
    if val.startswith("'") and val.endswith("'") and len(val) >= 2:
        return val[1:-1]
    if val.startswith('"') and val.endswith('"') and len(val) >= 2:
        return json.loads(val)
    if val.lower() in ("true", "false"):
        return val.lower() == "true"
    return val


def parse_profiles_yaml(text: str) -> dict:
    current = None
    m = re.search(r"(?m)^current:\s*(.*)$", text)
    if m:
        current = _parse_scalar(m.group(1))
    items = []
    item = None
    in_items = False
    for raw in text.splitlines():
        line = raw.rstrip()
        if line.startswith("items:"):
            in_items = True
            continue
        if not in_items:
            continue
        if re.match(r"^- uid:\s*", line):
            if item:
                items.append(item)
            item = {"uid": _parse_scalar(line.split(":", 1)[1])}
            continue
        if item is None:
            continue
        if re.match(r"^\s+\S", line) and ":" in line and not line.lstrip().startswith("-"):
            key, val = line.lstrip().split(":", 1)
            # skip nested option/selected/url/extra to avoid collecting tokens
            if key in ("url", "selected", "option", "extra", "home", "desc"):
                continue
            if key in ("uid", "type", "name", "file", "updated"):
                item[key] = _parse_scalar(val)
        # ignore deeper lists
    if item:
        items.append(item)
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
    # Directory names match exactly after trimming spaces; common names such as Default are matched case-insensitively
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
        # name, uid, file, current flag — no urls
        flag = "current" if it.get("uid") == data.get("current") else ""
        print("\t".join([str(it.get("name") or ""), str(it.get("uid") or ""), str(it.get("file") or ""), flag]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
