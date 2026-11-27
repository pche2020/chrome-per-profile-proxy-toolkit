#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Compare Clash subscription nodes incrementally and apply renames.

Never writes or prints credentials (uuid, password, tokens, keys).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime, timezone, timedelta
from pathlib import Path
from typing import Any, Optional

# Reuse subscription listing and proxy extraction
import extract_node as en
import list_sources as ls

SECRET_KEY_RE = re.compile(
    r"(uuid|password|passwd|psk|token|secret|auth|private-?key|public-?key|short-?id|peer|alter-?id)",
    re.I,
)
INFO_OK = True  # extract_node already marks info nodes


def log(msg: str) -> None:
    print(msg, file=sys.stderr)


def _shanghai_now() -> str:
    tz = timezone(timedelta(hours=8))
    return datetime.now(tz).strftime("%Y-%m-%dT%H:%M:%S%z")


def is_secret_key(key: str) -> bool:
    return bool(SECRET_KEY_RE.search(key or ""))


def public_proxy(node: dict) -> dict[str, Any]:
    out = {}
    for k, v in node.items():
        if is_secret_key(str(k)):
            continue
        if k == "name":
            continue
        if isinstance(v, dict):
            out[k] = public_proxy(v) if any(is_secret_key(x) for x in v) or True else v
            # still strip secrets in nested dicts
            out[k] = {ik: iv for ik, iv in v.items() if not is_secret_key(str(ik))}
        else:
            out[k] = v
    return out


def fingerprint(node: dict) -> str:
    typ = str(node.get("type") or "").strip().lower()
    server = str(node.get("server") or "").strip().lower()
    port = str(node.get("port") or "").strip()
    base = f"{typ}|{server}|{port}"
    # extra distinguisher when type+server+port collide: hash of remaining public fields
    extra = public_proxy(node)
    extra.pop("type", None)
    extra.pop("server", None)
    extra.pop("port", None)
    blob = json.dumps(extra, ensure_ascii=False, sort_keys=True, default=str)
    digest = hashlib.sha256(blob.encode("utf-8")).hexdigest()[:16]
    return f"{base}#{digest}"


def core_key(node: dict) -> str:
    typ = str(node.get("type") or "").strip().lower()
    server = str(node.get("server") or "").strip().lower()
    port = str(node.get("port") or "").strip()
    return f"{typ}|{server}|{port}"


def snapshot_entry(node: dict, sub: dict) -> dict:
    return {
        "name": node.get("name") or "",
        "type": node.get("type") or "",
        "server": node.get("server") or "",
        "port": node.get("port") or "",
        "fp": fingerprint(node),
        "core": core_key(node),
        "sub_uid": sub.get("uid") or "",
        "sub_name": sub.get("name") or "",
        "sub_file": sub.get("file") or "",
        "info": en.is_info_node(node.get("name")),
    }


def assert_no_secrets(obj: Any, path: str = "$") -> None:
    if isinstance(obj, dict):
        for k, v in obj.items():
            if is_secret_key(str(k)):
                raise ValueError("snapshot contains secret key: %s.%s" % (path, k))
            assert_no_secrets(v, path + "." + str(k))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            assert_no_secrets(v, "%s[%d]" % (path, i))
    elif isinstance(obj, str):
        # uuid-shaped values should not appear in snapshots
        if re.fullmatch(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", obj):
            raise ValueError("snapshot contains uuid-like value at %s" % path)


def list_remote_subs(profiles_yaml: Path) -> list[dict]:
    data = ls.parse_profiles_yaml(profiles_yaml.read_text(encoding="utf-8"))
    items = []
    for it in data.get("items") or []:
        typ = (it.get("type") or "").strip()
        if typ in ("remote", "local"):
            items.append(
                {
                    "uid": it.get("uid") or "",
                    "name": it.get("name") or "",
                    "file": it.get("file") or "",
                    "type": typ,
                }
            )
    return items


def collect_current(profiles_dir: Path, profiles_yaml: Path) -> list[dict]:
    rows: list[dict] = []
    for sub in list_remote_subs(profiles_yaml):
        fpath = profiles_dir / (sub.get("file") or "")
        if not fpath.is_file():
            log("Subscription file is missing, skipped: %s" % (sub.get("name") or sub.get("file")))
            continue
        try:
            proxies = en.iter_proxies(fpath)
        except Exception as exc:
            log("Failed to read subscription %s: %s" % (sub.get("name") or "", type(exc).__name__))
            continue
        for node in proxies:
            if not node.get("name"):
                continue
            rows.append(snapshot_entry(node, sub))
    return rows


def load_snapshot(path: Path) -> list[dict]:
    if not path.is_file():
        return []
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict):
        nodes = data.get("nodes") or []
    elif isinstance(data, list):
        nodes = data
    else:
        nodes = []
    assert_no_secrets(nodes)
    return nodes


