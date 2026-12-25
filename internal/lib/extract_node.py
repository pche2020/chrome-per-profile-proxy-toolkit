#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Extract a Clash proxy by exact name. Writes JSON. Never prints credentials.

Parses Clash/mihomo YAML with a portable stdlib parser (block, flow, mixed,
nested maps/lists, quotes, comments, IPv6 scalars, any indent). If a system YAML engine
is available (PyYAML, or ruby --disable-gems + Psych), it is tried first.
Raises ValueError on corrupted or non-Clash files instead of silently returning empty.
Also reads nodes from local proxy-providers cache files (paths only, never URLs).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any, Optional


def log(msg: str) -> None:
    print(msg, file=sys.stderr)


INFO_NAME_RE = re.compile(
    r"("
    r"剩余流量|距离下次重置|套餐到期|套餐已到期|最新官网|官方网址|到期时间|剩余天数|防失联|"
    r"(?:^|[🌐🔄\s])官网\s*[:：]|"
    r"remaining\s*(?:traffic|data|bandwidth)|time\s*until\s*reset|days?\s*until\s*(?:next\s*)?reset|"
    r"expire[sd]?|expiration|official\s*(?:site|website|url)|traffic\s*left|data\s*remaining|reset\s*in"
    r")",
    re.I,
)


def is_info_node(name: Any) -> bool:
    return bool(INFO_NAME_RE.search(str(name or "")))


def parse_scalar(raw: str) -> Any:
    s = raw.strip()
    if s.endswith(",") and not (s.startswith("{") or s.startswith("[")):
        s = s[:-1].rstrip()
    if s in ("", "~", "null", "Null", "NULL"):
        return None
    low = s.lower()
    if low in ("true", "false"):
        return low == "true"
    if s.startswith("'") and s.endswith("'") and len(s) >= 2:
        return s[1:-1].replace("''", "'")
    if s.startswith('"') and s.endswith('"') and len(s) >= 2:
        try:
            return json.loads(s)
        except json.JSONDecodeError:
            return bytes(s[1:-1], "utf-8").decode("unicode_escape")
    if (s.startswith("'") and not (s.endswith("'") and len(s) >= 2)) or (
        s.startswith('"') and not (s.endswith('"') and len(s) >= 2)
    ):
        raise ValueError("unterminated quoted scalar")
    if re.fullmatch(r"-?\d+", s):
        try:
            return int(s)
        except ValueError:
            return s
    if re.fullmatch(r"-?\d+\.\d+", s):
        try:
            return float(s)
        except ValueError:
            return s
    if " #" in s:
        s = s.split(" #", 1)[0].rstrip()
    return s


# --- flow style ---------------------------------------------------------

def _skip_ws_comment(s: str, i: int) -> int:
    n = len(s)
    while i < n:
        ch = s[i]
        if ch in " \t\n\r":
            i += 1
            continue
        if ch == "#":
            while i < n and s[i] not in "\n\r":
                i += 1
            continue
        break
    return i


def _parse_quoted(s: str, i: int) -> tuple[str, int]:
    q = s[i]
    i += 1
    if q == "'":
        out = []
        while i < len(s):
            if s[i] == "'":
                if i + 1 < len(s) and s[i + 1] == "'":
                    out.append("'")
                    i += 2
                    continue
                return "".join(out), i + 1
            out.append(s[i])
            i += 1
        raise ValueError("unterminated single quote")
    out = []
    while i < len(s):
        if s[i] == "\\":
            if i + 1 < len(s):
                esc = s[i + 1]
                mapping = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "/": "/"}
                out.append(mapping.get(esc, esc))
                i += 2
                continue
        if s[i] == '"':
            return "".join(out), i + 1
        out.append(s[i])
        i += 1
    raise ValueError("unterminated double quote")


