#!/usr/bin/env python3
"""Read-only check that a Chrome profile has loaded and enabled a given unpacked extension.

Reads only Preferences and Secure Preferences at the profile root.
Never reads Cookies, Login Data, or other credential files.
Output and exit codes never include uuid, password, or extension secrets.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple

ALLOWED_FILES = ("Preferences", "Secure Preferences")
# Chrome extension location: 4 = UNPACKED
LOCATION_UNPACKED = 4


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
    # Allow a directory that does not exist yet: compare normalized path strings as a fallback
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
    # Newer Chrome may omit state; location=4 with no disable_reasons counts as enabled
    if state in (1, "1", None, ""):
        return True
    return False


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


def find_records(profile_dir: Path, expected_ext: str) -> List[Dict[str, Any]]:
    found: List[Dict[str, Any]] = []
    for name in ALLOWED_FILES:
        path = profile_dir / name
        if not path.is_file():
            continue
        data = load_allowed_json(path)
        if data is None:
            continue
        for rec in iter_settings(data):
            stored = rec.get("path") or ""
            if not isinstance(stored, str):
                continue
            loc = rec.get("location")
            if paths_match(stored, expected_ext) or (
                loc == LOCATION_UNPACKED and paths_match(stored, expected_ext)
            ):
                found.append(rec)
    return found


def check_extension(profile_dir: str, extension_dir: str) -> Dict[str, Any]:
    result = {
        "loaded": False,
        "enabled": False,
        "ok": False,
        "status": "missing_profile",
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

    recs = find_records(prof, extension_dir)
    if not recs:
        result["status"] = "not_loaded"
        result["message"] = "This Chrome profile has not loaded the matching unpacked extension."
        return result

    result["loaded"] = True
    if any(record_enabled(rec) for rec in recs):
        result["enabled"] = True
        result["ok"] = True
        result["status"] = "ok"
        result["message"] = "This Chrome profile has loaded and enabled the matching unpacked extension."
        return result

    result["status"] = "disabled"
    result["message"] = "The extension is loaded but currently disabled. Re-enable it at chrome://extensions in this profile."
    return result


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Read-only check that a Chrome unpacked extension is loaded and enabled")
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
    return 1


if __name__ == "__main__":
    sys.exit(main())
