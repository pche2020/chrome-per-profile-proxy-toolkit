#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Compare Clash subscription nodes incrementally with per-subscription isolation,
partial-failure snapshot preservation, modified-node detection, and atomic updates.

Never writes or prints credentials (uuid, password, tokens, keys, subscription URLs).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import time
from datetime import datetime, timezone, timedelta
from pathlib import Path
from typing import Any, Optional

import extract_node as en
from file_lock import ToolkitLock, atomic_write_text
import list_sources as ls

SECRET_KEY_RE = re.compile(
    r"(uuid|password|passwd|psk|token|secret|auth|private-?key|public-?key|short-?id|peer|alter-?id)",
    re.I,
)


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
            out[k] = {ik: iv for ik, iv in v.items() if not is_secret_key(str(ik))}
        else:
            out[k] = v
    return out


def fingerprint(node: dict) -> str:
    typ = str(node.get("type") or "").strip().lower()
    server = str(node.get("server") or "").strip().lower()
    port = str(node.get("port") or "").strip()
    base = f"{typ}|{server}|{port}"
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


def sub_scope_of(rec: dict) -> str:
    """Canonical subscription scope identifier to prevent cross-subscription collisions."""
    uid = str(rec.get("sub_uid") or rec.get("subscription_uid") or "").strip()
    if uid:
        return f"uid:{uid}"
    f = str(rec.get("sub_file") or rec.get("subscription_file") or "").strip()
    if f:
        return f"file:{f}"
    nm = str(rec.get("sub_name") or rec.get("subscription_name") or "").strip()
    if nm:
        return f"name:{nm}"
    return ""


def same_subscription(a: dict, b: dict) -> bool:
    """Return True if two records belong to the same subscription (or one is a legacy unscoped record)."""
    au = str(a.get("sub_uid") or a.get("subscription_uid") or "").strip()
    bu = str(b.get("sub_uid") or b.get("subscription_uid") or "").strip()
    if au and bu:
        return au == bu
    af = str(a.get("sub_file") or a.get("subscription_file") or "").strip()
    bf = str(b.get("sub_file") or b.get("subscription_file") or "").strip()
    if af and bf:
        return af == bf
    an = str(a.get("sub_name") or a.get("subscription_name") or "").strip()
    bn = str(b.get("sub_name") or b.get("subscription_name") or "").strip()
    if an and bn:
        return an == bn
    # Legacy script-only record without sub metadata
    if not (au or af or an) or not (bu or bf or bn):
        return True
    return False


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


def collect_current_with_status(
    profiles_dir: Path,
    profiles_yaml: Path,
    previous: Optional[list[dict]] = None,
) -> tuple[list[dict], list[dict]]:
    """Collect current nodes while tracking any unreadable or anomalously empty remote subscriptions."""
    rows: list[dict] = []
    failed_subs: list[dict] = []
    prev_list = previous or []

    for sub in list_remote_subs(profiles_yaml):
        fname = sub.get("file") or ""
        fpath = profiles_dir / fname if fname else Path()
        prev_for_sub = [p for p in prev_list if same_subscription(p, {"sub_uid": sub["uid"], "sub_file": fname, "sub_name": sub["name"]})]
        prev_real_count = sum(1 for p in prev_for_sub if not p.get("info"))

        if not fname or not fpath.is_file():
            reason = "missing_file"
            log("Subscription file is missing, skipped: %s" % (sub.get("name") or fname))
            failed_subs.append({**sub, "reason": reason})
            continue
        try:
            proxies = en.iter_proxies(fpath)
        except Exception as exc:
            reason = f"parse_error:{type(exc).__name__}"
            log("Failed to read subscription %s: %s" % (sub.get("name") or "", type(exc).__name__))
            failed_subs.append({**sub, "reason": reason})
            continue

        sub_rows = [snapshot_entry(node, sub) for node in proxies if node.get("name")]
        cur_real_count = sum(1 for r in sub_rows if not r.get("info"))
        if sub.get("type") == "remote" and cur_real_count == 0 and prev_real_count > 0:
            reason = "empty_remote_drop"
            log("Subscription %s returned 0 valid nodes (previously %d); preserving previous snapshot." % (sub.get("name") or fname, prev_real_count))
            failed_subs.append({**sub, "reason": reason})
            continue

        rows.extend(sub_rows)
    return rows, failed_subs


def collect_current(profiles_dir: Path, profiles_yaml: Path) -> list[dict]:
    rows, _ = collect_current_with_status(profiles_dir, profiles_yaml)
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
    try:
        path.parent.chmod(0o700)
    except OSError:
        pass
    payload = {
        "updated_at": _shanghai_now(),
        "nodes": nodes,
    }
    assert_no_secrets(payload)
    atomic_write_text(path, json.dumps(payload, ensure_ascii=False, indent=2) + "\n", mode=0o600)


