#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import json
import os
import tempfile
import unittest
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import script_edit as se

FAKE_PROXY = r"""{
  "name": "hpcJoey-JP-固定",
  "type": "vless",
  "server": "example.invalid",
  "port": 8080,
  "uuid": "00000000-0000-0000-0000-000000000000",
  "udp": true
}"""

LEGACY = r"""// Define main function (script entry)
// >>> chrome-hpcjoey-jp (added 2026-11-26 by Grok Bot; restore: restore.command)
const HPCJOEY_JP_NAME = "hpcJoey-JP-固定";
const HPCJOEY_JP_LISTENER = "chrome-hpcjoey-jp";
const HPCJOEY_JP_PORT = 17841;
const HPCJOEY_JP_PROXY = %s;

function main(config, profileName) {
  config.proxies = Array.isArray(config.proxies) ? config.proxies : [];
  config.proxies = config.proxies.filter(function (p) {
    return p && p.name !== HPCJOEY_JP_NAME;
  });
  config.proxies.unshift(HPCJOEY_JP_PROXY);
  config.listeners = Array.isArray(config.listeners) ? config.listeners : [];
  config.listeners.push({
    name: HPCJOEY_JP_LISTENER,
    type: "mixed",
    port: HPCJOEY_JP_PORT,
    listen: "127.0.0.1",
    udp: true,
    proxy: HPCJOEY_JP_NAME,
  });
  return config;
}
// <<< chrome-hpcjoey-jp
""" % FAKE_PROXY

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
        self.assertNotIn("function main(config, profileName) {\n  return config;\n}", out.split("chrome-dedicated-runtime")[0])

    def test_legacy_migrated_preserves_port_and_proxy(self):
        out = se.ensure_runtime(LEGACY)
        self.assertTrue(se.has_runtime(out))
        self.assertNotIn("// >>> chrome-hpcjoey-jp", out)
        self.assertIn("// >>> chrome-dedicated:hpcjoey-jp", out)
        self.assertIn("hpcJoey-JP-固定", out)
        self.assertIn("chrome-hpcjoey-jp", out)
        self.assertIn("17841", out)
        self.assertIn("example.invalid", out)
        self.assertIn("00000000-0000-0000-0000-000000000000", out)
        self.assertEqual(se.list_account_ids(out), ["hpcjoey-jp"])
        self.assertIn(17841, se.list_used_ports(out))

    def test_add_second_and_remove_only_that_one(self):
        text = se.ensure_runtime(LEGACY)
        proxy = {"name": "x", "type": "ss", "server": "other.invalid", "port": 443, "password": "demo"}
        js = se.parse_json_proxy_to_js(proxy, "john875-dedicated")
        block = se.build_block("john875", "john875-dedicated", "chrome-dedicated-john875", 17842, js)
        text = se.upsert_block(text, "john875", block)
        self.assertEqual(se.list_account_ids(text), ["hpcjoey-jp", "john875"])
        self.assertIn(17841, se.list_used_ports(text))
        self.assertIn(17842, se.list_used_ports(text))
        text, found = se.remove_block(text, "john875")
        self.assertTrue(found)
        self.assertEqual(se.list_account_ids(text), ["hpcjoey-jp"])
        self.assertIn("hpcJoey-JP-固定", text)
        self.assertIn("17841", text)
        self.assertNotIn("john875-dedicated", text)
        self.assertNotIn("other.invalid", text)

    def test_upsert_idempotent(self):
        text = se.ensure_runtime(DEFAULT)
        js = se.parse_json_proxy_to_js({"name": "n", "type": "ss"}, "a-dedicated")
        block = se.build_block("aaa", "a-dedicated", "chrome-dedicated-aaa", 17842, js)
        t1 = se.upsert_block(text, "aaa", block)
        t2 = se.upsert_block(t1, "aaa", block)
        self.assertEqual(se.list_account_ids(t1), ["aaa"])
        self.assertEqual(se.list_account_ids(t2), ["aaa"])
        self.assertEqual(t2.count("// >>> chrome-dedicated:aaa"), 1)

    def test_custom_main_renamed(self):
        out = se.ensure_runtime(CUSTOM)
        self.assertIn("function __user_main(", out)
        self.assertIn("config.mode = \"rule\"", out)
        # runtime still has function main
        runtime = out[out.find(se.RUNTIME_BEGIN): out.find(se.RUNTIME_END)]
        self.assertIn("function main(", runtime)
        self.assertIn("__user_main", runtime)

    def test_remove_missing_is_false(self):
        text = se.ensure_runtime(DEFAULT)
        out, found = se.remove_block(text, "nope")
        self.assertFalse(found)
        self.assertEqual(se.list_account_ids(out), [])

    def test_ports_ignore_server_port(self):
        text = se.ensure_runtime(LEGACY)
        # fake proxy has server port 8080, should not appear as reserved
        self.assertNotIn(8080, se.list_used_ports(text))
        self.assertIn(17841, se.list_used_ports(text))

    def test_build_block_roundtrip_file(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            script = d / "Script.js"
            script.write_text(DEFAULT, encoding="utf-8")
            proxy = d / "p.json"
            proxy.write_text(json.dumps({"name": "JP", "type": "ss", "password": "x"}), encoding="utf-8")
            block = d / "b.js"
            # use library
            js = se.parse_json_proxy_to_js(json.loads(proxy.read_text()), "p-dedicated")
            block.write_text(se.build_block("p1", "p-dedicated", "chrome-dedicated-p1", 17850, js), encoding="utf-8")
            se.cmd_upsert(script, "p1", block)
            listed = se.list_account_ids(script.read_text(encoding="utf-8"))
            self.assertEqual(listed, ["p1"])
            se.cmd_remove(script, "p1")
            self.assertEqual(se.list_account_ids(script.read_text(encoding="utf-8")), [])


class ListSourcesTest(unittest.TestCase):
    def test_profiles_yaml_strips_url(self):
        import list_sources as ls
        sample = """# Profiles Config
current: abc
items:
- uid: Merge
  type: merge
  name: null
  file: Merge.yaml
- uid: abc
  type: remote
  name: 法拉利
  file: abc.yaml
  url: https://example.invalid/s/super-secret-token
  selected:
  - name: GLOBAL
    now: JP
- uid: def
  type: remote
  name: NIVA
  file: def.yaml
"""
        data = ls.parse_profiles_yaml(sample)
        self.assertEqual(data["current"], "abc")
        remotes = [i for i in data["items"] if i.get("type") == "remote"]
        self.assertEqual(len(remotes), 2)
        self.assertEqual(remotes[0]["name"], "法拉利")
        self.assertNotIn("url", remotes[0])
        self.assertNotIn("super-secret-token", json.dumps(data))


class ExtractNodeTest(unittest.TestCase):
    def setUp(self):
        self.sample = Path(__file__).resolve().parent / "testdata" / "sub.yaml"

    def test_list_and_extract(self):
        import extract_node as en
        names = [p["name"] for p in en.iter_proxies(self.sample)]
        self.assertEqual(names, [
            "🇯🇵 日本 | 家宽 | IIJ B | x2",
            "🇺🇸 美国｜家宽｜Cogent｜x2",
        ])
        node = next(p for p in en.iter_proxies(self.sample) if p["name"].startswith("🇯🇵"))
        self.assertEqual(node["type"], "vless")
        self.assertEqual(node["server"], "example.invalid")
        self.assertEqual(node["uuid"], "00000000-0000-0000-0000-000000000000")
        self.assertEqual(node["port"], 8080)
        self.assertTrue(node["udp"] is True)
        self.assertEqual(node["reality-opts"]["public-key"], "demo-public-key")
        self.assertEqual(node["reality-opts"]["short-id"], "abcd")

    def test_missing(self):
        import extract_node as en
        names = [p["name"] for p in en.iter_proxies(self.sample)]
        self.assertNotIn("不存在", names)




class ExtractFlowAndProviderTest(unittest.TestCase):
    def setUp(self):
        self.td = Path(__file__).resolve().parent / "testdata"
        os.environ["CLASH_YAML_ENGINE"] = "stdlib"

    def test_flow_list_extract_and_info_split(self):
        import extract_node as en
        path = self.td / "flow.yaml"
        proxies = en.iter_proxies(path)
        names = [p["name"] for p in proxies]
        self.assertIn("🇯🇵日本A-01 Tokyo家宽 4 x", names)
        self.assertIn("🇺🇸美国-01 原生", names)
        self.assertIn("mixed-multiline", names)
        self.assertIn("剩余流量：12.0 GB", names)
        jp = next(p for p in proxies if p["name"] == "🇯🇵日本A-01 Tokyo家宽 4 x")
        self.assertEqual(jp["type"], "vless")
        self.assertEqual(jp["server"], "jp.example.invalid")
        self.assertEqual(jp["port"], 2013)
        # must not confuse servername with name
        self.assertEqual(jp["name"], "🇯🇵日本A-01 Tokyo家宽 4 x")
        self.assertEqual(jp.get("servername"), "www.apple.com")
        self.assertEqual(jp["reality-opts"]["public-key"], "demo-public-key")
        self.assertEqual(jp["reality-opts"]["short-id"], "abcd")
        us = next(p for p in proxies if p["name"] == "🇺🇸美国-01 原生")
        self.assertEqual(us["type"], "ss")
        self.assertEqual(us["plugin-opts"]["host"], "www.example.invalid")
        ml = next(p for p in proxies if p["name"] == "mixed-multiline")
        self.assertEqual(ml["alpn"], ["h2", "http/1.1"])
        self.assertEqual(ml["type"], "trojan")
        normal, info = en.split_info_nodes(proxies)
        self.assertEqual([p["name"] for p in normal], [
            "🇯🇵日本A-01 Tokyo家宽 4 x",
            "🇺🇸美国-01 原生",
            "mixed-multiline",
        ])
        self.assertEqual(len(info), 4)

    def test_list_names_cli_puts_info_last(self):
        import subprocess, sys
        script = Path(__file__).resolve().parent / "extract_node.py"
        r = subprocess.run(
            [sys.executable, str(script), "--file", str(self.td / "flow.yaml"), "--list-names"],
            capture_output=True, text=True, env={**os.environ, "CLASH_YAML_ENGINE": "stdlib"},
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        lines = [ln for ln in r.stdout.splitlines() if ln.strip()]
        self.assertTrue(lines[0].startswith("# Nodes"))
        self.assertIn("🇯🇵日本A-01 Tokyo家宽 4 x", lines)
        info_at = lines.index("# Info items (traffic / expiry / website, usually do not select these)")
        self.assertLess(lines.index("🇯🇵日本A-01 Tokyo家宽 4 x"), info_at)
        self.assertGreater(lines.index("剩余流量：12.0 GB"), info_at)
        self.assertIn("3 node(s), 4 info item(s)", r.stderr)

    def test_empty_list_is_error(self):
        import subprocess, sys, tempfile
        script = Path(__file__).resolve().parent / "extract_node.py"
        empty = Path(tempfile.mkdtemp()) / "empty.yaml"
        empty.write_text("proxies: []\nproxy-groups: []\n", encoding="utf-8")
        r = subprocess.run(
            [sys.executable, str(script), "--file", str(empty), "--list-names"],
            capture_output=True, text=True, env={**os.environ, "CLASH_YAML_ENGINE": "stdlib"},
        )
        self.assertEqual(r.returncode, 2)
        self.assertEqual(r.stdout.strip(), "")
        self.assertIn("no readable nodes", r.stderr)

    def test_block_sample_still_works(self):
        import extract_node as en
        path = self.td / "sub.yaml"
        names = [p["name"] for p in en.iter_proxies(path)]
        self.assertEqual(names, [
            "🇯🇵 日本 | 家宽 | IIJ B | x2",
            "🇺🇸 美国｜家宽｜Cogent｜x2",
        ])
        node = next(p for p in en.iter_proxies(path) if p["name"].startswith("🇯🇵"))
        self.assertEqual(node["reality-opts"]["public-key"], "demo-public-key")

    def test_provider_cache_is_read(self):
        import extract_node as en
        path = self.td / "with-provider.yaml"
        names = [p["name"] for p in en.iter_proxies(path)]
        self.assertEqual(names, ["local-block-node", "provider-jp-01"])
        pv = next(p for p in en.iter_proxies(path) if p["name"] == "provider-jp-01")
        self.assertEqual(pv["type"], "vless")
        self.assertEqual(pv["server"], "pv.example.invalid")
        self.assertEqual(pv["port"], 8443)
        self.assertEqual(pv["reality-opts"]["short-id"], "zzzz")

    def test_inline_flow_list(self):
        import extract_node as en
        names = [p["name"] for p in en.iter_proxies(self.td / "inline-list.yaml")]
        self.assertEqual(names, ["inline-one", "inline-two"])

    def test_missing_still(self):
        import extract_node as en
        names = [p["name"] for p in en.iter_proxies(self.td / "flow.yaml")]
        self.assertNotIn("不存在", names)



class HpcJoeyIndependentTest(unittest.TestCase):
    def test_remove_legacy_leaves_default_main_and_other_text_untouched_enough(self):
        out, found = se.remove_hpcjoey(LEGACY)
        self.assertTrue(found)
        self.assertFalse(se.has_hpcjoey(out))
        self.assertIn("function main(", out)
        self.assertIn("return config;", out)
        self.assertNotIn("hpcJoey-JP-固定", out)
        self.assertNotIn("17841", out)
        self.assertNotIn("example.invalid", out)
        self.assertNotIn("// >>> chrome-hpcjoey-jp", out)
        # becoming the default script
        self.assertEqual(out, se.DEFAULT_MAIN)

    def test_remove_hpcjoey_keeps_other_account(self):
        text = se.ensure_runtime(LEGACY)
        js = se.parse_json_proxy_to_js({"name": "n", "type": "ss", "server": "other.invalid"}, "john875-dedicated")
        block = se.build_block("john875", "john875-dedicated", "chrome-dedicated-john875", 17842, js)
        text = se.upsert_block(text, "john875", block)
        out, found = se.remove_hpcjoey(text)
        self.assertTrue(found)
        self.assertEqual(se.list_account_ids(out), ["john875"])
        self.assertIn("john875-dedicated", out)
        self.assertIn("other.invalid", out)
        self.assertIn(17842, se.list_used_ports(out))
        self.assertNotIn("hpcJoey-JP-固定", out)
        self.assertNotIn("17841", out)
        self.assertFalse(se.has_hpcjoey(out))

    def test_upsert_hpcjoey_into_default_does_not_wipe_and_can_coexist(self):
        live = DEFAULT
        out, status = se.upsert_hpcjoey_from_payload(live, LEGACY)
        self.assertEqual(status, "inserted")
        self.assertTrue(se.has_hpcjoey(out))
        self.assertIn("hpcJoey-JP-固定", out)
        self.assertIn("17841", out)
        self.assertIn("example.invalid", out)
        # second call is no-op
        out2, status2 = se.upsert_hpcjoey_from_payload(out, LEGACY)
        self.assertEqual(status2, "already")
        self.assertEqual(out2.count("hpcJoey-JP-固定"), out.count("hpcJoey-JP-固定"))

    def test_upsert_hpcjoey_preserves_existing_other_account(self):
        live = se.ensure_runtime(DEFAULT)
        js = se.parse_json_proxy_to_js({"name": "n", "type": "ss", "server": "other.invalid"}, "john875-dedicated")
        block = se.build_block("john875", "john875-dedicated", "chrome-dedicated-john875", 17842, js)
        live = se.upsert_block(live, "john875", block)
        out, status = se.upsert_hpcjoey_from_payload(live, LEGACY)
        self.assertEqual(status, "inserted")
        self.assertEqual(set(se.list_account_ids(out)), {"hpcjoey-jp", "john875"})
        self.assertIn("john875-dedicated", out)
        self.assertIn("other.invalid", out)
        self.assertIn("hpcJoey-JP-固定", out)
        self.assertIn("17841", out)

    def test_remove_missing_ok(self):
        out, found = se.remove_hpcjoey(DEFAULT)
        self.assertFalse(found)
        self.assertIn("function main(", out)



class ChromeEmailMatchTest(unittest.TestCase):
    def setUp(self):
        import tempfile
        self.tmpdir = Path(tempfile.mkdtemp())
        self.state = self.tmpdir / "Local State"
        self.state.write_text(json.dumps({
            "profile": {
                "info_cache": {
                    "Profile 9": {"name": "hpcJoey", "user_name": "joey@example.com", "gaia_name": "pc john"},
                    "Profile 5": {"name": "john", "user_name": "John@gmail.com"},
                    "Default": {"name": "User1"},
                    "Profile 2": {"name": "alt", "user_name": "dup@gmail.com"},
                    "Profile 3": {"name": "alt2", "user_name": "DUP@gmail.com"},
                }
            }
        }), encoding="utf-8")

    def tearDown(self):
        import shutil
        shutil.rmtree(self.tmpdir, ignore_errors=True)

    def _rows(self):
        import list_sources as ls
        return ls.chrome_profiles(self.state)

    def test_case_and_whitespace(self):
        import list_sources as ls
        rows = self._rows()
        found = ls.match_chrome_email(rows, "  JOEY@EXAMPLE.COM  ")
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]["directory"], "Profile 9")
        self.assertEqual(found[0]["name"], "hpcJoey")

    def test_not_found(self):
        import list_sources as ls
        self.assertEqual(ls.match_chrome_email(self._rows(), "nobody@gmail.com"), [])

    def test_duplicates(self):
        import list_sources as ls
        found = ls.match_chrome_email(self._rows(), "dup@gmail.com")
        self.assertEqual(sorted(r["directory"] for r in found), ["Profile 2", "Profile 3"])

    def test_unlogged_not_matched_by_email(self):
        import list_sources as ls
        self.assertEqual(ls.match_chrome_email(self._rows(), "User1"), [])
        mode, found = ls.resolve_chrome_input(self._rows(), "Default", "auto")
        self.assertEqual(mode, "directory")
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]["name"], "User1")

    def test_auto_email_does_not_fall_back_to_name(self):
        import list_sources as ls
        mode, found = ls.resolve_chrome_input(self._rows(), "hpcJoey", "auto")
        self.assertEqual(found, [])
        mode, found = ls.resolve_chrome_input(self._rows(), "joey@example.com", "auto")
        self.assertEqual(mode, "email")
        self.assertEqual(found[0]["directory"], "Profile 9")

    def test_cli_resolve(self):
        import subprocess, sys
        script = Path(__file__).resolve().parent / "list_sources.py"
        r = subprocess.run(
            [sys.executable, str(script), "chrome-resolve", "--local-state", str(self.state),
             "--input", "JOEY@example.com"],
            capture_output=True, text=True,
        )
        self.assertEqual(r.returncode, 0)
        self.assertIn("status=one", r.stdout)
        self.assertIn("Profile 9\thpcJoey\t", r.stdout)
        r2 = subprocess.run(
            [sys.executable, str(script), "chrome-resolve", "--local-state", str(self.state),
             "--input", "missing@gmail.com"],
            capture_output=True, text=True,
        )
        self.assertEqual(r2.returncode, 2)
        self.assertIn("status=none", r2.stdout)


if __name__ == "__main__":
    unittest.main()