def save_snapshot(path: Path, nodes: list[dict]) -> None:
    assert_no_secrets(nodes)
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "updated_at": _shanghai_now(),
        "nodes": nodes,
    }
    assert_no_secrets(payload)
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def index_by(nodes: list[dict], key: str) -> dict[str, list[dict]]:
    out: dict[str, list[dict]] = {}
    for n in nodes:
        k = str(n.get(key) or "")
        if not k:
            continue
        out.setdefault(k, []).append(n)
    return out


def diff_nodes(old: list[dict], new: list[dict]) -> dict[str, list[dict]]:
    """Return added, removed, renamed, unchanged. Renames require a unique fingerprint on both sides."""
    old_by_fp = index_by(old, "fp")
    new_by_fp = index_by(new, "fp")
    old_by_name = index_by(old, "name")
    new_by_name = index_by(new, "name")

    renamed: list[dict] = []
    renamed_old_names: set[str] = set()
    renamed_new_names: set[str] = set()
    renamed_fps: set[str] = set()

    old_by_core = index_by(old, "core")
    new_by_core = index_by(new, "core")
    for fp, new_rows in new_by_fp.items():
        old_rows = old_by_fp.get(fp) or []
        if len(new_rows) != 1 or len(old_rows) != 1:
            # fingerprint conflict: do not treat as rename
            continue
        core = new_rows[0].get("core") or ""
        if core and (len(new_by_core.get(core) or []) > 1 or len(old_by_core.get(core) or []) > 1):
            continue
        a, b = old_rows[0], new_rows[0]
        if a.get("info") or b.get("info"):
            continue
        if a.get("name") != b.get("name"):
            renamed.append(
                {
                    "old_name": a.get("name"),
                    "new_name": b.get("name"),
                    "fp": fp,
                    "type": b.get("type"),
                    "server": b.get("server"),
                    "port": b.get("port"),
                    "sub_name": b.get("sub_name") or a.get("sub_name"),
                    "sub_uid": b.get("sub_uid") or a.get("sub_uid"),
                    "sub_file": b.get("sub_file") or a.get("sub_file"),
                }
            )
            renamed_old_names.add(str(a.get("name")))
            renamed_new_names.add(str(b.get("name")))
            renamed_fps.add(fp)

    added = []
    for n in new:
        name = str(n.get("name") or "")
        if name in renamed_new_names:
            continue
        if name in old_by_name and n.get("fp") in old_by_fp and n.get("fp") not in renamed_fps:
            continue
        if name in old_by_name and (old_by_name[name][0].get("fp") == n.get("fp")):
            continue
        # present now, not a rename target, and not an unchanged name+fp
        unchanged = False
        for prev in old_by_name.get(name, []):
            if prev.get("fp") == n.get("fp"):
                unchanged = True
                break
        if unchanged:
            continue
        if name not in old_by_name:
            added.append(n)

    removed = []
    for n in old:
        name = str(n.get("name") or "")
        if name in renamed_old_names:
            continue
        if name in new_by_name:
            continue
        removed.append(n)

    unchanged = []
    for n in new:
        name = str(n.get("name") or "")
        if name in renamed_new_names:
            continue
        for prev in old_by_name.get(name, []):
            if prev.get("fp") == n.get("fp"):
                unchanged.append(n)
                break

    return {
        "added": added,
        "removed": removed,
        "renamed": renamed,
        "unchanged": unchanged,
        "conflicts": [
            {"fp": fp, "count_old": len(old_by_fp.get(fp, [])), "count_new": len(rows), "names": [x.get("name") for x in rows]}
            for fp, rows in new_by_fp.items()
            if len(rows) > 1 or len(old_by_fp.get(fp, [])) > 1
        ],
    }