def parse_flow(s: str, i: int = 0) -> tuple[Any, int]:
    i = _skip_ws_comment(s, i)
    if i >= len(s):
        return None, i
    if s[i] == "{":
        return _parse_flow_map(s, i)
    if s[i] == "[":
        return _parse_flow_seq(s, i)
    if s[i] in ("'", '"'):
        val, i = _parse_quoted(s, i)
        return val, i
    return _parse_flow_plain(s, i)


def _parse_flow_plain(s: str, i: int) -> tuple[Any, int]:
    start = i
    n = len(s)
    while i < n:
        ch = s[i]
        if ch in ",}]":
            break
        if ch in "\n\r":
            break
        if ch == "#" and (i == start or s[i - 1] in " \t"):
            break
        if ch in "{[" and i != start:
            break
        i += 1
    return parse_scalar(s[start:i]), i


def _parse_flow_map(s: str, i: int) -> tuple[dict, int]:
    assert s[i] == "{"
    i += 1
    out: dict[str, Any] = {}
    while True:
        i = _skip_ws_comment(s, i)
        if i < len(s) and s[i] == "}":
            return out, i + 1
        if i >= len(s):
            raise ValueError("unterminated flow map")
        if s[i] in ("'", '"'):
            key, i = _parse_quoted(s, i)
        else:
            ks = i
            while i < len(s) and s[i] not in "{}[],\n#":
                # In YAML flow maps, key ends at ':' followed by whitespace/delimiter (or standard key:value)
                if s[i] == ":":
                    break
                i += 1
            key = s[ks:i].strip()
        i = _skip_ws_comment(s, i)
        if i < len(s) and s[i] == ":":
            i += 1
            val, i = parse_flow(s, i)
        else:
            raise ValueError("expected ':' after key in flow map")
        if key:
            out[key] = val
        i = _skip_ws_comment(s, i)
        if i < len(s) and s[i] == ",":
            i += 1
            continue
        if i < len(s) and s[i] == "}":
            return out, i + 1
        raise ValueError("expected ',' or '}' in flow map")


def _parse_flow_seq(s: str, i: int) -> tuple[list, int]:
    assert s[i] == "["
    i += 1
    out: list[Any] = []
    while True:
        i = _skip_ws_comment(s, i)
        if i < len(s) and s[i] == "]":
            return out, i + 1
        if i >= len(s):
            raise ValueError("unterminated flow sequence")
        val, i = parse_flow(s, i)
        out.append(val)
        i = _skip_ws_comment(s, i)
        if i < len(s) and s[i] == ",":
            i += 1
            continue
        if i < len(s) and s[i] == "]":
            return out, i + 1
        raise ValueError("expected ',' or ']' in flow sequence")


def parse_yaml_value(text: str) -> Any:
    """Parse a YAML value that may be flow or a simple scalar."""
    s = text.strip()
    if not s:
        return None
    if s[0] in "{[":
        val, _ = parse_flow(s, 0)
        return val
    return parse_scalar(s)


# --- block style --------------------------------------------------------

def _split_indent(line: str) -> tuple[int, str]:
    i = 0
    while i < len(line) and line[i] in " \t":
        i += 1
    width = 0
    for ch in line[:i]:
        width += 2 if ch == "\t" else 1
    return width, line[i:]


def _split_map_key_rest(content: str) -> Optional[tuple[str, str]]:
    """Split 'key: rest' respecting quoted keys that may contain colons."""
    s = content.strip()
    if not s:
        return None
    if s[0] in ("'", '"'):
        key, idx = _parse_quoted(s, 0)
        idx = _skip_ws_comment(s, idx)
        if idx >= len(s) or s[idx] != ":":
            return None
        return key, s[idx + 1 :].strip()
    if ":" not in content:
        return None
    key, rest = content.split(":", 1)
    return key.strip(), rest.strip()