def _scoped_index(nodes: list[dict], field: str, *, use_scope: bool) -> dict[tuple[str, str], list[dict]]:
    out: dict[tuple[str, str], list[dict]] = {}
    for n in nodes:
        val = str(n.get(field) or "")
        if not val:
            continue
        sc = sub_scope_of(n) if use_scope else ""
        out.setdefault((sc, val), []).append(n)
    return out


def diff_nodes(old: list[dict], new: list[dict]) -> dict[str, list[dict]]:
    """Return added, removed, renamed, modified, unchanged, conflicts — strictly scoped per subscription."""
    # Use subscription scoping unless legacy snapshot lacked all sub_* fields
    use_scope = any(sub_scope_of(x) for x in old) and any(sub_scope_of(x) for x in new)

    old_by_fp = _scoped_index(old, "fp", use_scope=use_scope)
    new_by_fp = _scoped_index(new, "fp", use_scope=use_scope)
    old_by_name = _scoped_index(old, "name", use_scope=use_scope)
    new_by_name = _scoped_index(new, "name", use_scope=use_scope)
    old_by_core = _scoped_index(old, "core", use_scope=use_scope)
    new_by_core = _scoped_index(new, "core", use_scope=use_scope)

    renamed: list[dict] = []
    renamed_old_keys: set[tuple[str, str]] = set()
    renamed_new_keys: set[tuple[str, str]] = set()

    for (sc, fp), new_rows in new_by_fp.items():
        old_rows = old_by_fp.get((sc, fp)) or []
        if len(new_rows) != 1 or len(old_rows) != 1:
            continue
        core = str(new_rows[0].get("core") or "")
        if core and (len(new_by_core.get((sc, core)) or []) > 1 or len(old_by_core.get((sc, core)) or []) > 1):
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
            renamed_old_keys.add((sc, str(a.get("name"))))
            renamed_new_keys.add((sc, str(b.get("name"))))

    modified: list[dict] = []
    modified_keys: set[tuple[str, str]] = set()
    for (sc, name), new_rows in new_by_name.items():
        if (sc, name) in renamed_new_keys:
            continue
        old_rows = old_by_name.get((sc, name)) or []
        if not old_rows:
            continue
        if any(prev.get("fp") == cur.get("fp") for prev in old_rows for cur in new_rows):
            continue
        a, b = old_rows[0], new_rows[0]
        if a.get("info") or b.get("info"):
            continue
        old_srv = str(a.get("server") or "").strip().lower()
        new_srv = str(b.get("server") or "").strip().lower()
        modified.append(
            {
                "name": name,
                "old_fp": a.get("fp") or "",
                "new_fp": b.get("fp") or "",
                "type": b.get("type") or a.get("type") or "",
                "old_server": a.get("server") or "",
                "new_server": b.get("server") or "",
                "old_port": a.get("port") or "",
                "new_port": b.get("port") or "",
                "server_changed": old_srv != new_srv,
                "sub_name": b.get("sub_name") or a.get("sub_name") or "",
                "sub_uid": b.get("sub_uid") or a.get("sub_uid") or "",
                "sub_file": b.get("sub_file") or a.get("sub_file") or "",
            }
        )
        modified_keys.add((sc, name))

    added = []
    for n in new:
        sc = sub_scope_of(n) if use_scope else ""
        name = str(n.get("name") or "")
        if (sc, name) in renamed_new_keys or (sc, name) in modified_keys:
            continue
        if (sc, name) not in old_by_name:
            added.append(n)

    removed = []
    for n in old:
        sc = sub_scope_of(n) if use_scope else ""
        name = str(n.get("name") or "")
        if (sc, name) in renamed_old_keys or (sc, name) in modified_keys:
            continue
        if (sc, name) not in new_by_name:
            removed.append(n)

    unchanged = []
    for n in new:
        sc = sub_scope_of(n) if use_scope else ""
        name = str(n.get("name") or "")
        if (sc, name) in renamed_new_keys or (sc, name) in modified_keys:
            continue
        for prev in old_by_name.get((sc, name), []):
            if prev.get("fp") == n.get("fp"):
                unchanged.append(n)
                break

    conflicts = [
        {
            "sub_scope": sc,
            "fp": fp,
            "count_old": len(old_by_fp.get((sc, fp), [])),
            "count_new": len(rows),
            "names": [x.get("name") for x in rows],
        }
        for (sc, fp), rows in new_by_fp.items()
        if len(rows) > 1 or len(old_by_fp.get((sc, fp), [])) > 1
    ]

    return {
        "added": added,
        "removed": removed,
        "renamed": renamed,
        "modified": modified,
        "unchanged": unchanged,
        "conflicts": conflicts,
    }