def format_delta(diff: dict, *, show_all: bool = False, current: Optional[list[dict]] = None) -> str:
    lines = []
    added = [n for n in diff["added"] if not n.get("info")]
    added_info = [n for n in diff["added"] if n.get("info")]
    removed = [n for n in diff["removed"] if not n.get("info")]
    removed_info = [n for n in diff["removed"] if n.get("info")]
    renamed = diff["renamed"]

    if not added and not removed and not renamed and not show_all:
        if not current:
            lines.append("No previous snapshot yet. The current list will be saved; the next refresh will show only additions, removals, and renames.")
        else:
            lines.append("No nodes were added, removed, or renamed.")
        if show_all and current:
            pass
        return "\n".join(lines)

    if renamed:
        lines.append("Renamed nodes (%d):" % len(renamed))
        for r in renamed:
            sub = r.get("sub_name") or ""
            lines.append("  %s  →  %s%s" % (r.get("old_name"), r.get("new_name"), "  （%s）" % sub if sub else ""))
    if added:
        lines.append("Added nodes (%d):" % len(added))
        for n in added:
            sub = n.get("sub_name") or ""
            lines.append("  %s%s" % (n.get("name"), "  （%s）" % sub if sub else ""))
    if removed:
        lines.append("Removed nodes (%d):" % len(removed))
        for n in removed:
            sub = n.get("sub_name") or ""
            lines.append("  %s%s" % (n.get("name"), "  （%s）" % sub if sub else ""))
    if added_info or removed_info:
        lines.append("Info-item changes: %d added, %d removed (traffic / expiry / website; usually safe to ignore)" % (len(added_info), len(removed_info)))
    if not lines:
        lines.append("No nodes were added, removed, or renamed.")
    if show_all and current is not None:
        lines.append("")
        lines.append("All nodes (%d):" % len([n for n in current if not n.get("info")]))
        for n in current:
            if n.get("info"):
                continue
            lines.append("  %s  （%s）" % (n.get("name"), n.get("sub_name") or ""))
    return "\n".join(lines)


def list_toolkit_accounts(accounts_dir: Path) -> list[dict]:
    out = []
    if not accounts_dir.is_dir():
        return out
    for meta in list(accounts_dir.glob("*/internal/meta.json")) + list(accounts_dir.glob("*/内部/meta.json")) + list(accounts_dir.glob("*/meta.json")):
        try:
            d = json.loads(meta.read_text(encoding="utf-8"))
        except Exception:
            continue
        out.append(
            {
                "kind": "toolkit",
                "id": d.get("id") or meta.parent.parent.name if meta.parent.name in ("internal", "内部") else meta.parent.name,
                "meta_path": str(meta),
                "node_name": d.get("node_name") or "",
                "subscription_name": d.get("subscription_name") or "",
                "subscription_file": d.get("subscription_file") or "",
                "subscription_uid": d.get("subscription_uid") or "",
                "port": d.get("port"),
                "fixed_proxy_name": d.get("fixed_proxy_name") or "",
                "listener": d.get("listener") or "",
                "chrome_gmail": d.get("chrome_gmail") or "",
                "chrome_profile_name": d.get("chrome_profile_name") or "",
            }
        )
    return out