def parse_map_lines(lines: list[str]) -> dict:
    items: dict[str, Any] = {}
    i = 0
    n = len(lines)
    while i < n:
        raw = lines[i].rstrip("\n\r")
        if not raw.strip() or raw.lstrip().startswith("#"):
            i += 1
            continue
        ind, content = _split_indent(raw)
        if content.startswith("- "):
            raise ValueError("unexpected list item at mapping level")
        pair = _split_map_key_rest(content)
        if pair is None:
            raise ValueError(f"invalid YAML mapping line: {content[:40]}")
        key, rest = pair
        j = i + 1
        child: list[str] = []
        while j < n:
            if not lines[j].strip() or lines[j].lstrip().startswith("#"):
                child.append(lines[j])
                j += 1
                continue
            cind, _ = _split_indent(lines[j])
            if cind <= ind:
                break
            child.append(lines[j])
            j += 1
        child_content = [ln for ln in child if ln.strip() and not ln.lstrip().startswith("#")]
        if rest.startswith("{") or rest.startswith("["):
            blob = rest
            if child_content:
                blob = rest + "\n" + "\n".join(child)
            items[key] = parse_yaml_value(blob)
        elif rest in ("", "|", ">"):
            if not child_content:
                items[key] = "" if rest else None
            else:
                _, first = _split_indent(child_content[0])
                if first.startswith("- ") or first.startswith("-{") or first == "-":
                    items[key] = parse_list_lines(child)
                else:
                    items[key] = parse_map_lines(child)
        else:
            items[key] = parse_scalar(rest)
        i = j
    return items


def parse_list_lines(lines: list[str]) -> list:
    items: list[Any] = []
    i = 0
    n = len(lines)
    while i < n:
        raw = lines[i].rstrip("\n\r")
        if not raw.strip() or raw.lstrip().startswith("#"):
            i += 1
            continue
        ind, content = _split_indent(raw)
        if not (content.startswith("- ") or content.startswith("-{") or content == "-"):
            raise ValueError(f"invalid YAML sequence item: {content[:40]}")
        if content.startswith("-{"):
            first = content[1:]
        elif content == "-":
            first = ""
        else:
            first = content[2:]
        j = i + 1
        child: list[str] = []
        while j < n:
            if not lines[j].strip() or lines[j].lstrip().startswith("#"):
                child.append(lines[j])
                j += 1
                continue
            cind, ccontent = _split_indent(lines[j])
            if cind < ind:
                break
            if cind == ind and (ccontent.startswith("- ") or ccontent.startswith("-{") or ccontent == "-"):
                break
            if cind <= ind:
                break
            child.append(lines[j])
            j += 1
        blob = first
        if child:
            blob = (first + "\n" if first.strip() else "") + "\n".join(child)
        stripped = first.strip()
        if stripped.startswith("{") or stripped.startswith("["):
            items.append(parse_yaml_value(blob if blob.strip().startswith(("{", "[")) else first + "\n" + "\n".join(child)))
        elif stripped in ("", "|", ">") or (stripped and ":" in stripped and not stripped.startswith("{")):
            map_lines = []
            if stripped and stripped not in ("|", ">"):
                map_lines.append(" " * (ind + 2) + first)
            map_lines.extend(child)
            if map_lines:
                items.append(parse_map_lines(map_lines))
            else:
                items.append(None)
        else:
            items.append(parse_scalar(first))
        i = j
    return items


def extract_key_section(text: str, key: str) -> tuple[Optional[int], str, list[str]]:
    """Return (key_indent, rest_of_key_line, following_indented_lines)."""
    lines = text.splitlines()
    pat = re.compile(r"^(\s*)" + re.escape(key) + r"\s*:(.*)$")
    for idx, line in enumerate(lines):
        if line.lstrip().startswith("#"):
            continue
        m = pat.match(line)
        if not m:
            continue
        indent = len(m.group(1).replace("\t", "  "))
        rest = m.group(2)
        child: list[str] = []
        for later in lines[idx + 1 :]:
            if not later.strip() or later.lstrip().startswith("#"):
                if child or later.strip().startswith("#"):
                    child.append(later)
                continue
            cind, _ = _split_indent(later)
            if cind <= indent:
                break
            child.append(later)
        return indent, rest, child
    return None, "", []


