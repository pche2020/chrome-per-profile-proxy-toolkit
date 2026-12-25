#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Comprehensive regression tests for Chrome Per-Profile Proxy Toolkit v2.0.1 hardening:
- D-1: Snapshot survival across install.sh tarball upgrade + SHA-256 verification
- D-2: Canonical profile_dir ID keying (duplicate display names & Chrome profile rename immunity)
- D-3: Cross-subscription same-name / same-fingerprint isolation
- D-4: Partial subscription read failure preserves previous valid snapshot slices
- D-5: Competing proxy extension conflict detection (exit code 3)
- E-1/E-2/E-3/N-3: Process flock mutex, unique 0700 backups without profiles.yaml URL leak, --dry-run
- E-7: YAML parser order-independence, IPv6 scalars, and corrupted HTML/YAML rejection
- N-1/N-2: Modified node classification (server_changed alert) & safe config.js JSON rewrite
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from pathlib import Path

LIB_DIR = Path(__file__).resolve().parent
REPO_ROOT = LIB_DIR.parents[1]
sys.path.insert(0, str(LIB_DIR))

import check_extension as ce
import extract_node as en
from file_lock import LockTimeoutError, ToolkitLock
import list_sources as ls
import refresh_nodes as rn


def write_text(p: Path, content: str) -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content, encoding="utf-8")