def find_hpcjoey_record(script_text: str, hpcjoey_dir: Optional[Path]) -> Optional[dict]:
    # Prefer a comment "node=..." inside the hpcJoey block
    rec = {
        "kind": "hpcjoey",
        "id": "hpcjoey-jp",
        "node_name": "",
        "subscription_name": "",
        "subscription_file": "",
        "port": 17841,
        "fixed_proxy_name": "hpcJoey-JP-固定",
    }
    m = re.search(r"node=([^\n]+)", script_text)
    # narrow to hpcjoey blocks if possible
    for pat in (
        r"// >>> chrome-dedicated:hpcjoey-jp[\s\S]*?// <<< chrome-dedicated:hpcjoey-jp",
        r"// >>> chrome-hpcjoey-jp[\s\S]*?// <<< chrome-hpcjoey-jp",
    ):
        block = re.search(pat, script_text)
        if block:
            bm = re.search(r"node=([^\n]+)", block.group(0))
            if bm:
                rec["node_name"] = bm.group(1).strip()
            sm = re.search(r"sub=([^\s]+)", block.group(0))
            if sm:
                rec["subscription_name"] = sm.group(1).strip()
            break
    if not rec["node_name"] and m and "hpcJoey" in script_text:
        # last resort: do not guess from a random node= of another account
        rec["node_name"] = ""
    if hpcjoey_dir:
        rec["hpcjoey_dir"] = str(hpcjoey_dir)
        for cand in (hpcjoey_dir / "internal" / "node-meta.json", hpcjoey_dir / "internal" / "meta.json", hpcjoey_dir / "内部" / "node-meta.json", hpcjoey_dir / "内部" / "meta.json"):
            if cand.is_file():
                try:
                    d = json.loads(cand.read_text(encoding="utf-8"))
                    rec["node_name"] = rec["node_name"] or d.get("node_name") or ""
                    rec["subscription_name"] = rec["subscription_name"] or d.get("subscription_name") or ""
                    rec["subscription_file"] = rec.get("subscription_file") or d.get("subscription_file") or ""
                    rec["chrome_gmail"] = rec.get("chrome_gmail") or d.get("chrome_gmail") or ""
                    rec["meta_path"] = str(cand)
                    if isinstance(d.get("public"), dict):
                        rec["public"] = d.get("public")
                except Exception:
                    pass
    attach_fingerprint(rec, script_text, hpcjoey_dir)
    if rec["node_name"] or rec.get("meta_path") or rec.get("fp"):
        return rec
    if "hpcJoey-JP-固定" in script_text or "chrome-hpcjoey-jp" in script_text or "chrome-dedicated:hpcjoey-jp" in script_text:
        return rec
    return None


def apply_meta_rename(meta_path: Path, new_name: str) -> None:
    data = json.loads(meta_path.read_text(encoding="utf-8"))
    data["node_name"] = new_name
    meta_path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def rebuild_toolkit_block(
    accounts_dir: Path,
    acc: dict,
    new_node: dict,
    full_proxy: dict,
    script_path: Path,
    lib_script_edit,
) -> None:
    """Rebuild block.js (mode 600) and upsert only that account's marker in Script.js."""
    import script_edit as se

    account_id = acc["id"]
    meta_path = Path(acc["meta_path"])
    inner = meta_path.parent if meta_path.parent.name in ("internal", "内部") else account_inner_dir(meta_path.parent)
    inner.mkdir(parents=True, exist_ok=True)
    block_path = inner / "block.js"
    fixed = acc.get("fixed_proxy_name") or ("%s-dedicated" % (acc.get("chrome_profile_name") or account_id))
    listener = acc.get("listener") or ("chrome-dedicated-%s" % account_id)
    port = int(acc["port"])
    comment = "profile=%s dir= email=%s sub=%s node=%s  refreshed=%s" % (
        acc.get("chrome_profile_name") or "",
        acc.get("chrome_gmail") or "",
        acc.get("subscription_name") or new_node.get("sub_name") or "",
        new_node.get("new_name") or new_node.get("name") or "",
        _shanghai_now()[:10],
    )
    proxy_js = se.parse_json_proxy_to_js(full_proxy, fixed)
    block = se.build_block(account_id, fixed, listener, port, proxy_js, comment=comment)
    block_path.write_text(block, encoding="utf-8")
    try:
        block_path.chmod(0o600)
    except OSError:
        pass
    text = script_path.read_text(encoding="utf-8")
    updated = se.upsert_block(text, account_id, block)
    if updated != text:
        script_path.write_text(updated, encoding="utf-8")


