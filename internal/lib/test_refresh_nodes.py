#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import json
import os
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
    - { name: '🇯🇵日本-01', type: vless, server: jp.example.invalid, port: 2013, uuid: 00000000-0000-0000-0000-000000000001, reality-opts: { public-key: demo-key, short-id: abcd } }
    - { name: '🇺🇸美国-01', type: ss, server: us.example.invalid, port: 443, cipher: aes-128-gcm, password: demo-password }
    - { name: '剩余流量：1 GB', type: vless, server: info.example.invalid, port: 1, uuid: 00000000-0000-0000-0000-00000000000a }
"""

FLOW_B = """proxies:
    - { name: '🇯🇵日本-01-新', type: vless, server: jp.example.invalid, port: 2013, uuid: 00000000-0000-0000-0000-000000000001, reality-opts: { public-key: demo-key, short-id: abcd } }
    - { name: '🇺🇸美国-01', type: ss, server: us.example.invalid, port: 443, cipher: aes-128-gcm, password: demo-password }
    - { name: '🇸🇬新加坡-01', type: trojan, server: sg.example.invalid, port: 443, password: demo-trojan }
    - { name: '剩余流量：2 GB', type: vless, server: info.example.invalid, port: 1, uuid: 00000000-0000-0000-0000-00000000000a }
