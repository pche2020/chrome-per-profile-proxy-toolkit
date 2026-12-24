#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Surgically edit Clash Verge Rev global Script.js for per-Chrome-profile listeners.

Never prints proxy credentials. Multiple account blocks can coexist cleanly.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Optional

RUNTIME_BEGIN = "// === chrome-dedicated-runtime (managed by Chrome Per-Profile Proxy Toolkit; do not edit) ==="
RUNTIME_END = "// === /chrome-dedicated-runtime ==="
BLOCK_BEGIN_FMT = "// >>> chrome-dedicated:{id}"
BLOCK_END_FMT = "// <<< chrome-dedicated:{id}"
ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$")
PORT_MIN = 17801
PORT_MAX = 17999

RUNTIME_JS = """%s
var CHROME_DEDICATED_PROXIES = CHROME_DEDICATED_PROXIES || [];
function __chrome_dedicated_apply(config) {
  config.proxies = Array.isArray(config.proxies) ? config.proxies : [];
  config.listeners = Array.isArray(config.listeners) ? config.listeners : [];
  CHROME_DEDICATED_PROXIES.forEach(function (item) {
    if (!item || !item.name || !item.proxy || !item.listener || !item.port) return;
    config.proxies = config.proxies.filter(function (p) {
      return p && p.name !== item.name;
    });
    config.proxies.unshift(item.proxy);
    config.listeners = config.listeners.filter(function (l) {
      if (!l) return false;
      if (l.name === item.listener) return false;
      if (l.port === item.port && (l.listen === "127.0.0.1" || l.listen === "localhost")) return false;
      return true;
    });
    config.listeners.push({
      name: item.listener,
      type: "mixed",
      port: item.port,
      listen: "127.0.0.1",
      udp: true,
      proxy: item.name,
    });
  });
  return config;
}
function main(config, profileName) {
  if (typeof __user_main === "function") {
    var next = __user_main(config, profileName);
    if (next && typeof next === "object") config = next;
  }
  return __chrome_dedicated_apply(config);
}
%s
""" % (RUNTIME_BEGIN, RUNTIME_END)

DEFAULT_EMPTY_MAIN_RE = re.compile(
    r"// Define main function \(script entry\)\s*"
    r"function main\s*\(\s*config\s*,\s*profileName\s*\)\s*\{\s*return config;\s*\}\s*",
    re.S,
)
FUNCTION_MAIN_RE = re.compile(r"\bfunction\s+main\s*\(")

DEFAULT_MAIN = (
    "// Define main function (script entry)\n"
    "\n"
    "function main(config, profileName) {\n"
    "  return config;\n"
    "}\n"
)


class ScriptError(Exception):
    pass


def log(msg: str) -> None:
    print(msg, file=sys.stderr)


def validate_id(account_id: str) -> str:
    if not ID_RE.match(account_id or ""):
        raise ScriptError("Account id may only use letters, digits, dots, underscores, and hyphens: %r" % account_id)
    return account_id


def _block_begin(account_id: str) -> str:
    return BLOCK_BEGIN_FMT.format(id=validate_id(account_id))


def _block_end(account_id: str) -> str:
    return BLOCK_END_FMT.format(id=validate_id(account_id))


def _find_block_span(text: str, begin: str, end: str) -> Optional[tuple[int, int]]:
    start = text.find(begin)
    if start < 0:
        return None
    stop = text.find(end, start)
    if stop < 0:
        raise ScriptError("Found a start marker but the end marker is missing: %s" % end)
    return start, stop + len(end)


def has_runtime(text: str) -> bool:
    return RUNTIME_BEGIN in text and RUNTIME_END in text


def list_account_ids(text: str) -> list[str]:
    return re.findall(r"^// >>> chrome-dedicated:([A-Za-z0-9._-]+)\s*$", text, re.M)


def list_used_ports(text: str) -> list[int]:
    ports: set[int] = set()
    for m in re.finditer(r'^\s*"?port"?\s*:\s*(\d+)\s*,?\s*$', text, re.M):
        val = int(m.group(1))
        if PORT_MIN <= val <= PORT_MAX:
            ports.add(val)
    for m in re.finditer(r"\bport:\s*(\d+)\s*,", text):
        val = int(m.group(1))
        if PORT_MIN <= val <= PORT_MAX:
            ports.add(val)
    return sorted(ports)