def format_delta(diff: dict, *, show_all: bool = False, current: Optional[list[dict]] = None) -> str:
    lines = []
    added = [n for n in diff.get("added", []) if not n.get("info")]
    added_info = [n for n in diff.get("added", []) if n.get("info")]
    removed = [n for n in diff.get("removed", []) if not n.get("info")]
    removed_info = [n for n in diff.get("removed", []) if n.get("info")]
    renamed = diff.get("renamed", [])
    modified = diff.get("modified", [])

    if not added and not removed and not renamed and not modified and not show_all:
        if not current:
            lines.append("No previous snapshot yet. The current list will be saved; the next refresh will show only additions, removals, renames, and parameter changes.")
        else:
            lines.append("No nodes were added, removed, renamed, or modified.")
        return "\n".join(lines)

    if renamed:
        lines.append("Renamed nodes (%d):" % len(renamed))
        for r in renamed:
            sub = r.get("sub_name") or ""
            lines.append("  %s  →  %s%s" % (r.get("old_name"), r.get("new_name"), "  （%s）" % sub if sub else ""))
    if modified:
        lines.append("Modified nodes (%d):" % len(modified))
        for m in modified:
            sub = m.get("sub_name") or ""
            tag = "server address changed" if m.get("server_changed") else "port/transport parameters updated"
            lines.append("  %s  [%s]%s" % (m.get("name"), tag, "  （%s）" % sub if sub else ""))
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
        lines.append("No nodes were added, removed, renamed, or modified.")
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
    seen_ids: set[str] = set()
    for meta in list(accounts_dir.glob("*/internal/meta.json")) + list(accounts_dir.glob("*/内部/meta.json")) + list(accounts_dir.glob("*/meta.json")):
        try:
            d = json.loads(meta.read_text(encoding="utf-8"))
        except Exception:
            continue
        aid = d.get("id") or (meta.parent.parent.name if meta.parent.name in ("internal", "内部") else meta.parent.name)
        if aid in seen_ids:
            continue
        seen_ids.add(aid)
        out.append(
            {
                "kind": "toolkit",
                "id": aid,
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
                "chrome_profile_dir": d.get("chrome_profile_dir") or "",
            }
        )
    return out


def find_untracked_script_records(script_text: str, known_ids: set[str]) -> list[dict]:
    """Discover any marker blocks present in Script.js that have no sidecar meta.json."""
    records = []
    for m in re.finditer(r"// >>> chrome-dedicated:([A-Za-z0-9._-]+)\s*\n([\s\S]*?)// <<< chrome-dedicated:\1", script_text):
        aid = m.group(1)
        if aid in known_ids:
            continue
        chunk = m.group(0)
        rec = {
            "kind": "script-only",
            "id": aid,
            "node_name": "",
            "subscription_name": "",
            "subscription_file": "",
            "subscription_uid": "",
            "port": None,
            "fixed_proxy_name": "",
        }
        sm = re.search(r"\bsub=([^\n]+?)(?:\s+node=|\s{2,}|\s*$)", chunk)
        if sm:
            rec["subscription_name"] = sm.group(1).strip()
        bm = re.search(r"node=([^\n]+?)(?:\s{2,}|\s+(?:copied|refreshed)=|\s*$)", chunk)
        if bm:
            rec["node_name"] = bm.group(1).strip()
        pm = re.search(r"\bport:\s*(\d+)\s*,", chunk)
        if pm:
            rec["port"] = int(pm.group(1))
        attach_fingerprint(rec, script_text)
        records.append(rec)
    return records


def apply_meta_rename(meta_path: Path, new_name: str) -> None:
    data = json.loads(meta_path.read_text(encoding="utf-8"))
    data["node_name"] = new_name
    atomic_write_text(meta_path, json.dumps(data, ensure_ascii=False, indent=2) + "\n")


def safe_update_extension_config_label(ext_cfg: Path, new_node_name: str) -> None:
    """Safely update ONLY the dedicated-primary label field in config.js via JSON literal encoding."""
    if not ext_cfg.is_file():
        return
    ctext = ext_cfg.read_text(encoding="utf-8")
    encoded_label = json.dumps(f"🔒 {new_node_name}", ensure_ascii=False)
    updated, n = re.subn(
        r'(\bid:\s*"dedicated-primary"\s*,\s*\n\s*label:\s*)("(?:[^"\\]|\\.)*"|\'(?:[^\'\\]|\\.)*\')(,)',
        lambda m: m.group(1) + encoded_label + m.group(3),
        ctext,
        count=1,
    )
    if n == 0:
        updated, n = re.subn(
            r'(\blabel:\s*)("(?:[^"\\]|\\.)*")(,)',
            lambda m: m.group(1) + encoded_label + m.group(3),
            ctext,
            count=1,
        )
    if n > 0 and updated != ctext:
        atomic_write_text(ext_cfg, updated)