def rename_in_script_comment(script_text: str, account_id: str, old_name: str, new_name: str) -> tuple[str, bool]:
    """Replace node=old_name inside one account block only."""
    import script_edit as se

    begin = se._block_begin(account_id)
    end = se._block_end(account_id)
    span = se._find_block_span(script_text, begin, end) if begin in script_text else None
    if not span:
        # legacy hpcJoey
        if account_id in ("hpcjoey-jp", "hpcJoey", "hpcjoey"):
            m = re.search(r"// >>> chrome-hpcjoey-jp[\s\S]*?// <<< chrome-hpcjoey-jp", script_text)
            if m:
                span = (m.start(), m.end())
    if not span:
        return script_text, False
    chunk = script_text[span[0] : span[1]]
    if old_name and old_name in chunk:
        new_chunk = chunk.replace(old_name, new_name)
        return script_text[: span[0]] + new_chunk + script_text[span[1] :], new_chunk != chunk
    new_chunk, n = re.subn(r"(node=)[^\n]+", r"\1" + new_name, chunk, count=1)
    if n == 0:
        # Older hpcJoey blocks may lack a node= comment; add one when a fingerprint rename is applied so later refreshes can match.
        lines = chunk.splitlines(keepends=True)
        if not lines:
            return script_text, False
        first = lines[0]
        rest = lines[1:]
        if not first.endswith("\n"):
            first = first + "\n"
        new_chunk = first + "// node=%s\n" % new_name + "".join(rest)
    return script_text[: span[0]] + new_chunk + script_text[span[1] :], True



def _extract_balanced_object(text: str, start_brace: int) -> Optional[str]:
    if start_brace < 0 or start_brace >= len(text) or text[start_brace] != "{":
        return None
    depth = 0
    in_str = False
    esc = False
    quote = ""
    for i, ch in enumerate(text[start_brace:], start_brace):
        if in_str:
            if esc:
                esc = False
                continue
            if ch == "\\":
                esc = True
                continue
            if ch == quote:
                in_str = False
            continue
        if ch in ('"', "'"):
            in_str = True
            quote = ch
            continue
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return text[start_brace : i + 1]
    return None


def parse_proxy_object_from_block(block: str) -> Optional[dict]:
    """Parse the public JSON/JS object for a dedicated proxy. Returns None on failure. No secret logging."""
    if not block:
        return None
    for marker in ("proxy:", "const HPCJOEY_JP_PROXY =", "HPCJOEY_JP_PROXY ="):
        idx = block.find(marker)
        if idx < 0:
            continue
        brace = block.find("{", idx)
        raw = _extract_balanced_object(block, brace)
        if not raw:
            continue
        try:
            obj = json.loads(raw)
        except json.JSONDecodeError:
            return None
        if isinstance(obj, dict):
            return obj
    return None


def attach_fingerprint(rec: dict, script_text: str, hpcjoey_dir: Optional[Path] = None) -> dict:
    """Add fp/core from a live marker block or sidecar public fields. Never copies secret keys."""
    block = ""
    if script_text:
        for pat in (
            r"// >>> chrome-dedicated:%s[\s\S]*?// <<< chrome-dedicated:%s" % (re.escape(str(rec.get("id") or "")), re.escape(str(rec.get("id") or ""))),
            r"// >>> chrome-hpcjoey-jp[\s\S]*?// <<< chrome-hpcjoey-jp",
        ):
            if not rec.get("id") and "chrome-hpcjoey-jp" not in pat:
                continue
            m = re.search(pat, script_text)
            if m:
                block = m.group(0)
                break
    proxy = parse_proxy_object_from_block(block) if block else None
    if proxy is None and rec.get("kind") != "hpcjoey":
        # try block.js next to meta
        meta = rec.get("meta_path")
        if meta:
            bp = Path(meta).parent / "block.js"
            if bp.is_file():
                try:
                    proxy = parse_proxy_object_from_block(bp.read_text(encoding="utf-8"))
                except OSError:
                    proxy = None
    if proxy is None and hpcjoey_dir:
        for cand in (Path(hpcjoey_dir) / "internal" / "node-meta.json", Path(hpcjoey_dir) / "internal" / "meta.json", Path(hpcjoey_dir) / "内部" / "node-meta.json", Path(hpcjoey_dir) / "内部" / "meta.json"):
            if not cand.is_file():
                continue
            try:
                d = json.loads(cand.read_text(encoding="utf-8"))
            except Exception:
                continue
            pub = d.get("public")
            if isinstance(pub, dict) and pub.get("server"):
                proxy = dict(pub)
                break
    if rec.get("public") and isinstance(rec["public"], dict) and proxy is None:
        proxy = dict(rec["public"])
    if isinstance(proxy, dict) and proxy.get("server"):
        rec["fp"] = fingerprint(proxy)
        rec["core"] = core_key(proxy)
        rec["node_type"] = str(proxy.get("type") or "")
        rec["node_server"] = str(proxy.get("server") or "")
        rec["node_port"] = proxy.get("port") or ""
        # Do not overwrite the dedicated listen port (acc["port"] is 17841/17868 etc., not the node's own port)
    return rec


