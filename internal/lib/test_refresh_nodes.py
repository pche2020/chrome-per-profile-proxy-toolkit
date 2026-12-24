#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import json
import stat
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import extract_node as en
import refresh_nodes as rn
import script_edit as se


def write(p: Path, text: str):
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8")


FLOW_A = """proxies:
    - { name: 'Node-A-01', type: vless, server: a.example.invalid, port: 2013, uuid: 00000000-0000-0000-0000-000000000001, reality-opts: { public-key: demo-key, short-id: abcd } }
    - { name: 'Node-B-01', type: ss, server: b.example.invalid, port: 443, cipher: aes-128-gcm, password: demo-password }
    - { name: '剩余流量：1 GB', type: vless, server: info.example.invalid, port: 1, uuid: 00000000-0000-0000-0000-00000000000a }
"""

FLOW_B = """proxies:
    - { name: 'Node-A-01-Renamed', type: vless, server: a.example.invalid, port: 2013, uuid: 00000000-0000-0000-0000-000000000001, reality-opts: { public-key: demo-key, short-id: abcd } }
    - { name: 'Node-B-01', type: ss, server: b.example.invalid, port: 443, cipher: aes-128-gcm, password: demo-password }
    - { name: 'Node-C-01', type: trojan, server: c.example.invalid, port: 443, password: demo-trojan }
    - { name: '剩余流量：2 GB', type: vless, server: info.example.invalid, port: 1, uuid: 00000000-0000-0000-0000-00000000000a }
"""

FLOW_CONFLICT = """proxies:
    - { name: 'node-a', type: vless, server: same.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000aa, client-fingerprint: chrome }
    - { name: 'node-b', type: vless, server: same.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000bb, client-fingerprint: firefox }
"""
FLOW_CONFLICT_RENAMED = """proxies:
    - { name: 'node-a-renamed', type: vless, server: same.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000aa, client-fingerprint: chrome }
    - { name: 'node-b', type: vless, server: same.example.invalid, port: 443, uuid: 00000000-0000-0000-0000-0000000000bb, client-fingerprint: firefox }
"""

PROFILES = """current: t1
items:
- uid: t1
  type: remote
  name: Test-Sub
  file: sub.yaml
"""


class RefreshNodesTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.clash = self.tmp / "clash"
        self.profiles = self.clash / "profiles"
        self.kit = self.tmp / "kit"
        self.accounts = self.kit / "accounts"
        write(self.clash / "profiles.yaml", PROFILES)
        write(self.profiles / "sub.yaml", FLOW_A)
        write(self.kit / "GUIDE.md", "# test\n")

    def test_incremental_add_remove_and_rename(self):
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        names = [n["name"] for n in cur]
        self.assertIn("Node-A-01", names)
        self.assertIn("Node-B-01", names)
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        text = snap.read_text(encoding="utf-8")
        self.assertNotIn("00000000-0000-0000-0000-000000000001", text)
        self.assertNotIn("demo-password", text)
        self.assertNotIn("uuid", text.lower())
        self.assertNotIn("password", text.lower())
        rn.assert_no_secrets(json.loads(text))

        write(self.profiles / "sub.yaml", FLOW_B)
        new = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        old = rn.load_snapshot(snap)
        diff = rn.diff_nodes(old, new)
        added_names = [n["name"] for n in diff["added"] if not n.get("info")]
        removed_names = [n["name"] for n in diff["removed"] if not n.get("info")]
        renamed = {(r["old_name"], r["new_name"]) for r in diff["renamed"]}
        self.assertEqual(added_names, ["Node-C-01"])
        self.assertEqual(removed_names, [])
        self.assertEqual(renamed, {("Node-A-01", "Node-A-01-Renamed")})
        self.assertNotIn("Node-B-01", added_names)
        self.assertNotIn("Node-B-01", removed_names)

    def test_rename_updates_meta_block_and_script(self):
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=False, write_snapshot=True)
        self.assertTrue(report["first_snapshot"])

        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        node = next(p for p in proxies if p["name"] == "Node-A-01")
        acc_id = "workprofile"
        inner = self.accounts / acc_id / "internal"
        inner.mkdir(parents=True)
        fixed = "WorkProfile-dedicated"
        listener = "chrome-dedicated-workprofile"
        proxy_js = se.parse_json_proxy_to_js(node, fixed)
        comment = "profile=WorkProfile email=work@example.com sub=Test-Sub node=Node-A-01  copied=2026-12-01"
        block = se.build_block(acc_id, fixed, listener, 17801, proxy_js, comment=comment)
        block_path = inner / "block.js"
        block_path.write_text(block, encoding="utf-8")
        block_path.chmod(0o600)
        meta = {
            "id": acc_id,
            "chrome_profile_name": "WorkProfile",
            "chrome_gmail": "work@example.com",
            "node_name": "Node-A-01",
            "subscription_name": "Test-Sub",
            "subscription_file": "sub.yaml",
            "subscription_uid": "t1",
            "fixed_proxy_name": fixed,
            "listener": listener,
            "port": 17801,
        }
        write(inner / "meta.json", json.dumps(meta, ensure_ascii=False, indent=2))
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")

        write(self.profiles / "sub.yaml", FLOW_B)
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertEqual(report["renamed"][0]["old_name"], "Node-A-01")
        self.assertEqual(report["renamed"][0]["new_name"], "Node-A-01-Renamed")
        self.assertTrue(report["applied"])
        self.assertTrue(report["script_updated"])
        new_meta = json.loads((inner / "meta.json").read_text(encoding="utf-8"))
        self.assertEqual(new_meta["node_name"], "Node-A-01-Renamed")
        mode = stat.S_IMODE(block_path.stat().st_mode)
        self.assertEqual(mode, 0o600)
        script = live.read_text(encoding="utf-8")
        self.assertIn("Node-A-01-Renamed", script)
        self.assertIn("// >>> chrome-dedicated:workprofile", script)
        self.assertIn("port: 17801", script)

    def test_fingerprint_conflict_does_not_rename(self):
        write(self.profiles / "sub.yaml", FLOW_CONFLICT)
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        write(self.profiles / "sub.yaml", FLOW_CONFLICT_RENAMED)
        new = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        diff = rn.diff_nodes(rn.load_snapshot(snap), new)
        self.assertEqual(diff["renamed"], [])
        self.assertIn("node-a", [n["name"] for n in diff["removed"]])
        self.assertIn("node-a-renamed", [n["name"] for n in diff["added"]])

    def test_snapshot_rejects_secrets(self):
        with self.assertRaises(ValueError):
            rn.assert_no_secrets({"nodes": [{"name": "x", "uuid": "00000000-0000-0000-0000-000000000001"}]})

    def test_script_only_fingerprint_rename_without_node_comment(self):
        write(self.profiles / "sub.yaml", FLOW_B)
        first = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=False, write_snapshot=True)
        self.assertTrue(first["first_snapshot"])

        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        node = next(p for p in proxies if p["name"] == "Node-A-01-Renamed")
        proxy_js = se.parse_json_proxy_to_js(node, "legacy-profile-dedicated")
        block = se.build_block(
            "legacy-profile",
            "legacy-profile-dedicated",
            "chrome-dedicated-legacy-profile",
            17805,
            proxy_js,
            comment="Migrated marker block without node field.",
        )
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")

        flow_c = FLOW_B.replace("Node-A-01-Renamed", "Node-A-01-V2")
        write(self.profiles / "sub.yaml", flow_c)
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertEqual(report["renamed"], [])
        self.assertTrue(report["applied"])
        applied = report["applied"][0]
        self.assertEqual(applied["new_name"], "Node-A-01-V2")
        script = live.read_text(encoding="utf-8")
        self.assertIn("node=Node-A-01-V2", script)
        self.assertIn("port: 17805", script)

    def test_fingerprint_rename_without_snapshot_diff_for_toolkit(self):
        write(self.profiles / "sub.yaml", FLOW_B)
        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        node = next(p for p in proxies if p["name"] == "Node-A-01-Renamed")
        acc_id = "workprofile"
        inner = self.accounts / acc_id / "internal"
        inner.mkdir(parents=True)
        fixed = "WorkProfile-dedicated"
        listener = "chrome-dedicated-workprofile"
        proxy_js = se.parse_json_proxy_to_js(node, fixed)
        comment = "profile=WorkProfile email=work@example.com sub=Test-Sub node=Node-A-01  copied=2026-12-01"
        block = se.build_block(acc_id, fixed, listener, 17801, proxy_js, comment=comment)
        block_path = inner / "block.js"
        block_path.write_text(block, encoding="utf-8")
        block_path.chmod(0o600)
        meta = {
            "id": acc_id,
            "chrome_profile_name": "WorkProfile",
            "chrome_gmail": "work@example.com",
            "node_name": "Node-A-01",
            "subscription_name": "Test-Sub",
            "subscription_file": "sub.yaml",
            "subscription_uid": "t1",
            "fixed_proxy_name": fixed,
            "listener": listener,
            "port": 17801,
        }
        write(inner / "meta.json", json.dumps(meta, ensure_ascii=False, indent=2))
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertEqual(report["renamed"], [])
        self.assertTrue(report["applied"])
        self.assertEqual(report["applied"][0]["new_name"], "Node-A-01-Renamed")

    def test_missing_when_fingerprint_gone(self):
        write(self.profiles / "sub.yaml", FLOW_B)
        rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=False, write_snapshot=True)
        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        gone = dict(next(p for p in proxies if p["name"] == "Node-B-01"))
        gone["name"] = "Node-Gone-01"
        gone["server"] = "gone.example.invalid"
        gone["port"] = 65500
        acc_id = "workprofile"
        inner = self.accounts / acc_id / "internal"
        inner.mkdir(parents=True)
        fixed = "WorkProfile-dedicated"
        listener = "chrome-dedicated-workprofile"
        proxy_js = se.parse_json_proxy_to_js(gone, fixed)
        comment = "profile=WorkProfile email=work@example.com sub=Test-Sub node=Node-Gone-01  copied=2026-12-01"
        block = se.build_block(acc_id, fixed, listener, 17801, proxy_js, comment=comment)
        (inner / "block.js").write_text(block, encoding="utf-8")
        write(
            inner / "meta.json",
            json.dumps(
                {
                    "id": acc_id,
                    "chrome_gmail": "work@example.com",
                    "node_name": "Node-Gone-01",
                    "subscription_file": "sub.yaml",
                    "fixed_proxy_name": fixed,
                    "listener": listener,
                    "port": 17801,
                },
                ensure_ascii=False,
            ),
        )
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")
        before = live.read_text(encoding="utf-8")
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertFalse(report["applied"])
        self.assertTrue(report["missing"])
        self.assertEqual(report["missing"][0]["old_name"], "Node-Gone-01")
        self.assertIn("no longer in any current subscription", report["text"])
        self.assertEqual(live.read_text(encoding="utf-8"), before)


if __name__ == "__main__":
    unittest.main()