def account_inner_dir(account_dir: Path) -> Path:
    for name in ("internal", "内部"):
        cand = account_dir / name
        if cand.is_dir():
            return cand
    return account_dir / "internal"


def create_refresh_backup(toolkit_root: Path, script_path: Path, touched_account_ids: list[str]) -> Optional[Path]:
    backups_root = toolkit_root / "backups"
    backups_root.mkdir(parents=True, exist_ok=True)
    try:
        backups_root.chmod(0o700)
    except OSError:
        pass
    base_stamp = time.strftime("%Y%m%d-%H%M%S") + f"-p{os.getpid()}"
    seq = 1
    while True:
        dest = backups_root / f"{base_stamp}-{seq:02d}"
        if not dest.exists():
            dest.mkdir(mode=0o700)
            break
        seq += 1
    sums = []
    if script_path.is_file():
        shutil.copy2(script_path, dest / "Script.js")
        try:
            (dest / "Script.js").chmod(0o600)
        except OSError:
            pass
        digest = hashlib.sha256((dest / "Script.js").read_bytes()).hexdigest()
        sums.append(f"{digest}  Script.js")
    for aid in touched_account_ids:
        acc_src = toolkit_root / "accounts" / aid
        if acc_src.is_dir():
            shutil.copytree(acc_src, dest / f"account-{aid}", symlinks=True)
    if sums:
        atomic_write_text(dest / "SHA256SUMS", "\n".join(sums) + "\n", mode=0o600)
    return dest


def rebuild_toolkit_block(
    accounts_dir: Path,
    acc: dict,
    new_node: dict,
    full_proxy: dict,
    script_path: Path,
) -> None:
    """Rebuild block.js (mode 600) and atomically upsert only that profile's marker in Script.js."""
    import script_edit as se

    account_id = acc["id"]
    meta_path = Path(acc["meta_path"])
    inner = meta_path.parent if meta_path.parent.name in ("internal", "内部") else account_inner_dir(meta_path.parent)
    inner.mkdir(parents=True, exist_ok=True)
    block_path = inner / "block.js"
    fixed = acc.get("fixed_proxy_name") or ("%s-dedicated" % (acc.get("chrome_profile_name") or account_id))
    listener = acc.get("listener") or ("chrome-dedicated-%s" % account_id)
    port = int(acc["port"])
    comment = "profile=%s dir=%s email=%s sub=%s node=%s  refreshed=%s" % (
        acc.get("chrome_profile_name") or "",
        acc.get("chrome_profile_dir") or "",
        acc.get("chrome_gmail") or "",
        acc.get("subscription_name") or new_node.get("sub_name") or "",
        new_node.get("new_name") or new_node.get("name") or "",
        _shanghai_now()[:10],
    )
    proxy_js = se.parse_json_proxy_to_js(full_proxy, fixed)
    block = se.build_block(account_id, fixed, listener, port, proxy_js, comment=comment)
    atomic_write_text(block_path, block, mode=0o600)
    if script_path.is_file():
        text = script_path.read_text(encoding="utf-8")
        updated = se.upsert_block(text, account_id, block)
        if updated != text:
            atomic_write_text(script_path, updated)


def rename_in_script_comment(script_text: str, account_id: str, old_name: str, new_name: str) -> tuple[str, bool]:
    """Replace node=old_name inside one profile block only."""
    import script_edit as se

    begin = se._block_begin(account_id)
    end = se._block_end(account_id)
    span = se._find_block_span(script_text, begin, end) if begin in script_text else None
    if not span:
        return script_text, False
    chunk = script_text[span[0] : span[1]]
    if old_name and f"node={old_name}" in chunk:
        new_chunk = chunk.replace(f"node={old_name}", f"node={new_name}", 1)
        return script_text[: span[0]] + new_chunk + script_text[span[1] :], new_chunk != chunk
    new_chunk, n = re.subn(r"(node=)[^\n]+", lambda m: m.group(1) + new_name, chunk, count=1)
    if n == 0:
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
    if not block:
        return None
    idx = block.find("proxy:")
    if idx < 0:
        return None
    brace = block.find("{", idx)
    raw = _extract_balanced_object(block, brace)
    if not raw:
        return None
    try:
        obj = json.loads(raw)
    except json.JSONDecodeError:
        return None
    return obj if isinstance(obj, dict) else None


