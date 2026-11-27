#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Surgically edit Clash Verge Rev global Script.js for per-Chrome-profile listeners.

Never prints proxy credentials. Multiple account blocks can coexist.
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
LEGACY_BEGIN_RE = re.compile(r"^// >>> chrome-hpcjoey-jp\b.*$", re.M)
LEGACY_END = "// <<< chrome-hpcjoey-jp"
ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$")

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


def _strip_trailing_ws_lines(text: str) -> str:
    return text.rstrip() + ("\n" if text.endswith("\n") or text else "")


def has_runtime(text: str) -> bool:
    return RUNTIME_BEGIN in text and RUNTIME_END in text


def list_account_ids(text: str) -> list[str]:
    ids = re.findall(r"^// >>> chrome-dedicated:([A-Za-z0-9._-]+)\s*$", text, re.M)
    return ids


def list_used_ports(text: str) -> list[int]:
    ports: set[int] = set()
    for m in re.finditer(r"\bHPCJOEY_JP_PORT\s*=\s*(\d+)", text):
        ports.add(int(m.group(1)))
    for m in re.finditer(r'^\s*"?port"?\s*:\s*(\d+)\s*,?\s*$', text, re.M):
        # This also matches node server ports inside proxy objects (e.g. 8080, 443).
        # Only treat ports in the dedicated range as reserved listener ports.
        val = int(m.group(1))
        if 17841 <= val <= 17999:
            ports.add(val)
    for m in re.finditer(r"\bport:\s*(\d+)\s*,", text):
        val = int(m.group(1))
        if 17841 <= val <= 17999:
            ports.add(val)
    return sorted(ports)


def extract_balanced_object(text: str, start_idx: int) -> tuple[str, int]:
    """start_idx points at the opening '{'. Returns (object_text, index_after)."""
    if start_idx >= len(text) or text[start_idx] != "{":
        raise ScriptError("Could not find the start of the object '{{'")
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


def _const_string(text: str, name: str) -> Optional[str]:
    m = re.search(r'const\s+%s\s*=\s*"([^"]*)"\s*;' % re.escape(name), text)
    return m.group(1) if m else None


def _const_int(text: str, name: str) -> Optional[int]:
    m = re.search(r"const\s+%s\s*=\s*(\d+)\s*;" % re.escape(name), text)
    return int(m.group(1)) if m else None


def migrate_legacy_hpcjoey(text: str) -> tuple[str, bool]:
    """Convert the original single-account hpcJoey block into a marked toolkit block."""
    m = LEGACY_BEGIN_RE.search(text)
    if not m:
        return text, False
    start = m.start()
    stop = text.find(LEGACY_END, start)
    if stop < 0:
        raise ScriptError("Legacy chrome-hpcjoey-jp block is missing its end marker")
    end = stop + len(LEGACY_END)
    legacy = text[start:end]
    name = _const_string(legacy, "HPCJOEY_JP_NAME") or "hpcJoey-JP-固定"
    listener = _const_string(legacy, "HPCJOEY_JP_LISTENER") or "chrome-hpcjoey-jp"
    port = _const_int(legacy, "HPCJOEY_JP_PORT") or 17841
    pm = re.search(r"const\s+HPCJOEY_JP_PROXY\s*=\s*\{", legacy)
    if not pm:
        raise ScriptError("Could not find HPCJOEY_JP_PROXY in the legacy block")
    obj, _ = extract_balanced_object(legacy, pm.end() - 1)
    account_id = "hpcjoey-jp"
    new_block = build_block(
        account_id=account_id,
        fixed_name=name,
        listener=listener,
        port=port,
        proxy_js=obj,
        comment="Migrated by the toolkit from the legacy chrome-hpcjoey-jp block; the node and port are unchanged.",
    )
    out = text[:start] + new_block + text[end:]
    log("Migrated the legacy hpcJoey block into a coexistable marker block (port %s unchanged)." % port)
    return out, True


def _remove_default_empty_main(text: str) -> str:
    return DEFAULT_EMPTY_MAIN_RE.sub("// Define main function (script entry)\n\n", text, count=1)


def _rename_existing_main(text: str) -> str:
    """Rename a user-supplied main() so the runtime can call it."""
    if "__user_main" in text:
        return text
    # Only rename a main() that is outside the runtime and not already ours.
    runtime_span = _find_block_span(text, RUNTIME_BEGIN, RUNTIME_END) if has_runtime(text) else None
    for m in FUNCTION_MAIN_RE.finditer(text):
        if runtime_span and runtime_span[0] <= m.start() <= runtime_span[1]:
            continue
        return text[: m.start()] + "function __user_main(" + text[m.end() :]
    return text


def ensure_runtime(text: str) -> str:
    text, _ = migrate_legacy_hpcjoey(text)
    text = _remove_default_empty_main(text)
    if not has_runtime(text):
        text = _rename_existing_main(text)
        # Insert runtime after the header comment if present, else at top.
        header = "// Define main function (script entry)"
        idx = text.find(header)
        if idx >= 0:
            insert_at = idx + len(header)
            text = text[:insert_at] + "\n\n" + RUNTIME_JS + text[insert_at:]
        else:
            text = RUNTIME_JS + "\n" + text
        log("Wrote the multi-account runtime into the global extension script.")
    elif "function main(" not in text[text.find(RUNTIME_BEGIN) : text.find(RUNTIME_END) + len(RUNTIME_END)]:
        raise ScriptError("Runtime markers are present, but main() is missing. Check Script.js.")
    return _normalize_blank_lines(text)