"""

# two nodes share type+server+port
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
  name: 测试订阅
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
        self.assertIn("🇯🇵日本-01", names)
        self.assertIn("🇺🇸美国-01", names)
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
        self.assertEqual(added_names, ["🇸🇬新加坡-01"])
        self.assertEqual(removed_names, [])
        self.assertEqual(renamed, {("🇯🇵日本-01", "🇯🇵日本-01-新")})
        # US-01 unchanged, not in added/removed
        self.assertNotIn("🇺🇸美国-01", added_names)
        self.assertNotIn("🇺🇸美国-01", removed_names)

    def test_rename_updates_meta_block_and_script(self):
        # first snapshot
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=False, write_snapshot=True)
        self.assertTrue(report["first_snapshot"])

        # build an installed account on 🇯🇵日本-01
        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        node = next(p for p in proxies if p["name"] == "🇯🇵日本-01")
        acc_id = "demouser"
        inner = self.accounts / acc_id / "internal"
        inner.mkdir(parents=True)
        fixed = "demoUser-dedicated"
        listener = "chrome-dedicated-demouser"
        proxy_js = se.parse_json_proxy_to_js(node, fixed)
        comment = "profile=demoUser email=demo@gmail.com sub=测试订阅 node=🇯🇵日本-01  copied=2026-11-26"
        block = se.build_block(acc_id, fixed, listener, 17850, proxy_js, comment=comment)
        block_path = inner / "block.js"
        block_path.write_text(block, encoding="utf-8")
        block_path.chmod(0o600)
        meta = {
            "id": acc_id,
            "chrome_profile_name": "demoUser",
            "chrome_gmail": "demo@gmail.com",
            "node_name": "🇯🇵日本-01",
            "subscription_name": "测试订阅",
            "subscription_file": "sub.yaml",
            "subscription_uid": "t1",
            "fixed_proxy_name": fixed,
            "listener": listener,
            "port": 17850,
        }
        write(inner / "meta.json", json.dumps(meta, ensure_ascii=False, indent=2))
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")

        write(self.profiles / "sub.yaml", FLOW_B)
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertEqual(report["renamed"][0]["old_name"], "🇯🇵日本-01")
        self.assertEqual(report["renamed"][0]["new_name"], "🇯🇵日本-01-新")
        self.assertTrue(report["applied"])
        self.assertTrue(report["script_updated"])
        new_meta = json.loads((inner / "meta.json").read_text(encoding="utf-8"))
        self.assertEqual(new_meta["node_name"], "🇯🇵日本-01-新")
        # block.js still mode 600 and contains new name, not secrets leaked into snapshot
        mode = stat.S_IMODE(block_path.stat().st_mode)
        self.assertEqual(mode, 0o600)
        block_text = block_path.read_text(encoding="utf-8")
        self.assertIn("🇯🇵日本-01-新", block_text)
        self.assertNotIn("🇯🇵日本-01\n", block_text.replace("🇯🇵日本-01-新", ""))
        script = live.read_text(encoding="utf-8")
        self.assertIn("🇯🇵日本-01-新", script)
        self.assertIn("// >>> chrome-dedicated:demouser", script)
        self.assertIn("function main(", script)
        # port unchanged
        self.assertIn("port: 17850", script)
        self.assertIn("demoUser-dedicated", script)

    def test_fingerprint_conflict_does_not_rename(self):
        write(self.profiles / "sub.yaml", FLOW_CONFLICT)
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        write(self.profiles / "sub.yaml", FLOW_CONFLICT_RENAMED)
        new = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        diff = rn.diff_nodes(rn.load_snapshot(snap), new)
        self.assertEqual(diff["renamed"], [])
        # node-a disappeared, node-a-renamed added — without auto-rename
        self.assertIn("node-a", [n["name"] for n in diff["removed"]])
        self.assertIn("node-a-renamed", [n["name"] for n in diff["added"]])

    def test_snapshot_rejects_secrets(self):
        with self.assertRaises(ValueError):
            rn.assert_no_secrets({"nodes": [{"name": "x", "uuid": "00000000-0000-0000-0000-000000000001"}]})



    def test_hpcjoey_fingerprint_rename_without_node_comment(self):
        """No snapshot rename and no node= comment: still match hpcJoey by type+server+port hash."""
        # Snapshot already has the NEW name, so diff.renamed is empty.
        write(self.profiles / "sub.yaml", FLOW_B)
        first = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=False, write_snapshot=True)
        self.assertTrue(first["first_snapshot"])

        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        node = next(p for p in proxies if p["name"] == "🇯🇵日本-01-新")
        # Build a live hpcJoey block WITHOUT node= in the comment (old migrated style).
        proxy_js = se.parse_json_proxy_to_js(node, "hpcJoey-JP-固定")
        block = se.build_block(
            "hpcjoey-jp",
            "hpcJoey-JP-固定",
            "chrome-hpcjoey-jp",
            17841,
            proxy_js,
            comment="Migrated by the toolkit from the legacy chrome-hpcjoey-jp block; the node and port are unchanged.",
        )
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")
        self.assertNotIn("node=", live.read_text(encoding="utf-8"))

        hpc_dir = self.tmp / "hpcJoey"
        (hpc_dir / "internal").mkdir(parents=True)

        # Rename in subscription only; snapshot already equals current until we change it...
        # Wait: snapshot is FLOW_B (日本-01-新). Account has same fp, but no stored node_name.
        # fingerprint_rename_for requires new_name != old_name. If old_name is empty, it should still update.
        FLOW_C = FLOW_B.replace("🇯🇵日本-01-新", "🇯🇵日本-01-再改")
        write(self.profiles / "sub.yaml", FLOW_C)
        # If we also update snapshot first to FLOW_B, run will see renamed 日本-01-新 → 日本-01-再改
        # To prove fingerprint path without snapshot rename, write snapshot as FLOW_C (already new)
        # while live/meta still don't know the new name.
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        report = rn.run(
            toolkit_root=self.kit,
            clash_dir=self.clash,
            hpcjoey_dir=hpc_dir,
            apply=True,
            write_snapshot=True,
        )
        self.assertEqual(report["renamed"], [])  # snapshot already current
        self.assertTrue(report["applied"])
        applied = report["applied"][0]
        self.assertEqual(applied["kind"], "hpcjoey")
        self.assertEqual(applied["new_name"], "🇯🇵日本-01-再改")
        script = live.read_text(encoding="utf-8")
        self.assertIn("node=🇯🇵日本-01-再改", script)
        self.assertIn("hpcJoey-JP-固定", script)
        self.assertIn("port: 17841", script)
        self.assertIn("function main(", script)

    def test_fingerprint_rename_without_snapshot_diff_for_toolkit(self):
        write(self.profiles / "sub.yaml", FLOW_B)
        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        node = next(p for p in proxies if p["name"] == "🇯🇵日本-01-新")
        acc_id = "demouser"
        inner = self.accounts / acc_id / "internal"
        inner.mkdir(parents=True)
        fixed = "demoUser-dedicated"
        listener = "chrome-dedicated-demouser"
        # meta still has the OLD display name
        proxy_js = se.parse_json_proxy_to_js(node, fixed)
        comment = "profile=demoUser email=demo@gmail.com sub=测试订阅 node=🇯🇵日本-01  copied=2026-11-26"
        block = se.build_block(acc_id, fixed, listener, 17850, proxy_js, comment=comment)
        block_path = inner / "block.js"
        block_path.write_text(block, encoding="utf-8")
        block_path.chmod(0o600)
        meta = {
            "id": acc_id,
            "chrome_profile_name": "demoUser",
            "chrome_gmail": "demo@gmail.com",
            "node_name": "🇯🇵日本-01",
            "subscription_name": "测试订阅",
            "subscription_file": "sub.yaml",
            "subscription_uid": "t1",
            "fixed_proxy_name": fixed,
            "listener": listener,
            "port": 17850,
        }
        write(inner / "meta.json", json.dumps(meta, ensure_ascii=False, indent=2))
        live = self.profiles / "Script.js"
        live.write_text("function main(config, profileName) {\n  return config;\n}\n" + block, encoding="utf-8")
        # snapshot already has FLOW_B (new name), so diff.renamed is empty
        cur = rn.collect_current(self.profiles, self.clash / "profiles.yaml")
        snap = self.kit / "internal" / "node-snapshots" / "subscriptions.json"
        rn.save_snapshot(snap, cur)
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertEqual(report["renamed"], [])
        self.assertTrue(report["applied"])
        self.assertEqual(report["applied"][0]["new_name"], "🇯🇵日本-01-新")
        new_meta = json.loads((inner / "meta.json").read_text(encoding="utf-8"))
        self.assertEqual(new_meta["node_name"], "🇯🇵日本-01-新")
        self.assertEqual(stat.S_IMODE(block_path.stat().st_mode), 0o600)
        script = live.read_text(encoding="utf-8")
        self.assertIn("🇯🇵日本-01-新", script)
        self.assertIn("port: 17850", script)
        self.assertNotIn("port: 2013,", script.replace('"port": 2013', ""))

    def test_missing_when_fingerprint_gone(self):
        write(self.profiles / "sub.yaml", FLOW_B)
        rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=False, write_snapshot=True)
        proxies = en.iter_proxies(self.profiles / "sub.yaml")
        # Craft a proxy that is not in the subscription (different server/port)
        gone = dict(next(p for p in proxies if p["name"] == "🇺🇸美国-01"))
        gone["name"] = "🇯🇵已消失日本"
        gone["server"] = "gone.example.invalid"
        gone["port"] = 65500
        acc_id = "demouser"
        inner = self.accounts / acc_id / "internal"
        inner.mkdir(parents=True)
        fixed = "demoUser-dedicated"
        listener = "chrome-dedicated-demouser"
        proxy_js = se.parse_json_proxy_to_js(gone, fixed)
        comment = "profile=demoUser email=demo@gmail.com sub=测试订阅 node=🇯🇵已消失日本  copied=2026-11-26"
        block = se.build_block(acc_id, fixed, listener, 17850, proxy_js, comment=comment)
        (inner / "block.js").write_text(block, encoding="utf-8")
        write(
            inner / "meta.json",
            json.dumps(
                {
                    "id": acc_id,
                    "chrome_gmail": "demo@gmail.com",
                    "node_name": "🇯🇵已消失日本",
                    "subscription_file": "sub.yaml",
                    "fixed_proxy_name": fixed,
                    "listener": listener,
                    "port": 17850,
                },
                ensure_ascii=False,
            ),
        )
        live = self.profiles / "Script.js"
        other = "function main(config, profileName) {\n  return config;\n}\n"
        live.write_text(other + block, encoding="utf-8")
        before = live.read_text(encoding="utf-8")
        report = rn.run(toolkit_root=self.kit, clash_dir=self.clash, apply=True, write_snapshot=True)
        self.assertFalse(report["applied"])
        self.assertTrue(report["missing"])
        self.assertEqual(report["missing"][0]["old_name"], "🇯🇵已消失日本")
        self.assertIn("no longer in any current subscription", report["text"])
        self.assertEqual(live.read_text(encoding="utf-8"), before)



if __name__ == "__main__":
    unittest.main()