def enrich_accounts(accounts: list[dict], script_text: str) -> None:
    for acc in accounts:
        # public fields in meta, if any
        mp = acc.get("meta_path")
        if mp:
            try:
                d = json.loads(Path(mp).read_text(encoding="utf-8"))
                pub = d.get("public")
                if isinstance(pub, dict) and pub.get("server"):
                    acc["public"] = pub
            except Exception:
                pass
        attach_fingerprint(acc, script_text)


def fingerprint_rename_for(acc: dict, current_nodes: list[dict]) -> Optional[dict]:
    """If this account's fingerprint uniquely matches a current node with a different name, treat as rename."""
    fp = acc.get("fp") or ""
    if not fp:
        return None
    hits = [n for n in current_nodes if n.get("fp") == fp and not n.get("info")]
    if len(hits) != 1:
        return None
    core = hits[0].get("core") or ""
    if core and sum(1 for n in current_nodes if n.get("core") == core and not n.get("info")) > 1:
        return None
    new_name = hits[0].get("name") or ""
    old_name = acc.get("node_name") or ""
    if not new_name or new_name == old_name:
        return None
    n = hits[0]
    return {
        "old_name": old_name or "(name not recorded)",
        "new_name": new_name,
        "fp": fp,
        "type": n.get("type"),
        "server": n.get("server"),
        "port": n.get("port"),
        "sub_name": n.get("sub_name") or acc.get("subscription_name") or "",
        "sub_uid": n.get("sub_uid") or acc.get("subscription_uid") or "",
        "sub_file": n.get("sub_file") or acc.get("subscription_file") or "",
    }


def list_missing_configured(
    *,
    accounts_dir: Path,
    script_path: Path,
    hpcjoey_dir: Optional[Path],
    current: list[dict],
) -> list[dict]:
    """Configured accounts whose node is gone from every current subscription (not a same-fingerprint rename)."""
    current_nodes = [n for n in current if not n.get("info")]
    names = {n.get("name") for n in current_nodes}
    script_text = script_path.read_text(encoding="utf-8") if script_path.is_file() else ""
    accounts = list_toolkit_accounts(accounts_dir)
    enrich_accounts(accounts, script_text)
    hpc = find_hpcjoey_record(script_text, hpcjoey_dir) if (script_text or hpcjoey_dir) else None
    if hpc:
        accounts.append(hpc)
    missing: list[dict] = []
    for acc in accounts:
        name = acc.get("node_name") or ""
        fp = acc.get("fp") or ""
        if name and name in names:
            continue
        if fingerprint_rename_for(acc, current_nodes):
            continue
        if fp and any(n.get("fp") == fp for n in current_nodes):
            continue
        if not name and not fp:
            continue
        missing.append(
            {
                "id": acc.get("id") or "",
                "kind": acc.get("kind") or "",
                "email": acc.get("chrome_gmail") or "",
                "old_name": name or "(name not recorded)",
            }
        )
    return missing