def parse_section_value(rest: str, child: list[str]) -> Any:
    rest_s = rest.strip()
    if rest_s.startswith("{") or rest_s.startswith("["):
        blob = rest_s
        if child:
            blob = rest_s + "\n" + "\n".join(child)
        return parse_yaml_value(blob)
    if rest_s in ("", "|", ">"):
        content = [ln for ln in child if ln.strip() and not ln.lstrip().startswith("#")]
        if not content:
            return [] if rest_s == "" else None
        _, first = _split_indent(content[0])
        if first.startswith("- ") or first.startswith("-{") or first == "-":
            return parse_list_lines(child)
        return parse_map_lines(child)
    return parse_scalar(rest_s)


def parse_clash_document(text: str) -> dict[str, Any]:
    """Parse only the keys we need from a Clash YAML document.

    Raises ValueError if non-empty input is HTML/garbage or invalid Clash YAML.
    """
    out: dict[str, Any] = {}
    stripped = text.lstrip("\ufeff")
    meaningful = [ln for ln in stripped.splitlines() if ln.strip() and not ln.lstrip().startswith("#") and ln.strip() not in ("---", "...")]
    if not meaningful:
        return out
    first = meaningful[0]
    if first.lstrip().startswith("<"):
        raise ValueError("Invalid Clash YAML: appears to be HTML/XML rather than YAML")
    _, first_content = _split_indent(first)
    if first_content.startswith("- ") or first_content.startswith("-{") or first_content.startswith("["):
        if first_content.startswith("["):
            out["proxies"] = parse_yaml_value(stripped)
        else:
            out["proxies"] = parse_list_lines(stripped.splitlines())
        return out
    for key in ("proxies", "proxy-providers", "proxy_providers"):
        indent, rest, child = extract_key_section(stripped, key)
        if indent is None:
            continue
        out[key] = parse_section_value(rest, child)
    if not out:
        # Check if it's at least valid Clash top-level keys (like rules/proxy-groups only), else reject garbage
        has_clash_key = any(
            re.match(r"^(port|mixed-port|socks-port|mode|log-level|allow-lan|dns|rules|proxy-groups)\s*:", ln.strip())
            for ln in meaningful
        )
        if not has_clash_key:
            raise ValueError("Invalid or corrupted Clash subscription YAML (no proxies or Clash keys found)")
    return out


# --- optional system YAML engine ----------------------------------------

def _find_ruby() -> Optional[str]:
    candidates = []
    env = os.environ.get("CLASH_YAML_RUBY")
    if env:
        candidates.append(env)
    candidates.extend(
        [
            "/usr/bin/ruby",
            "/opt/homebrew/opt/ruby/bin/ruby",
            "/opt/homebrew/bin/ruby",
            "/usr/local/bin/ruby",
            shutil.which("ruby") or "",
        ]
    )
    for c in candidates:
        if c and Path(c).is_file() and os.access(c, os.X_OK):
            return c
    return None


