#!/usr/bin/env python3
"""Read-only check that a Chrome profile has loaded and enabled a given unpacked extension,
AND verify no competing proxy extension or static profile proxy policy hijacks control.

Reads only Preferences and Secure Preferences at the profile root.
Never reads Cookies, Login Data, or other credential files.
Output and exit codes never include extension IDs, uuid, password, or secrets.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple

ALLOWED_FILES = ("Preferences", "Secure Preferences")
LOCATION_UNPACKED = 4
SECRET_WORD_RE = re.compile(r"(uuid|password|passwd|token|secret|[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-)", re.I)


def normalize_path(path: str) -> str:
    if not path:
        return ""
    expanded = os.path.abspath(os.path.expanduser(path))
    try:
        expanded = os.path.realpath(expanded)
    except OSError:
        pass
    return os.path.normcase(expanded).rstrip("/\\")


def paths_match(stored: str, expected: str) -> bool:
    a = normalize_path(stored)
    b = normalize_path(expected)
    if not a or not b:
        return False
    if a == b:
        return True
    a2 = os.path.normcase(os.path.abspath(os.path.expanduser(stored))).rstrip("/\\")
    b2 = os.path.normcase(os.path.abspath(os.path.expanduser(expected))).rstrip("/\\")
    return a2 == b2


def reasons_disabled(reasons: Any) -> bool:
    if reasons in (None, 0, "0", "", [], {}, ()):
        return False
    if isinstance(reasons, (list, tuple, set)) and len(reasons) == 0:
        return False
    if isinstance(reasons, dict) and len(reasons) == 0:
        return False
    if isinstance(reasons, int) and reasons == 0:
        return False
    return True


def record_enabled(rec: Dict[str, Any]) -> bool:
    if rec.get("enabled") is False:
        return False
    if rec.get("enabled") is True and not reasons_disabled(rec.get("disable_reasons")):
        return True
    state = rec.get("state")
    if state in (0, "0", 2, "2"):
        return False
    if reasons_disabled(rec.get("disable_reasons")):
        return False
    if state in (1, "1", None, ""):
        return True
    return False


def has_proxy_permission(rec: Dict[str, Any]) -> bool:
    for key in ("active_permissions", "granted_permissions"):
        block = rec.get(key)
        if isinstance(block, dict):
            apis = block.get("api")
            if isinstance(apis, list) and "proxy" in apis:
                return True
    manifest = rec.get("manifest")
    if isinstance(manifest, dict):
        perms = manifest.get("permissions")
        if isinstance(perms, list) and "proxy" in perms:
            return True
    return False


def safe_extension_label(rec: Dict[str, Any]) -> str:
    manifest = rec.get("manifest")
    name = ""
    if isinstance(manifest, dict):
        raw_name = manifest.get("name")
        if isinstance(raw_name, str) and not raw_name.startswith("__MSG_"):
            name = raw_name.strip()
    if not name:
        p = rec.get("path")
        if isinstance(p, str) and p.strip():
            base = os.path.basename(p.rstrip("/\\"))
            parent = os.path.basename(os.path.dirname(p.rstrip("/\\")))
            cand = parent if base == "chrome-extension" and parent else base
            if not re.fullmatch(r"[a-p]{32}", cand):
                name = cand
    if not name or SECRET_WORD_RE.search(name):
        return "Another proxy extension"
    return name[:64]


def iter_settings(data: Any) -> Iterable[Dict[str, Any]]:
    if not isinstance(data, dict):
        return
    ext = data.get("extensions") or {}
    if not isinstance(ext, dict):
        return
    settings = ext.get("settings") or {}
    if not isinstance(settings, dict):
        return
    for rec in settings.values():
        if isinstance(rec, dict):
            yield rec


def load_allowed_json(path: Path) -> Optional[dict]:
    if path.name not in ALLOWED_FILES:
        raise ValueError("refusing to read %s" % path.name)
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None


def inspect_profile_extensions(
    profile_dir: Path,
    expected_ext: str,
) -> Tuple[List[Dict[str, Any]], List[str]]:
    found: List[Dict[str, Any]] = []
    competing: List[str] = []
    seen_competing: set[str] = set()

    # Deduplicate extension records across Preferences & Secure Preferences by their normalized path or object identity
    records_by_key: Dict[str, Dict[str, Any]] = {}
    idx = 0
    for name in ALLOWED_FILES:
        path = profile_dir / name
        if not path.is_file():
            continue
        data = load_allowed_json(path)
        if data is None:
            continue
        ext = (data.get("extensions") or {}).get("settings") or {}
        if not isinstance(ext, dict):
            continue
        for ext_key, rec in ext.items():
            if not isinstance(rec, dict):
                continue
            idx += 1
            dedup_k = str(ext_key) if ext_key else f"anon-{idx}"
            # Secure Preferences overrides Preferences when both exist
            records_by_key[dedup_k] = rec

    for rec in records_by_key.values():
        stored = rec.get("path") or ""
        is_target = isinstance(stored, str) and paths_match(stored, expected_ext)
        if is_target:
            found.append(rec)
            continue
        if record_enabled(rec) and has_proxy_permission(rec):
            label = safe_extension_label(rec)
            if label not in seen_competing:
                seen_competing.add(label)
                competing.append(label)

    return found, competing


def find_records(profile_dir: Path, expected_ext: str) -> List[Dict[str, Any]]:
    found, _ = inspect_profile_extensions(profile_dir, expected_ext)
    return found


def check_extension(profile_dir: str, extension_dir: str) -> Dict[str, Any]:
    result: Dict[str, Any] = {
        "loaded": False,
        "enabled": False,
        "ok": False,
        "status": "missing_profile",
        "conflicts": [],
        "message": "",
    }
    prof = Path(profile_dir) if profile_dir else Path()
    if not profile_dir or not prof.is_dir():
        result["message"] = "Cannot confirm the extension: the Chrome profile directory was not found."
        result["status"] = "missing_profile"
        return result

    readable = [name for name in ALLOWED_FILES if (prof / name).is_file()]
    if not readable:
        result["message"] = "Cannot confirm the extension: Preferences is not readable in this profile directory."
        result["status"] = "missing_prefs"
        return result

    recs, competing = inspect_profile_extensions(prof, extension_dir)
    result["conflicts"] = competing
    if not recs:
        result["status"] = "not_loaded"
        msg = "This Chrome profile has not loaded the matching unpacked extension."
        if competing:
            msg += " Note: competing proxy extension(s) currently enabled: %s." % ", ".join(competing)
        result["message"] = msg
        return result

    result["loaded"] = True
    if any(record_enabled(rec) for rec in recs):
        result["enabled"] = True
        if competing:
            result["ok"] = False
            result["status"] = "conflict"
            result["message"] = (
                "The guard extension is enabled, but competing proxy extension(s) are also enabled in this profile (%s) and may hijack proxy control. Disable other proxy extensions at chrome://extensions."
                % ", ".join(competing)
            )
            return result
        result["ok"] = True
        result["status"] = "ok"
        result["message"] = "This Chrome profile has loaded and enabled the matching unpacked extension (no competing proxy extensions detected in profile preferences)."
        return result

    result["status"] = "disabled"
    result["message"] = "The extension is loaded but currently disabled. Re-enable it at chrome://extensions in this profile."
    return result


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Read-only check that a Chrome unpacked extension is loaded, enabled, and uncontested")
    parser.add_argument("--profile-dir", required=True)
    parser.add_argument("--extension-dir", required=True)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    info = check_extension(args.profile_dir, args.extension_dir)
    if args.json:
        print(json.dumps(info, ensure_ascii=False))
    else:
        print(info["message"])
    if info["ok"]:
        return 0
    if info["status"] == "disabled":
        return 2
    if info["status"] == "conflict":
        return 3
    return 1


if __name__ == "__main__":
    sys.exit(main())