class HardeningV201Tests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.base = Path(self._tmp.name)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_d1_upgrade_preserves_snapshots_and_verifies_sha256(self) -> None:
        install_dir = self.base / "installed-toolkit"
        legacy_snap = install_dir / "internal" / "node-snapshots" / "subscriptions.json"
        snap_payload = {"updated_at": "2026-12-24T12:00:00+0800", "nodes": [{"name": "Legacy-Node", "fp": "vless|a.invalid|443#1234", "sub_uid": "s1"}]}
        write_text(legacy_snap, json.dumps(snap_payload))
        write_text(install_dir / "accounts" / "profile-1" / "internal" / "meta.json", '{"id":"profile-1","port":17801}')

        # Package current v2.0.1 tree into a tarball as GitHub codeload does
        tar_path = self.base / "release-v2.0.1.tar.gz"
        with tarfile.open(tar_path, "w:gz") as tf:
            for item in ("install.sh", "setup.sh", "README.md", "GUIDE.md", "internal"):
                src = REPO_ROOT / item
                tf.add(src, arcname=f"chrome-per-profile-proxy-toolkit-2.0.1/{item}")
        digest = hashlib.sha256(tar_path.read_bytes()).hexdigest()

        # Wrong SHA-256 must fail closed without wiping existing install
        bad = subprocess.run(
            ["bash", str(REPO_ROOT / "install.sh"), "--upgrade", "--download-only", "--tarball", str(tar_path), "--sha256", "0" * 64],
            env={**os.environ, "CHROME_PROXY_TOOLKIT_DIR": str(install_dir), "CHROME_PROXY_TEST_MODE": "1"},
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(bad.returncode, 0)
        self.assertTrue(legacy_snap.is_file())

        # Valid SHA-256 upgrades code AND migrates/preserves snapshot into state/node-snapshots/
        ok = subprocess.run(
            ["bash", str(REPO_ROOT / "install.sh"), "--upgrade", "--download-only", "--tarball", str(tar_path), "--sha256", digest],
            env={**os.environ, "CHROME_PROXY_TOOLKIT_DIR": str(install_dir), "CHROME_PROXY_TEST_MODE": "1"},
            capture_output=True,
            text=True,
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)
        migrated = install_dir / "state" / "node-snapshots" / "subscriptions.json"
        self.assertTrue(migrated.is_file())
        self.assertEqual(json.loads(migrated.read_text(encoding="utf-8"))["nodes"][0]["name"], "Legacy-Node")
        self.assertTrue((install_dir / "accounts" / "profile-1" / "internal" / "meta.json").is_file())

    def test_d2_canonical_profile_id_no_collision_or_rename_orphan(self) -> None:
        clash = self.base / "clash"
        chrome = self.base / "chrome"
        kit = self.base / "kit"
        shutil.copytree(REPO_ROOT / "internal", kit / "internal")
        shutil.copy2(REPO_ROOT / "GUIDE.md", kit / "GUIDE.md")
        write_text(clash / "profiles" / "Script.js", "function main(config, profileName) {\n  return config;\n}\n")
        write_text(
            clash / "profiles.yaml",
            "current: s1\nitems:\n- uid: s1\n  type: remote\n  name: MainSub\n  file: s1.yaml\n",
        )
        write_text(
            clash / "profiles" / "s1.yaml",
            "proxies:\n  - { name: 'US-Dedicated-1', type: vless, server: us1.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-000000000001 }\n"
            "  - { name: 'JP-Dedicated-1', type: vless, server: jp1.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-000000000002 }\n",
        )
        # Two different profiles share the EXACT SAME display name "Work"!
        local_state = chrome / "Local State"
        (chrome / "Profile 1").mkdir(parents=True)
        (chrome / "Profile 2").mkdir(parents=True)
        write_text(
            local_state,
            json.dumps({
                "profile": {
                    "info_cache": {
                        "Profile 1": {"name": "Work", "user_name": "p1@example.com"},
                        "Profile 2": {"name": "Work", "user_name": "p2@example.com"},
                    }
                }
            }),
        )
        env = {
            **os.environ,
            "TOOLKIT_ROOT": str(kit),
            "CLASH_DIR": str(clash),
            "CHROME_USER_DATA": str(chrome),
            "CHROME_LOCAL_STATE": str(local_state),
        }
        # First check --dry-run modifies zero files
        dr = subprocess.run(
            ["bash", str(kit / "internal" / "install-account.sh"), "--profile-dir", "Profile 1", "--sub", "MainSub", "--node", "US-Dedicated-1", "--test-mode", "--dry-run"],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(dr.returncode, 0, dr.stderr)
        self.assertIn("DRY-RUN PREVIEW", dr.stdout)
        self.assertFalse((kit / "accounts" / "profile-1").exists())

        # Install Profile 1 and Profile 2 (both named "Work") -> must get distinct IDs & ports!
        r1 = subprocess.run(
            ["bash", str(kit / "internal" / "install-account.sh"), "--profile-dir", "Profile 1", "--sub", "MainSub", "--node", "US-Dedicated-1", "--test-mode"],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(r1.returncode, 0, r1.stderr)
        r2 = subprocess.run(
            ["bash", str(kit / "internal" / "install-account.sh"), "--profile-dir", "Profile 2", "--sub", "MainSub", "--node", "JP-Dedicated-1", "--test-mode"],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertTrue((kit / "accounts" / "profile-1" / "internal" / "meta.json").is_file())
        self.assertTrue((kit / "accounts" / "profile-2" / "internal" / "meta.json").is_file())
        m1 = json.loads((kit / "accounts" / "profile-1" / "internal" / "meta.json").read_text(encoding="utf-8"))
        m2 = json.loads((kit / "accounts" / "profile-2" / "internal" / "meta.json").read_text(encoding="utf-8"))
        self.assertEqual(m1["port"], 17801)
        self.assertEqual(m2["port"], 17802)

        # Now user renames Profile 1 in Chrome UI from "Work" to "Renamed-US-Window"
        write_text(
            local_state,
            json.dumps({
                "profile": {
                    "info_cache": {
                        "Profile 1": {"name": "Renamed-US-Window", "user_name": "p1@example.com"},
                        "Profile 2": {"name": "Work", "user_name": "p2@example.com"},
                    }
                }
            }),
        )
        r1_upd = subprocess.run(
            ["bash", str(kit / "internal" / "install-account.sh"), "--profile-dir", "Profile 1", "--sub", "MainSub", "--node", "US-Dedicated-1", "--overwrite", "--test-mode"],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(r1_upd.returncode, 0, r1_upd.stderr)
        # Must NOT create a third account or orphan port!
        acc_dirs = sorted(p.name for p in (kit / "accounts").iterdir() if p.is_dir())
        self.assertEqual(acc_dirs, ["profile-1", "profile-2"])
        m1_after = json.loads((kit / "accounts" / "profile-1" / "internal" / "meta.json").read_text(encoding="utf-8"))
        self.assertEqual(m1_after["port"], 17801)
        self.assertEqual(m1_after["chrome_profile_name"], "Renamed-US-Window")

        # Verify backups/ contains zero profiles.yaml copies and has 0700 perms, and Clash profiles/ has zero .toolkit-bak-*
        baks = [p for p in (kit / "backups").iterdir() if p.is_dir()]
        self.assertGreaterEqual(len(baks), 2)
        for b in baks:
            self.assertEqual(stat.S_IMODE(b.stat().st_mode), 0o700)
            self.assertFalse((b / "profiles.yaml").exists())
        self.assertEqual(list((clash / "profiles").glob("*.toolkit-bak-*")), [])

    def test_d3_d4_n1_n2_cross_sub_isolation_partial_failure_and_modified_nodes(self) -> None:
        clash = self.base / "clash"
        kit = self.base / "kit"
        write_text(kit / "GUIDE.md", "# test\n")
        write_text(
            clash / "profiles.yaml",
            "current: sub_a\nitems:\n"
            "- name: Sub-A\n  uid: sub_a\n  type: remote\n  file: a.yaml\n  url: https://secret.invalid/token-a\n"
            "- name: Sub-B\n  uid: sub_b\n  type: remote\n  file: b.yaml\n  url: https://secret.invalid/token-b\n",
        )
        write_text(
            clash / "profiles" / "a.yaml",
            "proxies:\n"
            "  - { name: 'Shared-US', type: vless, server: a-us.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000a1 }\n"
            "  - { name: 'Static-Line', type: ss, server: static1.example.invalid, port: 8388, cipher: aes-128-gcm, password: p1 }\n",
        )
        write_text(
            clash / "profiles" / "b.yaml",
            "proxies:\n"
            "  - { name: 'Shared-US', type: vless, server: b-us.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000b1 }\n"
            "  - { name: 'SubB-JP', type: trojan, server: b-jp.example.invalid, port: 443, password: p2 }\n",
        )
        # Initial snapshot
        rep0 = rn.run(toolkit_root=kit, clash_dir=clash, apply=False, write_snapshot=True)
        self.assertTrue(rep0["first_snapshot"])
        self.assertEqual(rep0["current_count"], 4)

        # Bind profile-1 to Sub-A's 'Shared-US' and profile-2 to Sub-A's 'Static-Line'
        import script_edit as se
        px_a = en.iter_proxies(clash / "profiles" / "a.yaml")
        for aid, nname, port in [("profile-1", "Shared-US", 17801), ("profile-2", "Static-Line", 17802)]:
            inner = kit / "accounts" / aid / "internal"
            ext = kit / "accounts" / aid / "chrome-extension"
            inner.mkdir(parents=True)
            ext.mkdir(parents=True)
            node_obj = next(p for p in px_a if p["name"] == nname)
            blk = se.build_block(aid, f"{aid}-dedicated", f"chrome-dedicated-{aid}", port, se.parse_json_proxy_to_js(node_obj, f"{aid}-dedicated"))
            write_text(inner / "block.js", blk)
            write_text(
                inner / "meta.json",
                json.dumps({
                    "id": aid,
                    "chrome_profile_dir": "Profile 1" if aid == "profile-1" else "Profile 2",
                    "chrome_profile_name": aid,
                    "subscription_name": "Sub-A",
                    "subscription_uid": "sub_a",
                    "subscription_file": "a.yaml",
                    "node_name": nname,
                    "fixed_proxy_name": f"{aid}-dedicated",
                    "listener": f"chrome-dedicated-{aid}",
                    "port": port,
                }),
            )
            write_text(
                ext / "config.js",
                f'const ACCOUNT_CONFIG = {{\n  accountId: "{aid}",\n  endpoints: [\n    {{\n      id: "dedicated-primary",\n      label: "🔒 {nname}",\n      port: {port}\n    }}\n  ]\n}};\n',
            )
        script_live = clash / "profiles" / "Script.js"
        t = "function main(config, profileName) { return config; }\n"
        t = se.upsert_block(t, "profile-1", (kit / "accounts/profile-1/internal/block.js").read_text())
        t = se.upsert_block(t, "profile-2", (kit / "accounts/profile-2/internal/block.js").read_text())
        write_text(script_live, t)

        # Case A (D-3): Sub-B renames ITS 'Shared-US' -> 'Shared-US-From-B'; Sub-A keeps 'Shared-US' untouched!
        write_text(
            clash / "profiles" / "b.yaml",
            "proxies:\n"
            "  - { name: 'Shared-US-From-B', type: vless, server: b-us.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000b1 }\n"
            "  - { name: 'SubB-JP', type: trojan, server: b-jp.example.invalid, port: 443, password: p2 }\n",
        )
        rep_d3 = rn.run(toolkit_root=kit, clash_dir=clash, apply=True, write_snapshot=True)
        self.assertEqual(rep_d3["applied"], [])
        m_p1 = json.loads((kit / "accounts/profile-1/internal/meta.json").read_text())
        self.assertEqual(m_p1["node_name"], "Shared-US")
        self.assertIn("a-us.example.invalid", script_live.read_text())
        self.assertNotIn("b-us.example.invalid", script_live.read_text())

        # Case B (D-4 + N-1 + N-2):
        # - Sub-B becomes corrupted HTML ("<html>502 Bad Gateway</html>") -> must preserve Sub-B's 2 snapshot nodes!
        # - Sub-A renames 'Shared-US' -> 'Shared "Quote" \ US' (special quote/backslash test for config.js!)
        # - Sub-A keeps 'Static-Line' name unchanged BUT changes its server IP ('static1' -> 'drifted-ip') -> must classify as modified & endpoint_changed without silent switch!
        write_text(clash / "profiles" / "b.yaml", "<html><body>502 Bad Gateway</body></html>")
        write_text(
            clash / "profiles" / "a.yaml",
            "proxies:\n"
            "  - { name: 'Shared \"Quote\" \\\\ US', type: vless, server: a-us.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000a1 }\n"
            "  - { name: 'Static-Line', type: ss, server: drifted-ip.example.invalid, port: 8388, cipher: aes-128-gcm, password: p1 }\n",
        )
        rep_mix = rn.run(toolkit_root=kit, clash_dir=clash, apply=True, write_snapshot=True)
        self.assertEqual(len(rep_mix["failed_subscriptions"]), 1)
        self.assertEqual(rep_mix["failed_subscriptions"][0]["uid"], "sub_b")
        # Sub-B's 2 nodes + Sub-A's 2 nodes = 4 nodes still preserved in snapshot!
        saved_nodes = rn.load_snapshot(kit / "state" / "node-snapshots" / "subscriptions.json")
        self.assertEqual(len(saved_nodes), 4)
        self.assertTrue(any(n["sub_uid"] == "sub_b" and n["name"] == "SubB-JP" for n in saved_nodes))

        # Verify N-1 modified server_changed caught & NOT silently switched in Script.js
        self.assertEqual(len(rep_mix["modified"]), 1)
        self.assertTrue(rep_mix["modified"][0]["server_changed"])
        self.assertEqual(len(rep_mix["endpoint_changed"]), 1)
        self.assertEqual(rep_mix["endpoint_changed"][0]["id"], "profile-2")
        self.assertIn("static1.example.invalid", script_live.read_text())
        self.assertNotIn("drifted-ip.example.invalid", script_live.read_text())

        # Verify N-2 config.js with quotes & backslashes passes node --check!
        cfg_path = kit / "accounts/profile-1/chrome-extension/config.js"
        if shutil.which("node"):
            chk = subprocess.run(["node", "--check", str(cfg_path)], capture_output=True, text=True)
            self.assertEqual(chk.returncode, 0, chk.stderr)

    def test_e2_process_mutex_lock_contention(self) -> None:
        kit = self.base / "lock-kit"
        holder = subprocess.Popen(
            [sys.executable, "-c", f"import sys,time; sys.path.insert(0,{str(LIB_DIR)!r}); from file_lock import ToolkitLock; l=ToolkitLock({str(kit)!r}, timeout=1).acquire(); print('LOCKED', flush=True); time.sleep(1.5); l.release()"],
            stdout=subprocess.PIPE,
            text=True,
        )
        try:
            line = holder.stdout.readline().strip() if holder.stdout else ""
            self.assertEqual(line, "LOCKED")
            with self.assertRaises(LockTimeoutError):
                ToolkitLock(kit, timeout=0.25).acquire()
        finally:
            holder.wait(timeout=5)
        # Once holder exits, lock can be acquired immediately
        with ToolkitLock(kit, timeout=1.0):
            pass

    def test_e7_yaml_edge_cases_and_d5_conflict_detection(self) -> None:
        # profiles.yaml where 'name:' comes BEFORE 'uid:', single-quote '' escape, and inline # comment
        raw_profiles = (
            "items:\n"
            "- name: 'Alpha''s Sub' # inline comment\n"
            "  type: remote\n"
            "  file: alpha.yaml\n"
            "  uid: uid_alpha\n"
            "  url: https://secret.example.invalid/sub?token=123\n"
            "current: uid_alpha # active\n"
        )
        parsed = ls.parse_profiles_yaml(raw_profiles)
        self.assertEqual(parsed["current"], "uid_alpha")
        self.assertEqual(len(parsed["items"]), 1)
        self.assertEqual(parsed["items"][0]["name"], "Alpha's Sub")
        self.assertEqual(parsed["items"][0]["uid"], "uid_alpha")
        self.assertNotIn("url", parsed["items"][0])

        # Unquoted IPv6 in stdlib Clash YAML parser + corrupted YAML rejection
        old_eng = os.environ.get("CLASH_YAML_ENGINE")
        os.environ["CLASH_YAML_ENGINE"] = "stdlib"
        try:
            v6_file = self.base / "v6.yaml"
            write_text(
                v6_file,
                "proxies:\n"
                "  - { name: 'IPv6-Flow | x1', type: vless, server: 2001:db8::1, port: 443 }\n"
                "  - name: 'IPv6-Block : #1'\n"
                "    type: ss\n"
                "    server: 2001:db8:abcd::8888\n"
                "    port: 8388\n",
            )
            px = en.iter_proxies(v6_file)
            self.assertEqual(len(px), 2)
            self.assertEqual(px[0]["server"], "2001:db8::1")
            self.assertEqual(px[1]["server"], "2001:db8:abcd::8888")
            self.assertEqual(px[1]["name"], "IPv6-Block : #1")

            bad_file = self.base / "corrupt.yaml"
            write_text(bad_file, "<html>502 Bad Gateway</html>")
            with self.assertRaises(ValueError):
                en.iter_proxies(bad_file)
        finally:
            if old_eng is None:
                os.environ.pop("CLASH_YAML_ENGINE", None)
            else:
                os.environ["CLASH_YAML_ENGINE"] = old_eng

        # D-5: Competing proxy extension detection exit code 3 vs disabled competing extension exit code 0
        prof = self.base / "ProfileConflict"
        ext = self.base / "my-guard-ext"
        prof.mkdir()
        ext.mkdir()
        prefs = {
            "extensions": {
                "settings": {
                    "guard001": {"path": str(ext), "location": 4, "disable_reasons": []},
                    "webshare002": {
                        "location": 1,
                        "disable_reasons": [],
                        "active_permissions": {"api": ["proxy"]},
                        "manifest": {"name": "Webshare Proxy Extension", "permissions": ["proxy"]},
                    },
                }
            }
        }
        write_text(prof / "Secure Preferences", json.dumps(prefs))
        self.assertEqual(ce.main(["--profile-dir", str(prof), "--extension-dir", str(ext)]), 3)
        prefs["extensions"]["settings"]["webshare002"]["disable_reasons"] = [1]
        write_text(prof / "Secure Preferences", json.dumps(prefs))
        self.assertEqual(ce.main(["--profile-dir", str(prof), "--extension-dir", str(ext)]), 0)


if __name__ == "__main__":
    unittest.main()