def attach_fingerprint(rec: dict, script_text: str) -> dict:
    block = ""
    aid = str(rec.get("id") or "")
    if script_text and aid:
        pat = r"// >>> chrome-dedicated:%s[\s\S]*?// <<< chrome-dedicated:%s" % (re.escape(aid), re.escape(aid))
        m = re.search(pat, script_text)
        if m:
            block = m.group(0)
    proxy = parse_proxy_object_from_block(block) if block else None
    if proxy is None:
        meta = rec.get("meta_path")
        if meta:
            bp = Path(meta).parent / "block.js"
            if bp.is_file():
                try:
                    proxy = parse_proxy_object_from_block(bp.read_text(encoding="utf-8"))
                except OSError:
                    proxy = None
    if rec.get("public") and isinstance(rec["public"], dict) and proxy is None:
        proxy = dict(rec["public"])
    if isinstance(proxy, dict) and proxy.get("server"):
        rec["fp"] = fingerprint(proxy)
        rec["core"] = core_key(proxy)
        rec["node_type"] = str(proxy.get("type") or "")
        rec["node_server"] = str(proxy.get("server") or "")
        rec["node_port"] = proxy.get("port") or ""
    return rec


def enrich_accounts(accounts: list[dict], script_text: str) -> None:
    for acc in accounts:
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
    """If this profile's fingerprint uniquely matches a current node IN THE SAME SUBSCRIPTION, treat as rename."""
    fp = acc.get("fp") or ""
    if not fp:
        return None
    scoped_nodes = [n for n in current_nodes if not n.get("info") and same_subscription(acc, n)]
    hits = [n for n in scoped_nodes if n.get("fp") == fp]
    if len(hits) != 1:
        return None
    core = hits[0].get("core") or ""
    if core and sum(1 for n in scoped_nodes if n.get("core") == core) > 1:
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


def list_missing_and_endpoint_changed(
    *,
    accounts_dir: Path,
    script_path: Path,
    current: list[dict],
    failed_subs: Optional[list[dict]] = None,
) -> tuple[list[dict], list[dict]]:
    """Return (missing_accounts, endpoint_changed_accounts) scoped per subscription, skipping failed_subs."""
    current_nodes = [n for n in current if not n.get("info")]
    failed_list = failed_subs or []
    script_text = script_path.read_text(encoding="utf-8") if script_path.is_file() else ""
    accounts = list_toolkit_accounts(accounts_dir)
    enrich_accounts(accounts, script_text)
    known = {a.get("id") for a in accounts if a.get("id")}
    accounts.extend(find_untracked_script_records(script_text, known))

    missing: list[dict] = []
    endpoint_changed: list[dict] = []
    for acc in accounts:
        if any(same_subscription(acc, {"sub_uid": fs.get("uid"), "sub_file": fs.get("file"), "sub_name": fs.get("name")}) and sub_scope_of(acc) for fs in failed_list):
            continue
        scoped_nodes = [n for n in current_nodes if same_subscription(acc, n)]
        name = acc.get("node_name") or ""
        fp = acc.get("fp") or ""
        by_name = [n for n in scoped_nodes if n.get("name") == name] if name else []
        if by_name:
            if fp and all(n.get("fp") != fp for n in by_name):
                acc_srv = str(acc.get("node_server") or "").strip().lower()
                new_srv = str(by_name[0].get("server") or "").strip().lower()
                if acc_srv and new_srv and acc_srv != new_srv:
                    endpoint_changed.append(
                        {
                            "id": acc.get("id") or "",
                            "email": acc.get("chrome_gmail") or "",
                            "node_name": name,
                            "sub_name": acc.get("subscription_name") or by_name[0].get("sub_name") or "",
                        }
                    )
            continue
        if fingerprint_rename_for(acc, current_nodes):
            continue
        if fp and any(n.get("fp") == fp for n in scoped_nodes):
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
    return missing, endpoint_changed


def list_missing_configured(
    *,
    accounts_dir: Path,
    script_path: Path,
    current: list[dict],
) -> list[dict]:
    missing, _ = list_missing_and_endpoint_changed(
        accounts_dir=accounts_dir,
        script_path=script_path,
        current=current,
    )
    return missing


