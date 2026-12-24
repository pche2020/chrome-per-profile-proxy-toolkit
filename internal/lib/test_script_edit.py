#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import script_edit as se

DEFAULT = """// Define main function (script entry)

function main(config, profileName) {
  return config;
}
"""

CUSTOM = """// Define main function (script entry)

function main(config, profileName) {
  config.mode = "rule";
  return config;
}
"""


class ScriptEditTest(unittest.TestCase):
    def test_empty_gets_runtime(self):
        out = se.ensure_runtime(DEFAULT)
        self.assertTrue(se.has_runtime(out))
        self.assertIn("function main(", out)
        self.assertNotIn(
            "function main(config, profileName) {\n  return config;\n}",
            out.split("chrome-dedicated-runtime")[0],
        )

    def test_add_multiple_profiles_and_remove_only_one(self):
        text = se.ensure_runtime(DEFAULT)
        p1 = {"name": "node-a", "type": "vless", "server": "a.example.invalid", "port": 443, "uuid": "00000000-0000-0000-0000-000000000001"}
        p2 = {"name": "node-b", "type": "ss", "server": "b.example.invalid", "port": 443, "password": "demo"}
        b1 = se.build_block("work", "work-dedicated", "chrome-dedicated-work", 17801, se.parse_json_proxy_to_js(p1, "work-dedicated"))
        b2 = se.build_block("creator", "creator-dedicated", "chrome-dedicated-creator", 17802, se.parse_json_proxy_to_js(p2, "creator-dedicated"))
        text = se.upsert_block(text, "work", b1)
        text = se.upsert_block(text, "creator", b2)
        self.assertEqual(se.list_account_ids(text), ["work", "creator"])
        self.assertEqual(se.list_used_ports(text), [17801, 17802])

        text, found = se.remove_block(text, "creator")
        self.assertTrue(found)
        self.assertEqual(se.list_account_ids(text), ["work"])
        self.assertIn("work-dedicated", text)
        self.assertIn("17801", text)
        self.assertNotIn("creator-dedicated", text)
        self.assertNotIn("b.example.invalid", text)

    def test_upsert_idempotent(self):
        text = se.ensure_runtime(DEFAULT)
        js = se.parse_json_proxy_to_js({"name": "n", "type": "ss"}, "alpha-dedicated")
        block = se.build_block("alpha", "alpha-dedicated", "chrome-dedicated-alpha", 17801, js)
        t1 = se.upsert_block(text, "alpha", block)
        t2 = se.upsert_block(t1, "alpha", block)
        self.assertEqual(se.list_account_ids(t1), ["alpha"])
        self.assertEqual(se.list_account_ids(t2), ["alpha"])
        self.assertEqual(t2.count("// >>> chrome-dedicated:alpha"), 1)

    def test_custom_main_renamed(self):
        out = se.ensure_runtime(CUSTOM)
        self.assertIn("function __user_main(", out)
        self.assertIn('config.mode = "rule"', out)
        runtime = out[out.find(se.RUNTIME_BEGIN) : out.find(se.RUNTIME_END)]
        self.assertIn("function main(", runtime)
        self.assertIn("__user_main", runtime)

    def test_remove_missing_is_false(self):
        text = se.ensure_runtime(DEFAULT)
        out, found = se.remove_block(text, "nope")
        self.assertFalse(found)
        self.assertEqual(se.list_account_ids(out), [])

    def test_ports_ignore_upstream_server_port(self):
        text = se.ensure_runtime(DEFAULT)
        proxy = {"name": "node-a", "type": "vless", "server": "a.example.invalid", "port": 8443}
        block = se.build_block("work", "work-dedicated", "chrome-dedicated-work", 17801, se.parse_json_proxy_to_js(proxy, "work-dedicated"))
        text = se.upsert_block(text, "work", block)
        self.assertNotIn(8443, se.list_used_ports(text))
        self.assertIn(17801, se.list_used_ports(text))

    def test_build_block_roundtrip_file(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            script = d / "Script.js"
            script.write_text(DEFAULT, encoding="utf-8")
            proxy = d / "p.json"
            proxy.write_text(json.dumps({"name": "Node-01", "type": "ss", "password": "x"}), encoding="utf-8")
            block = d / "b.js"
            js = se.parse_json_proxy_to_js(json.loads(proxy.read_text()), "p-dedicated")
            block.write_text(se.build_block("p1", "p-dedicated", "chrome-dedicated-p1", 17810, js), encoding="utf-8")
            se.cmd_upsert(script, "p1", block)
            listed = se.list_account_ids(script.read_text(encoding="utf-8"))
            self.assertEqual(listed, ["p1"])
            se.cmd_remove(script, "p1")
            self.assertEqual(se.list_account_ids(script.read_text(encoding="utf-8")), [])


class ListSourcesTest(unittest.TestCase):
    def test_profiles_yaml_strips_url(self):
        import list_sources as ls

        sample = """# Profiles Config
current: sub_a
items:
- uid: Merge
  type: merge
  name: null
  file: Merge.yaml
- uid: sub_a
  type: remote
  name: Primary-Sub
  file: sub_a.yaml
  url: https://example.invalid/s/super-secret-token
  selected:
  - name: GLOBAL
    now: Node-A
- uid: sub_b
  type: remote
  name: Backup-Sub
  file: sub_b.yaml
"""
        data = ls.parse_profiles_yaml(sample)
        self.assertEqual(data["current"], "sub_a")
        remotes = [i for i in data["items"] if i.get("type") == "remote"]
        self.assertEqual(len(remotes), 2)
        self.assertEqual(remotes[0]["name"], "Primary-Sub")
        self.assertNotIn("url", remotes[0])
        self.assertNotIn("super-secret-token", json.dumps(data))


class ExtractNodeTest(unittest.TestCase):
    def setUp(self):
        self.sample = Path(__file__).resolve().parent / "testdata" / "sub.yaml"

    def test_list_and_extract(self):
        import extract_node as en

        names = [p["name"] for p in en.iter_proxies(self.sample)]
        self.assertEqual(
            names,
            [
                "Node-A | Residential | 01",
                "Node-B | Direct | 02",
            ],
        )
        node = next(p for p in en.iter_proxies(self.sample) if p["name"].startswith("Node-A"))
        self.assertEqual(node["type"], "vless")
        self.assertEqual(node["server"], "a.example.invalid")
        self.assertEqual(node["uuid"], "00000000-0000-0000-0000-000000000000")
        self.assertEqual(node["port"], 8080)
        self.assertTrue(node["udp"] is True)
        self.assertEqual(node["reality-opts"]["public-key"], "demo-public-key")
        self.assertEqual(node["reality-opts"]["short-id"], "abcd")

    def test_missing(self):
        import extract_node as en

        names = [p["name"] for p in en.iter_proxies(self.sample)]
        self.assertNotIn("non-existent-node", names)


class ExtractFlowAndProviderTest(unittest.TestCase):
    def setUp(self):
        self.td = Path(__file__).resolve().parent / "testdata"
        os.environ["CLASH_YAML_ENGINE"] = "stdlib"

    def test_flow_list_extract_and_info_split(self):
        import extract_node as en

        path = self.td / "flow.yaml"
        proxies = en.iter_proxies(path)
        names = [p["name"] for p in proxies]
        self.assertIn("Region-A | Dedicated 01", names)
        self.assertIn("Region-B | Edge 02", names)
        self.assertIn("mixed-multiline", names)
        self.assertIn("剩余流量：12.0 GB", names)
        na = next(p for p in proxies if p["name"] == "Region-A | Dedicated 01")
        self.assertEqual(na["type"], "vless")
        self.assertEqual(na["server"], "ra.example.invalid")
        self.assertEqual(na["port"], 2013)
        self.assertEqual(na.get("servername"), "www.example.org")
        nb = next(p for p in proxies if p["name"] == "Region-B | Edge 02")
        self.assertEqual(nb["type"], "ss")
        self.assertEqual(nb["plugin-opts"]["host"], "cdn.example.invalid")
        ml = next(p for p in proxies if p["name"] == "mixed-multiline")
        self.assertEqual(ml["alpn"], ["h2", "http/1.1"])
        self.assertEqual(ml["type"], "trojan")
        normal, info = en.split_info_nodes(proxies)
        self.assertEqual(
            [p["name"] for p in normal],
            [
                "Region-A | Dedicated 01",
                "Region-B | Edge 02",
                "mixed-multiline",
            ],
        )
        self.assertEqual(len(info), 4)

    def test_list_names_cli_puts_info_last(self):
        script = Path(__file__).resolve().parent / "extract_node.py"
        r = subprocess.run(
            [sys.executable, str(script), "--file", str(self.td / "flow.yaml"), "--list-names"],
            capture_output=True,
            text=True,
            env={**os.environ, "CLASH_YAML_ENGINE": "stdlib"},
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        lines = [ln for ln in r.stdout.splitlines() if ln.strip()]
        self.assertTrue(lines[0].startswith("# Nodes"))
        self.assertIn("Region-A | Dedicated 01", lines)
        info_at = lines.index("# Info items (traffic / expiry / website, usually do not select these)")
        self.assertLess(lines.index("Region-A | Dedicated 01"), info_at)
        self.assertGreater(lines.index("剩余流量：12.0 GB"), info_at)
        self.assertIn("3 node(s), 4 info item(s)", r.stderr)

    def test_empty_list_is_error(self):
        script = Path(__file__).resolve().parent / "extract_node.py"
        empty = Path(tempfile.mkdtemp()) / "empty.yaml"
        empty.write_text("proxies: []\nproxy-groups: []\n", encoding="utf-8")
        r = subprocess.run(
            [sys.executable, str(script), "--file", str(empty), "--list-names"],
            capture_output=True,
            text=True,
            env={**os.environ, "CLASH_YAML_ENGINE": "stdlib"},
        )
        self.assertEqual(r.returncode, 2)
        self.assertEqual(r.stdout.strip(), "")
        self.assertIn("no readable nodes", r.stderr)

    def test_provider_cache_is_read(self):
        import extract_node as en

        path = self.td / "with-provider.yaml"
        names = [p["name"] for p in en.iter_proxies(path)]
        self.assertEqual(names, ["local-block-node", "provider-node-01"])
        pv = next(p for p in en.iter_proxies(path) if p["name"] == "provider-node-01")
        self.assertEqual(pv["type"], "vless")
        self.assertEqual(pv["server"], "pv.example.invalid")
        self.assertEqual(pv["port"], 8443)

    def test_inline_flow_list(self):
        import extract_node as en

        names = [p["name"] for p in en.iter_proxies(self.td / "inline-list.yaml")]
        self.assertEqual(names, ["inline-one", "inline-two"])


class ChromeEmailMatchTest(unittest.TestCase):
    def setUp(self):
        self.tmpdir = Path(tempfile.mkdtemp())
        self.state = self.tmpdir / "Local State"
        self.state.write_text(
            json.dumps(
                {
                    "profile": {
                        "info_cache": {
                            "Profile 1": {"name": "Work", "user_name": "work@example.com", "gaia_name": "Work User"},
                            "Profile 2": {"name": "Creator", "user_name": "creator@example.com"},
                            "Default": {"name": "Daily"},
                            "Profile 3": {"name": "AltA", "user_name": "dup@example.com"},
                            "Profile 4": {"name": "AltB", "user_name": "DUP@example.com"},
                        }
                    }
                }
            ),
            encoding="utf-8",
        )

    def tearDown(self):
        import shutil

        shutil.rmtree(self.tmpdir, ignore_errors=True)

    def _rows(self):
        import list_sources as ls

        return ls.chrome_profiles(self.state)

    def test_case_and_whitespace(self):
        import list_sources as ls

        rows = self._rows()
        found = ls.match_chrome_email(rows, "  WORK@EXAMPLE.COM  ")
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]["directory"], "Profile 1")
        self.assertEqual(found[0]["name"], "Work")

    def test_not_found(self):
        import list_sources as ls

        self.assertEqual(ls.match_chrome_email(self._rows(), "nobody@example.com"), [])

    def test_duplicates(self):
        import list_sources as ls

        found = ls.match_chrome_email(self._rows(), "dup@example.com")
        self.assertEqual(sorted(r["directory"] for r in found), ["Profile 3", "Profile 4"])

    def test_unlogged_not_matched_by_email(self):
        import list_sources as ls

        self.assertEqual(ls.match_chrome_email(self._rows(), "Daily"), [])
        mode, found = ls.resolve_chrome_input(self._rows(), "Default", "auto")
        self.assertEqual(mode, "directory")
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]["name"], "Daily")

    def test_auto_email_does_not_fall_back_to_name(self):
        import list_sources as ls

        mode, found = ls.resolve_chrome_input(self._rows(), "Work", "auto")
        self.assertEqual(found, [])
        mode, found = ls.resolve_chrome_input(self._rows(), "work@example.com", "auto")
        self.assertEqual(mode, "email")
        self.assertEqual(found[0]["directory"], "Profile 1")

    def test_cli_resolve(self):
        script = Path(__file__).resolve().parent / "list_sources.py"
        r = subprocess.run(
            [sys.executable, str(script), "chrome-resolve", "--local-state", str(self.state), "--input", "WORK@example.com"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(r.returncode, 0)
        self.assertIn("status=one", r.stdout)
        self.assertIn("Profile 1\tWork\t", r.stdout)
        r2 = subprocess.run(
            [sys.executable, str(script), "chrome-resolve", "--local-state", str(self.state), "--input", "missing@example.com"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(r2.returncode, 2)
        self.assertIn("status=none", r2.stdout)


if __name__ == "__main__":
    unittest.main()