def extract_balanced_object(text: str, start_idx: int) -> tuple[str, int]:
    """start_idx points at the opening '{'. Returns (object_text, index_after)."""
    if start_idx >= len(text) or text[start_idx] != "{":
        raise ScriptError("Could not find the start of the object '{'")
    depth = 0
    i = start_idx
    in_str = False
    quote = ""
    escape = False
    while i < len(text):
        ch = text[i]
        if in_str:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == quote:
                in_str = False
        else:
            if ch in ("'", '"'):
                in_str = True
                quote = ch
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return text[start_idx : i + 1], i + 1
        i += 1
    raise ScriptError("Unbalanced braces in the object")


def _remove_default_empty_main(text: str) -> str:
    return DEFAULT_EMPTY_MAIN_RE.sub("// Define main function (script entry)\n\n", text, count=1)


def _rename_existing_main(text: str) -> str:
    """Rename a user-supplied main() so the runtime can call it."""
    if "__user_main" in text:
        return text
    runtime_span = _find_block_span(text, RUNTIME_BEGIN, RUNTIME_END) if has_runtime(text) else None
    for m in FUNCTION_MAIN_RE.finditer(text):
        if runtime_span and runtime_span[0] <= m.start() <= runtime_span[1]:
            continue
        return text[: m.start()] + "function __user_main(" + text[m.end() :]
    return text


def _normalize_blank_lines(text: str) -> str:
    text = re.sub(r"\n{3,}", "\n\n", text)
    if not text.endswith("\n"):
        text += "\n"
    return text


def ensure_runtime(text: str) -> str:
    text = _remove_default_empty_main(text)
    if not has_runtime(text):
        text = _rename_existing_main(text)
        header = "// Define main function (script entry)"
        idx = text.find(header)
        if idx >= 0:
            insert_at = idx + len(header)
            text = text[:insert_at] + "\n\n" + RUNTIME_JS + text[insert_at:]
        else:
            text = RUNTIME_JS + "\n" + text
        log("Wrote the multi-profile runtime into the global extension script.")
    elif "function main(" not in text[text.find(RUNTIME_BEGIN) : text.find(RUNTIME_END) + len(RUNTIME_END)]:
        raise ScriptError("Runtime markers are present, but main() is missing. Check Script.js.")
    return _normalize_blank_lines(text)


def build_block(
    account_id: str,
    fixed_name: str,
    listener: str,
    port: int,
    proxy_js: str,
    comment: str = "",
) -> str:
    validate_id(account_id)
    if not proxy_js.strip().startswith("{") or not proxy_js.strip().endswith("}"):
        raise ScriptError("The node definition must be a JavaScript object literal")
    lines = [
        _block_begin(account_id),
    ]
    if comment:
        lines.append("// " + comment.replace("\n", " "))
    lines.extend(
        [
            "CHROME_DEDICATED_PROXIES.push({",
            "  id: %s," % json.dumps(account_id, ensure_ascii=False),
            "  name: %s," % json.dumps(fixed_name, ensure_ascii=False),
            "  listener: %s," % json.dumps(listener, ensure_ascii=False),
            "  port: %d," % int(port),
            "  proxy: %s" % proxy_js.strip(),
            "});",
            _block_end(account_id),
            "",
        ]
    )
    return "\n".join(lines)


def upsert_block(text: str, account_id: str, block: str) -> str:
    text = ensure_runtime(text)
    begin = _block_begin(account_id)
    end = _block_end(account_id)
    block = block.strip() + "\n"
    span = _find_block_span(text, begin, end) if begin in text else None
    if span:
        text = text[: span[0]] + block + text[span[1] :].lstrip("\n")
        log("Updated profile marker block: %s" % account_id)
    else:
        if not text.endswith("\n"):
            text += "\n"
        text = text + "\n" + block
        log("Appended profile marker block: %s" % account_id)
    return _normalize_blank_lines(text)