def apply_renames(
    diff: dict,
    *,
    accounts_dir: Path,
    script_path: Path,
    profiles_dir: Path,
    current: Optional[list[dict]] = None,
    dry_run: bool = False,
    toolkit_root: Optional[Path] = None,
) -> list[dict]:
    """Update configured profiles whose selected node was uniquely renamed WITHIN ITS OWN SUBSCRIPTION."""
    applied = []
    renames = diff.get("renamed") or []
    modified_list = diff.get("modified") or []

    accounts = list_toolkit_accounts(accounts_dir)
    script_text = script_path.read_text(encoding="utf-8") if script_path.is_file() else ""
    enrich_accounts(accounts, script_text)
    known = {a.get("id") for a in accounts if a.get("id")}
    accounts.extend(find_untracked_script_records(script_text, known))
    current_nodes = [n for n in (current or []) if not n.get("info")]

    planned: list[tuple[dict, dict, Optional[dict], str]] = []
    for acc in accounts:
        old_name = acc.get("node_name") or ""
        info = None
        if old_name:
            scoped_matches = [r for r in renames if r.get("old_name") == old_name and same_subscription(acc, r)]
            if len(scoped_matches) == 1:
                info = scoped_matches[0]
        if info is None:
            info = fingerprint_rename_for(acc, current_nodes)
        action_kind = "rename"
        if info is None and old_name and acc.get("fp"):
            # Same-server transport/port update under exact same node name & subscription
            mod_hits = [
                m for m in modified_list
                if m.get("name") == old_name
                and not m.get("server_changed")
                and m.get("old_fp") == acc.get("fp")
                and same_subscription(acc, m)
            ]
            if len(mod_hits) == 1:
                m = mod_hits[0]
                info = {
                    "old_name": old_name,
                    "new_name": old_name,
                    "fp": m["new_fp"],
                    "sub_name": m.get("sub_name"),
                    "sub_uid": m.get("sub_uid"),
                    "sub_file": m.get("sub_file"),
                }
                action_kind = "same_server_param_sync"
        if info is None:
            continue

        new_name = info["new_name"]
        full_proxy = None
        # Strictly prefer the account's own bound subscription file when present
        file_name = acc.get("subscription_file") or info.get("sub_file") or ""
        fpath = profiles_dir / file_name if file_name else None
        if fpath and fpath.is_file():
            try:
                for node in en.iter_proxies(fpath):
                    if node.get("name") == new_name and fingerprint(node) == info["fp"]:
                        full_proxy = node
                        break
            except Exception:
                full_proxy = None
        planned.append((acc, info, full_proxy, action_kind))

    if planned and not dry_run and toolkit_root is not None:
        create_refresh_backup(
            toolkit_root,
            script_path,
            [str(a.get("id")) for a, _, _, _ in planned if a.get("id")],
        )

    for acc, info, full_proxy, action_kind in planned:
        old_name = acc.get("node_name") or info.get("old_name") or ""
        new_name = info["new_name"]
        if dry_run:
            applied.append(
                {
                    "id": acc.get("id"),
                    "kind": acc.get("kind") or "toolkit",
                    "action": action_kind,
                    "old_name": old_name,
                    "new_name": new_name,
                    "email": acc.get("chrome_gmail") or "",
                    "script_updated": False,
                    "dry_run": True,
                }
            )
            continue

        if acc.get("kind") == "toolkit" and acc.get("meta_path") and acc.get("port") and full_proxy is not None:
            if new_name != old_name:
                apply_meta_rename(Path(acc["meta_path"]), new_name)
            rebuild_toolkit_block(accounts_dir, acc, info, full_proxy, script_path)
            ext_cfg = Path(acc["meta_path"]).parent.parent / "chrome-extension" / "config.js"
            if ext_cfg.is_file() and new_name != old_name:
                safe_update_extension_config_label(ext_cfg, new_name)
            applied.append(
                {
                    "id": acc.get("id"),
                    "kind": "toolkit",
                    "action": action_kind,
                    "old_name": old_name,
                    "new_name": new_name,
                    "email": acc.get("chrome_gmail") or "",
                    "script_updated": True,
                }
            )
            continue

        if not script_path.is_file():
            continue
        text = script_path.read_text(encoding="utf-8")
        updated, changed = rename_in_script_comment(text, acc.get("id") or "profile", old_name, new_name)
        if changed:
            atomic_write_text(script_path, updated)
        if acc.get("meta_path") and new_name != old_name:
            apply_meta_rename(Path(acc["meta_path"]), new_name)
        applied.append(
            {
                "id": acc.get("id"),
                "kind": acc.get("kind") or "script-only",
                "action": action_kind,
                "old_name": old_name,
                "new_name": new_name,
                "email": acc.get("chrome_gmail") or "",
                "script_updated": changed,
            }
        )
    return applied