def apply_renames(
    diff: dict,
    *,
    accounts_dir: Path,
    script_path: Path,
    profiles_dir: Path,
    hpcjoey_dir: Optional[Path],
    current: Optional[list[dict]] = None,
) -> list[dict]:
    """Update configured accounts whose selected node was uniquely renamed. Returns applied list (no secrets)."""
    applied = []
    rename_by_old = {r["old_name"]: r for r in (diff.get("renamed") or [])}

    accounts = list_toolkit_accounts(accounts_dir)
    script_text = script_path.read_text(encoding="utf-8") if script_path.is_file() else ""
    enrich_accounts(accounts, script_text)
    hpc = find_hpcjoey_record(script_text, hpcjoey_dir) if (script_text or hpcjoey_dir) else None
    if hpc:
        accounts.append(hpc)
    current_nodes = [n for n in (current or []) if not n.get("info")]

    import script_edit as se

    for acc in accounts:
        old_name = acc.get("node_name") or ""
        info = rename_by_old.get(old_name) if old_name else None
        if info is None:
            info = fingerprint_rename_for(acc, current_nodes)
        if info is None:
            continue
        new_name = info["new_name"]
        # load full proxy for toolkit rebuild
        full_proxy = None
        file_name = info.get("sub_file") or acc.get("subscription_file") or ""
        fpath = profiles_dir / file_name if file_name else None
        if fpath and fpath.is_file():
            try:
                for node in en.iter_proxies(fpath):
                    if node.get("name") == new_name and fingerprint(node) == info["fp"]:
                        full_proxy = node
                        break
            except Exception:
                full_proxy = None
        if acc.get("kind") == "toolkit" and acc.get("meta_path") and acc.get("port") and full_proxy is not None:
            apply_meta_rename(Path(acc["meta_path"]), new_name)
            rebuild_toolkit_block(accounts_dir, acc, info, full_proxy, script_path, se)
            applied.append(
                {
                    "id": acc.get("id"),
                    "kind": "toolkit",
                    "old_name": old_name,
                    "new_name": new_name,
                    "email": acc.get("chrome_gmail") or "",
                    "script_updated": True,
                }
            )
            continue
        # hpcJoey or fallback: only surgical name replace inside that block + optional sidecar meta
        if not script_path.is_file():
            continue
        text = script_path.read_text(encoding="utf-8")
        updated, changed = rename_in_script_comment(text, acc.get("id") or "hpcjoey-jp", old_name, new_name)
        if changed:
            script_path.write_text(updated, encoding="utf-8")
        if acc.get("meta_path"):
            apply_meta_rename(Path(acc["meta_path"]), new_name)
        applied.append(
            {
                "id": acc.get("id"),
                "kind": acc.get("kind") or "hpcjoey",
                "old_name": old_name,
                "new_name": new_name,
                "email": acc.get("chrome_gmail") or "",
                "script_updated": changed,
            }
        )
    return applied


def lookup_new_name(old_name: str, diff: dict) -> Optional[str]:
    for r in diff.get("renamed") or []:
        if r.get("old_name") == old_name:
            return r.get("new_name")
    return None


def _first_existing_dir(*candidates: Path) -> Path:
    for cand in candidates:
        if cand.is_dir():
            return cand
    return candidates[0]


def account_inner_dir(account_dir: Path) -> Path:
    for name in ("internal", "内部"):
        cand = account_dir / name
        if cand.is_dir():
            return cand
    return account_dir / "internal"


def default_snapshot_path(toolkit_root: Path) -> Path:
    snap_dir = _first_existing_dir(
        toolkit_root / "internal" / "node-snapshots",
        toolkit_root / "内部" / "节点快照",
    )
    if not snap_dir.exists():
        snap_dir = toolkit_root / "internal" / "node-snapshots"
    return snap_dir / "subscriptions.json"