_RUBY_HELPER = r"""
require 'yaml'
require 'json'
raw = STDIN.read
begin
  doc = YAML.safe_load(raw, permitted_classes: [Symbol, Time, Date], aliases: true)
rescue ArgumentError
  begin
    doc = YAML.safe_load(raw, [], [], true)
  rescue
    STDERR.puts 'ruby_yaml_failed'
    exit 2
  end
rescue
  STDERR.puts 'ruby_yaml_failed'
  exit 2
end
if doc.is_a?(String)
  STDERR.puts 'ruby_yaml_scalar_not_clash'
  exit 2
end
result = { 'proxies' => nil, 'proxy-providers' => nil, '_valid_doc' => (doc.is_a?(Hash) || doc.is_a?(Array) || doc.nil?) }
if doc.is_a?(Array)
  result['proxies'] = doc
elsif doc.is_a?(Hash)
  result['proxies'] = doc['proxies'] if doc.key?('proxies')
  pp = doc['proxy-providers'] || doc['proxy_providers']
  if pp.is_a?(Hash)
    slim = {}
    pp.each do |k, v|
      next unless v.is_a?(Hash)
      slim[k] = { 'type' => v['type'], 'path' => v['path'] }
    end
    result['proxy-providers'] = slim
  end
  result['_has_keys'] = !doc.empty?
end
STDOUT.write(JSON.generate(result))
"""


def load_with_pyyaml(text: str) -> Optional[dict]:
    try:
        import yaml  # type: ignore
    except Exception:
        return None
    doc = yaml.safe_load(text)
    if doc is None:
        return {}
    if isinstance(doc, str):
        raise ValueError("Invalid Clash YAML: parsed as bare string scalar")
    if isinstance(doc, list):
        return {"proxies": doc}
    if isinstance(doc, dict):
        if text.strip().lstrip().startswith("<"):
            raise ValueError("Invalid Clash YAML: HTML content")
        slim: dict[str, Any] = {}
        if "proxies" in doc:
            slim["proxies"] = doc.get("proxies")
        pp = doc.get("proxy-providers") or doc.get("proxy_providers")
        if isinstance(pp, dict):
            slim["proxy-providers"] = {
                k: {"type": (v or {}).get("type"), "path": (v or {}).get("path")}
                for k, v in pp.items()
                if isinstance(v, dict)
            }
        if not slim and not any(k in doc for k in ("port", "mixed-port", "socks-port", "mode", "dns", "rules", "proxy-groups")):
            raise ValueError("Invalid Clash subscription YAML: missing proxies/proxy-providers")
        return slim
    raise ValueError("Invalid Clash YAML root type")