def lookup_new_name(old_name: str, diff: dict, subscription: str = "") -> Optional[str]:
    matches = []
    for r in diff.get("renamed") or []:
        if r.get("old_name") != old_name:
            continue
        if subscription and subscription not in (r.get("sub_uid"), r.get("sub_name"), r.get("sub_file")):
            continue
        matches.append(r.get("new_name"))
    return matches[0] if len(matches) == 1 else None


def default_snapshot_path(toolkit_root: Path) -> Path:
    """Canonical path is <toolkit_root>/state/node-snapshots/subscriptions.json (survives upgrades).

    If a legacy internal/node-snapshots/subscriptions.json also exists and was modified more recently,
    read the fresher snapshot so legacy callers/tests remain 100% compatible.
    """
    canonical = toolkit_root / "state" / "node-snapshots" / "subscriptions.json"
    candidates = [
        p
        for p in (
            canonical,
            toolkit_root / "internal" / "node-snapshots" / "subscriptions.json",
            toolkit_root / "内部" / "节点快照" / "subscriptions.json",
        )
        if p.is_file()
    ]
    if not candidates:
        return canonical
    return max(candidates, key=lambda p: p.stat().st_mtime_ns)


def canonical_write_snapshot_path(toolkit_root: Path, custom_snapshot: Optional[Path]) -> Path:
    if custom_snapshot is not None:
        return custom_snapshot
    return toolkit_root / "state" / "node-snapshots" / "subscriptions.json"