def _normalize_blank_lines(text: str) -> str:
    text = re.sub(r"\n{3,}", "\n\n", text)
    if not text.endswith("\n"):
        text += "\n"
    return text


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
            '  id: %s,' % json.dumps(account_id, ensure_ascii=False),
            '  name: %s,' % json.dumps(fixed_name, ensure_ascii=False),
            '  listener: %s,' % json.dumps(listener, ensure_ascii=False),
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
        log("Updated account marker block: %s" % account_id)
    else:
        if not text.endswith("\n"):
            text += "\n"
        text = text + "\n" + block
        log("Appended account marker block: %s" % account_id)
    return _normalize_blank_lines(text)


def remove_block(text: str, account_id: str) -> tuple[str, bool]:
    begin = _block_begin(account_id)
    end = _block_end(account_id)
    if begin not in text:
        return text, False
    span = _find_block_span(text, begin, end)
    assert span is not None
    text = (text[: span[0]] + text[span[1] :]).replace("\n\n\n", "\n\n")
    log("Removed account marker block: %s" % account_id)
    return _normalize_blank_lines(text), True



DEFAULT_MAIN = (
    "// Define main function (script entry)\n"
    "\n"
    "function main(config, profileName) {\n"
    "  return config;\n"
    "}\n"
)
HPCJOEY_ID = "hpcjoey-jp"


def has_hpcjoey(text: str) -> bool:
    if LEGACY_BEGIN_RE.search(text):
        return True
    return _block_begin(HPCJOEY_ID) in text


def remove_legacy_block(text: str) -> tuple[str, bool]:
    m = LEGACY_BEGIN_RE.search(text)
    if not m:
        return text, False
    start = m.start()
    stop = text.find(LEGACY_END, start)
    if stop < 0:
        raise ScriptError("Legacy chrome-hpcjoey-jp block is missing its end marker")
    end = stop + len(LEGACY_END)
    text = text[:start] + text[end:]
    log("Removed the legacy hpcJoey marker block.")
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


def remove_hpcjoey(text: str) -> tuple[str, bool]:
    """Remove only the hpcJoey legacy or dedicated block. Leave other accounts intact."""
    text, a = remove_legacy_block(text)
    text, b = remove_block(text, HPCJOEY_ID)
    text = ensure_main_exists(text)
    if a or b:
        log("Removed only the hpcJoey marker block; other account blocks were left unchanged.")
    else:
        log("Script.js has no hpcJoey marker block (nothing to remove).")
    return text, a or b


def extract_hpcjoey_block(payload: str) -> str:
    if LEGACY_BEGIN_RE.search(payload):
        payload, _ = migrate_legacy_hpcjoey(payload)
    begin = _block_begin(HPCJOEY_ID)
    if begin not in payload:
        raise ScriptError("The enable copy does not contain an hpcJoey marker block")
    span = _find_block_span(payload, begin, _block_end(HPCJOEY_ID))
    assert span is not None
    return payload[span[0] : span[1]]


def upsert_hpcjoey_from_payload(live: str, payload: str) -> tuple[str, str]:
    """Insert only the hpcJoey block. Never replace the whole Script.js."""
    if has_hpcjoey(live):
        log("The global extension script already contains the hpcJoey marker block; not writing it again.")
        return live, "already"
    block = extract_hpcjoey_block(payload)
    if "17841" not in block or "chrome-hpcjoey-jp" not in block or "hpcJoey-JP-固定" not in block:
        raise ScriptError("The enable copy is incomplete; aborted.")
    live = upsert_block(live, HPCJOEY_ID, block)
    log("Wrote only the hpcJoey marker block; other account blocks were left unchanged.")
    return live, "inserted"


def parse_json_proxy_to_js(proxy_obj: dict, fixed_name: str) -> str:
    if not isinstance(proxy_obj, dict):
        raise ScriptError("Node definition is not an object")
    obj = dict(proxy_obj)
    obj["name"] = fixed_name
    # JSON is valid JS for this data (strings, numbers, bools, null, nested objects/arrays).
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
        log("Script.js has no marker block for this account: %s (nothing to remove)" % account_id)
        sys.exit(0)


def cmd_list(path: Path) -> None:
    text = _load(path)
    ids = list_account_ids(text)
    ports = list_used_ports(text)
    print("accounts=" + (",".join(ids) if ids else ""))
    print("ports=" + (",".join(str(p) for p in ports) if ports else ""))
    print("runtime=" + ("yes" if has_runtime(text) else "no"))
    print("legacy=" + ("yes" if LEGACY_BEGIN_RE.search(text) else "no"))
    print("hpcjoey=" + ("yes" if has_hpcjoey(text) else "no"))


def cmd_remove_hpcjoey(path: Path) -> None:
    text, found = remove_hpcjoey(_load(path))
    _save(path, text)
    if not found:
        sys.exit(0)


def cmd_upsert_hpcjoey_from(path: Path, payload: Path) -> None:
    text, status = upsert_hpcjoey_from_payload(_load(path), _load(payload))
    _save(path, text)
    print("status=" + status)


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

    p = sub.add_parser("remove-hpcjoey")
    p.add_argument("script")

    p = sub.add_parser("upsert-hpcjoey-from")
    p.add_argument("script")
    p.add_argument("--payload", required=True)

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
        elif args.cmd == "remove-hpcjoey":
            cmd_remove_hpcjoey(Path(args.script))
        elif args.cmd == "upsert-hpcjoey-from":
            cmd_upsert_hpcjoey_from(Path(args.script), Path(args.payload))
        elif args.cmd == "ports":
            ports = list_used_ports(_load(Path(args.script)))
            print(",".join(str(p) for p in ports))
        return 0
    except ScriptError as e:
        log("Error: %s" % e)
        return 1


if __name__ == "__main__":
    sys.exit(main())