def load_with_ruby(text: str) -> Optional[dict]:
    ruby = _find_ruby()
    if not ruby:
        return None
    if text.lstrip("\ufeff").lstrip().startswith("<"):
        raise ValueError("Invalid Clash YAML: HTML content")
    try:
        proc = subprocess.run(
            [ruby, "--disable-gems", "-e", _RUBY_HELPER],
            input=text.encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=20,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if proc.returncode != 0 or not proc.stdout:
        return None
    try:
        parsed = json.loads(proc.stdout.decode("utf-8"))
    except json.JSONDecodeError:
        return None
    if not parsed.get("_valid_doc"):
        raise ValueError("Invalid Clash YAML root type")
    slim: dict[str, Any] = {}
    if parsed.get("proxies") is not None:
        slim["proxies"] = parsed["proxies"]
    if parsed.get("proxy-providers") is not None:
        slim["proxy-providers"] = parsed["proxy-providers"]
    if not slim and parsed.get("_has_keys"):
        # Verify with stdlib check whether known Clash keys exist
        return parse_clash_document(text)
    return slim


def load_clash_yaml(text: str) -> dict[str, Any]:
    """Prefer a system YAML engine; raise ValueError if the YAML is malformed."""
    prefer = os.environ.get("CLASH_YAML_ENGINE", "auto")
    if prefer in ("auto", "pyyaml"):
        try:
            got = load_with_pyyaml(text)
            if got is not None:
                return got
        except ValueError:
            raise
        except Exception as exc:
            # PyYAML is installed and explicitly rejected the syntax -> raise!
            if "yaml" in sys.modules:
                raise ValueError(f"Malformed YAML: {type(exc).__name__}") from exc
    if prefer in ("auto", "ruby"):
        got = load_with_ruby(text)
        if got is not None:
            return got
    return parse_clash_document(text)


def _as_proxy_dicts(value: Any) -> list[dict]:
    if not isinstance(value, list):
        return []
    return [p for p in value if isinstance(p, dict) and p.get("name") is not None]


def _provider_paths(doc: dict) -> list[str]:
    paths: list[str] = []
    pp = doc.get("proxy-providers") or doc.get("proxy_providers") or {}
    if isinstance(pp, dict):
        for _name, meta in pp.items():
            if isinstance(meta, dict) and meta.get("path"):
                paths.append(str(meta["path"]))
    return paths


def resolve_provider_path(source: Path, rel: str) -> Optional[Path]:
    if not rel:
        return None
    raw = Path(rel).expanduser()
    candidates: list[Path] = []
    if raw.is_absolute():
        candidates.append(raw)
    else:
        parent = source.parent
        clash_dir = parent.parent
        candidates.extend(
            [
                parent / rel,
                parent / raw.name,
                parent / "providers" / raw.name,
                clash_dir / rel,
                clash_dir / "providers" / raw.name,
                clash_dir / "cache" / raw.name,
            ]
        )
    seen: set[Path] = set()
    for c in candidates:
        try:
            res = c.resolve()
        except OSError:
            res = c
        if res in seen:
            continue
        seen.add(res)
        if res.is_file():
            return res
    return None


def iter_proxies(path: Path, *, _seen: Optional[set[Path]] = None) -> list[dict]:
    path = path.expanduser()
    seen = _seen if _seen is not None else set()
    try:
        resolved = path.resolve()
    except OSError:
        resolved = path
    if resolved in seen:
        return []
    seen.add(resolved)
    if not path.is_file():
        return []
    text = path.read_text(encoding="utf-8-sig")
    doc = load_clash_yaml(text)
    out = _as_proxy_dicts(doc.get("proxies"))
    for rel in _provider_paths(doc):
        prov = resolve_provider_path(path, rel)
        if not prov:
            log("No local proxy-provider cache file found: %s (skipped; will not fetch from the network)" % Path(rel).name)
            continue
        out.extend(iter_proxies(prov, _seen=seen))
    return out


def split_info_nodes(proxies: list[dict]) -> tuple[list[dict], list[dict]]:
    normal, info = [], []
    for p in proxies:
        (info if is_info_node(p.get("name")) else normal).append(p)
    return normal, info


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--file", required=True)
    ap.add_argument("--name")
    ap.add_argument("--output")
    ap.add_argument("--list-names", action="store_true")
    args = ap.parse_args()
    path = Path(args.file)
    if not path.is_file():
        log("File not found")
        return 1
    try:
        proxies = iter_proxies(path)
    except Exception:
        log("Failed to parse the subscription.")
        return 1
    if args.list_names:
        normal, info = split_info_nodes(proxies)
        if not normal and not info:
            log("This subscription has no readable nodes. Try another subscription, or wait until it updates. Do not guess node names by hand.")
            return 2
        if normal:
            print("# Nodes")
            for p in normal:
                print(p.get("name", ""))
        if info:
            print("# Info items (traffic / expiry / website, usually do not select these)")
            for p in info:
                print(p.get("name", ""))
        log("%d node(s), %d info item(s)" % (len(normal), len(info)))
        return 0
    if not args.name or not args.output:
        log("Missing --name or --output")
        return 1
    node = next((p for p in proxies if p.get("name") == args.name), None)
    if not node:
        log("No node with that exact name in this subscription. Check the full name, including emoji, spaces, and punctuation.")
        return 1
    typ = node.get("type")
    if not typ:
        log("Found a matching entry, but it is not a copyable node (missing a type field).")
        return 1
    out = Path(args.output)
    out.write_text(json.dumps(node, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    try:
        out.chmod(0o600)
    except OSError:
        pass
    log("Copied node definition: type=%s (written to a private file, not printed)." % typ)
    return 0


if __name__ == "__main__":
    sys.exit(main())