def run(
    *,
    toolkit_root: Path,
    clash_dir: Path,
    snapshot_path: Optional[Path] = None,
    hpcjoey_dir: Optional[Path] = None,
    apply: bool = True,
    show_all: bool = False,
    write_snapshot: bool = True,
) -> dict:
    profiles_dir = clash_dir / "profiles"
    profiles_yaml = clash_dir / "profiles.yaml"
    if not profiles_yaml.is_file():
        raise FileNotFoundError("profiles.yaml not found")
    snap = snapshot_path or default_snapshot_path(toolkit_root)
    current = collect_current(profiles_dir, profiles_yaml)
    previous = load_snapshot(snap)
    first = not previous
    diff = diff_nodes(previous, current) if previous else {"added": current, "removed": [], "renamed": [], "unchanged": [], "conflicts": []}
    if first:
        # First run should not dump a full "added" list as if it were a startling incremental add.
        # Compare against the last saved snapshot and show only the delta. On the first run, explain and save.
        diff_for_display = {"added": [], "removed": [], "renamed": [], "unchanged": current, "conflicts": []}
        text = format_delta(diff_for_display, show_all=show_all, current=current if show_all else None)
        if not show_all:
            text = "No previous snapshot. Saved the current %d entries (including info items). The next refresh will show only added, removed, and renamed nodes." % len(current)
    else:
        text = format_delta(diff, show_all=show_all, current=current if show_all else None)

    applied = []
    script_updated = False
    script_path = profiles_dir / "Script.js"
    if apply:
        applied = apply_renames(
            diff,
            accounts_dir=toolkit_root / "accounts",
            script_path=script_path,
            profiles_dir=profiles_dir,
            hpcjoey_dir=hpcjoey_dir,
            current=current,
        )
        script_updated = any(a.get("script_updated") for a in applied)

    missing = list_missing_configured(
        accounts_dir=toolkit_root / "accounts",
        script_path=script_path,
        hpcjoey_dir=hpcjoey_dir,
        current=current,
    )
    if missing:
        extra = ["", "These configured nodes are no longer in any current subscription (this is not a simple rename; the toolkit will not switch you to a different server). Please choose a node again:"]
        for m in missing:
            who = m.get("email") or m.get("id")
            extra.append("  %s：%s" % (who, m.get("old_name")))
        text = (text + "\n".join(extra)) if text else "\n".join(extra[1:])

    if write_snapshot:
        save_snapshot(snap, current)

    report = {
        "first_snapshot": first,
        "added": [{"name": n.get("name"), "sub_name": n.get("sub_name")} for n in diff["added"]],
        "removed": [{"name": n.get("name"), "sub_name": n.get("sub_name")} for n in diff["removed"]],
        "renamed": [{"old_name": r.get("old_name"), "new_name": r.get("new_name"), "sub_name": r.get("sub_name")} for r in diff["renamed"]],
        "conflicts": diff["conflicts"],
        "applied": applied,
        "missing": missing,
        "script_updated": script_updated,
        "current_count": len(current),
        "text": text,
    }
    assert_no_secrets(report)
    return report


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--toolkit-root", required=True)
    ap.add_argument("--clash-dir", required=True)
    ap.add_argument("--snapshot")
    ap.add_argument("--hpcjoey-dir")
    ap.add_argument("--no-apply", action="store_true")
    ap.add_argument("--show-all", action="store_true")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--resolve-name")
    args = ap.parse_args()
    if args.resolve_name:
        toolkit_root = Path(args.toolkit_root)
        clash_dir = Path(args.clash_dir)
        profiles_dir = clash_dir / "profiles"
        profiles_yaml = clash_dir / "profiles.yaml"
        current = collect_current(profiles_dir, profiles_yaml)
        by_name = {n.get("name"): n for n in current}
        want = args.resolve_name
        if want in by_name:
            print(want)
            return 0
        snap = Path(args.snapshot) if args.snapshot else default_snapshot_path(toolkit_root)
        previous = load_snapshot(snap)
        diff = diff_nodes(previous, current)
        mapped = lookup_new_name(want, diff)
        if mapped:
            print(mapped)
            log("Node renamed: %s  →  %s" % (want, mapped))
            return 0
        log("Node not found in the current subscriptions: %s" % want)
        return 2
    try:
        report = run(
            toolkit_root=Path(args.toolkit_root),
            clash_dir=Path(args.clash_dir),
            snapshot_path=Path(args.snapshot) if args.snapshot else None,
            hpcjoey_dir=Path(args.hpcjoey_dir) if args.hpcjoey_dir else None,
            apply=not args.no_apply,
            show_all=args.show_all,
        )
    except Exception as exc:
        log("Failed to refresh nodes: %s" % exc)
        return 1
    if args.json:
        payload = dict(report)
        # text stays, no secrets
        print(json.dumps({k: v for k, v in payload.items() if k != "text"}, ensure_ascii=False, indent=2))
    print(report["text"])
    if report.get("applied"):
        print("Updated configured accounts after a rename:")
        for a in report["applied"]:
            who = a.get("email") or a.get("id")
            print("  %s：%s  →  %s" % (who, a.get("old_name"), a.get("new_name")))
        if report.get("script_updated"):
            print("Updated the matching marker block in Script.js (the file was not replaced as a whole). Click the current subscription on the Clash Verge profiles page.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