def remove_block(text: str, account_id: str) -> tuple[str, bool]:
    begin = _block_begin(account_id)
    end = _block_end(account_id)
    if begin not in text:
        return text, False
    span = _find_block_span(text, begin, end)
    assert span is not None
    text = (text[: span[0]] + text[span[1] :]).replace("\n\n\n", "\n\n")
    log("Removed profile marker block: %s" % account_id)
    return _normalize_blank_lines(text), True


def ensure_main_exists(text: str) -> str:
    if FUNCTION_MAIN_RE.search(text):
        return _normalize_blank_lines(text)
    body = text.strip()
    if not body or body == "// Define main function (script entry)":
        return DEFAULT_MAIN
    if not text.endswith("\n"):
        text += "\n"
    text += "\nfunction main(config, profileName) {\n  return config;\n}\n"
    return _normalize_blank_lines(text)


def parse_json_proxy_to_js(proxy_obj: dict, fixed_name: str) -> str:
    if not isinstance(proxy_obj, dict):
        raise ScriptError("Node definition is not an object")
    obj = dict(proxy_obj)
    obj["name"] = fixed_name
    return json.dumps(obj, ensure_ascii=False, indent=2)


def _load(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _save(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")


def cmd_ensure(path: Path) -> None:
    _save(path, ensure_runtime(_load(path)))


def cmd_upsert(path: Path, account_id: str, block_path: Path) -> None:
    block = block_path.read_text(encoding="utf-8")
    _save(path, upsert_block(_load(path), account_id, block))


def cmd_remove(path: Path, account_id: str) -> None:
    text, found = remove_block(_load(path), account_id)
    _save(path, text)
    if not found:
        log("Script.js has no marker block for this profile: %s (nothing to remove)" % account_id)
        sys.exit(0)


def cmd_list(path: Path) -> None:
    text = _load(path)
    ids = list_account_ids(text)
    ports = list_used_ports(text)
    print("accounts=" + (",".join(ids) if ids else ""))
    print("ports=" + (",".join(str(p) for p in ports) if ports else ""))
    print("runtime=" + ("yes" if has_runtime(text) else "no"))


def cmd_build_block(args: argparse.Namespace) -> None:
    proxy = json.loads(Path(args.proxy_json).read_text(encoding="utf-8"))
    proxy_js = parse_json_proxy_to_js(proxy, args.fixed_name)
    block = build_block(
        account_id=args.id,
        fixed_name=args.fixed_name,
        listener=args.listener,
        port=int(args.port),
        proxy_js=proxy_js,
        comment=args.comment or "",
    )
    out = Path(args.output)
    out.write_text(block, encoding="utf-8")
    try:
        out.chmod(0o600)
    except OSError:
        pass


def main() -> int:
    parser = argparse.ArgumentParser(description="Edit Clash Verge Script.js dedicated-proxy blocks")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("ensure-runtime")
    p.add_argument("script")

    p = sub.add_parser("upsert")
    p.add_argument("script")
    p.add_argument("--id", required=True)
    p.add_argument("--block", required=True)

    p = sub.add_parser("remove")
    p.add_argument("script")
    p.add_argument("--id", required=True)

    p = sub.add_parser("list")
    p.add_argument("script")

    p = sub.add_parser("build-block")
    p.add_argument("--id", required=True)
    p.add_argument("--fixed-name", required=True)
    p.add_argument("--listener", required=True)
    p.add_argument("--port", required=True, type=int)
    p.add_argument("--proxy-json", required=True)
    p.add_argument("--output", required=True)
    p.add_argument("--comment", default="")

    p = sub.add_parser("ports")
    p.add_argument("script")

    args = parser.parse_args()
    try:
        if args.cmd == "ensure-runtime":
            cmd_ensure(Path(args.script))
        elif args.cmd == "upsert":
            cmd_upsert(Path(args.script), args.id, Path(args.block))
        elif args.cmd == "remove":
            cmd_remove(Path(args.script), args.id)
        elif args.cmd == "list":
            cmd_list(Path(args.script))
        elif args.cmd == "build-block":
            cmd_build_block(args)
        elif args.cmd == "ports":
            ports = list_used_ports(_load(Path(args.script)))
            print(",".join(str(p) for p in ports))
        return 0
    except ScriptError as e:
        log("Error: %s" % e)
        return 1


if __name__ == "__main__":
    sys.exit(main())