def run(
    *,
    toolkit_root: Path,
    clash_dir: Path,
    snapshot_path: Optional[Path] = None,
    apply: bool = True,
    show_all: bool = False,
    write_snapshot: bool = True,
    dry_run: bool = False,
) -> dict:
    profiles_dir = clash_dir / "profiles"
    profiles_yaml = clash_dir / "profiles.yaml"
    if not profiles_yaml.is_file():
        raise FileNotFoundError("profiles.yaml not found")

    if dry_run:
        apply = False
        write_snapshot = False

    with ToolkitLock(toolkit_root):
        read_snap = snapshot_path or default_snapshot_path(toolkit_root)
        write_snap = canonical_write_snapshot_path(toolkit_root, snapshot_path)
        previous = load_snapshot(read_snap)
        current_ok, failed_subs = collect_current_with_status(profiles_dir, profiles_yaml, previous=previous)

        # Separate previous entries belonging to failed subscriptions so they are preserved untouched
        preserved_prev: list[dict] = []
        comparable_prev: list[dict] = []
        for prev_entry in previous:
            is_failed_sub = any(
                same_subscription(prev_entry, {"sub_uid": fs.get("uid"), "sub_file": fs.get("file"), "sub_name": fs.get("name")})
                for fs in failed_subs
            )
            if is_failed_sub:
                preserved_prev.append(prev_entry)
            else:
                comparable_prev.append(prev_entry)

        first = not previous
        diff = (
            diff_nodes(comparable_prev, current_ok)
            if previous
            else {"added": current_ok, "removed": [], "renamed": [], "modified": [], "unchanged": [], "conflicts": []}
        )
        if first:
            diff_for_display = {"added": [], "removed": [], "renamed": [], "modified": [], "unchanged": current_ok, "conflicts": []}
            text = format_delta(diff_for_display, show_all=show_all, current=current_ok if show_all else None)
            if not show_all:
                text = "No previous snapshot. Saved the current %d entries (including info items). The next refresh will show only added, removed, renamed, and modified nodes." % len(current_ok)
        else:
            text = format_delta(diff, show_all=show_all, current=current_ok if show_all else None)

        if failed_subs:
            warn_lines = ["", "⚠️ Skipped unreadable subscriptions (preserved their previous valid snapshot entries):"]
            for fs in failed_subs:
                warn_lines.append("  %s (%s)" % (fs.get("name") or fs.get("file") or fs.get("uid"), fs.get("reason")))
            text = (text + "\n".join(warn_lines)) if text else "\n".join(warn_lines[1:])

        applied = []
        script_updated = False
        script_path = profiles_dir / "Script.js"
        merged_current = current_ok + preserved_prev
        if apply or dry_run:
            applied = apply_renames(
                diff,
                accounts_dir=toolkit_root / "accounts",
                script_path=script_path,
                profiles_dir=profiles_dir,
                current=merged_current,
                dry_run=dry_run,
                toolkit_root=toolkit_root,
            )
            script_updated = any(a.get("script_updated") for a in applied)

        missing, endpoint_changed = list_missing_and_endpoint_changed(
            accounts_dir=toolkit_root / "accounts",
            script_path=script_path,
            current=merged_current,
            failed_subs=failed_subs,
        )
        if endpoint_changed:
            ep_lines = ["", "⚠️ Configured nodes kept the same name but changed server address (not auto-switched to avoid silent IP drift; re-run setup to confirm):"]
            for ec in endpoint_changed:
                who = ec.get("email") or ec.get("id")
                ep_lines.append("  %s：%s" % (who, ec.get("node_name")))
            text = (text + "\n".join(ep_lines)) if text else "\n".join(ep_lines[1:])

        if missing:
            extra = ["", "These configured nodes are no longer in any current subscription (or bound subscription; the toolkit will not switch you to a different server). Please choose a node again:"]
            for m in missing:
                who = m.get("email") or m.get("id")
                extra.append("  %s：%s" % (who, m.get("old_name")))
            text = (text + "\n".join(extra)) if text else "\n".join(extra[1:])

        if write_snapshot and (merged_current or not failed_subs):
            save_snapshot(write_snap, merged_current)

        report = {
            "first_snapshot": first,
            "dry_run": dry_run,
            "added": [{"name": n.get("name"), "sub_name": n.get("sub_name")} for n in diff["added"]],
            "removed": [{"name": n.get("name"), "sub_name": n.get("sub_name")} for n in diff["removed"]],
            "renamed": [{"old_name": r.get("old_name"), "new_name": r.get("new_name"), "sub_name": r.get("sub_name")} for r in diff["renamed"]],
            "modified": [
                {
                    "name": m.get("name"),
                    "sub_name": m.get("sub_name"),
                    "server_changed": bool(m.get("server_changed")),
                }
                for m in diff.get("modified", [])
            ],
            "failed_subscriptions": [
                {"uid": fs.get("uid"), "name": fs.get("name"), "reason": fs.get("reason")}
                for fs in failed_subs
            ],
            "endpoint_changed": endpoint_changed,
            "conflicts": diff["conflicts"],
            "applied": applied,
            "missing": missing,
            "script_updated": script_updated,
            "current_count": len(merged_current),
            "text": text,
        }
        assert_no_secrets(report)
        return report


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--toolkit-root", required=True)
    ap.add_argument("--clash-dir", required=True)
    ap.add_argument("--snapshot")
    ap.add_argument("--no-apply", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--show-all", action="store_true")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--resolve-name")
    ap.add_argument("--subscription", default="")
    args = ap.parse_args()
    if args.resolve_name:
        toolkit_root = Path(args.toolkit_root)
        clash_dir = Path(args.clash_dir)
        profiles_dir = clash_dir / "profiles"
        profiles_yaml = clash_dir / "profiles.yaml"
        current = collect_current(profiles_dir, profiles_yaml)
        want = args.resolve_name
        sub_filter = args.subscription.strip()
        candidates = [
            n for n in current
            if not sub_filter or sub_filter in (n.get("sub_uid"), n.get("sub_name"), n.get("sub_file"))
        ]
        if any(n.get("name") == want for n in candidates):
            print(want)
            return 0
        snap = Path(args.snapshot) if args.snapshot else default_snapshot_path(toolkit_root)
        previous = load_snapshot(snap)
        diff = diff_nodes(previous, current)
        mapped = lookup_new_name(want, diff, subscription=sub_filter)
        if mapped:
            print(mapped)
            log("Node renamed: %s  →  %s" % (want, mapped))
            return 0
        log("Node not found in the target subscription: %s" % want)
        return 2
    try:
        report = run(
            toolkit_root=Path(args.toolkit_root),
            clash_dir=Path(args.clash_dir),
            snapshot_path=Path(args.snapshot) if args.snapshot else None,
            apply=not (args.no_apply or args.dry_run),
            show_all=args.show_all,
            dry_run=args.dry_run,
        )
    except Exception as exc:
        log("Failed to refresh nodes: %s" % exc)
        return 1
    if args.json:
        payload = dict(report)
        print(json.dumps({k: v for k, v in payload.items() if k != "text"}, ensure_ascii=False, indent=2))
    print(report["text"])
    if report.get("applied"):
        hdr = "Planned profile updates (dry-run):" if args.dry_run else "Updated configured profiles:"
        print(hdr)
        for a in report["applied"]:
            who = a.get("email") or a.get("id")
            if a.get("old_name") == a.get("new_name"):
                print("  %s：%s (synced updated transport parameters)" % (who, a.get("new_name")))
            else:
                print("  %s：%s  →  %s" % (who, a.get("old_name"), a.get("new_name")))
        if report.get("script_updated"):
            print("Updated the matching marker block in Script.js (the file was not replaced as a whole). Click the current subscription on the Clash Verge profiles page.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
