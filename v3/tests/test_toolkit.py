"""Offline integration tests for the profile CLI. Only use synthetic profiles."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "examples/demo.json"


class ProfileCLI(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.base = Path(temporary.name)
        self.input = self.base / "input.json"
        self.out = self.base / "new"
        self.demo = json.loads(EXAMPLE.read_text(encoding="utf-8"))

    def cli(self, *args, success=True):
        result = subprocess.run(
            [sys.executable, "-B", str(ROOT / "toolkit.py"), *map(str, args)],
            cwd=self.base, text=True, capture_output=True, timeout=10, check=False,
        )
        self.assertEqual(result.returncode, 0 if success else 1, result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        return result

    def write_input(self):
        self.input.write_text(json.dumps(self.demo), encoding="utf-8")

    def test_check_is_read_only(self):
        self.write_input()
        before = self.input.read_bytes()
        self.cli("check", self.input)
        self.assertEqual(list(self.base.iterdir()), [self.input])
        self.assertEqual(before, self.input.read_bytes())

    def test_isolated_extension_per_profile(self):
        self.cli("build", EXAMPLE, "--out", self.out)
        self.assertEqual({p.name for p in self.out.iterdir()}, {"alpha", "bravo"})
        for profile in self.demo["profiles"]:
            folder = self.out / profile["id"] / "extension"
            self.assertEqual({f.name for f in folder.iterdir()}, {
                "manifest.json", "background.js", "popup.html", "popup.js", "popup.css", "config.js",
            })
            manifest = json.loads((folder / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["manifest_version"], 3)
            text = (folder / "config.js").read_text(encoding="ascii")
            self.assertEqual(text, "globalThis.PROFILE_CONFIG = " + json.dumps(profile) + ";\n")

    def test_existing_destination_never_changes(self):
        self.out.mkdir()
        keep = self.out / "sentinel"
        keep.write_bytes(b"unchanged")
        self.cli("build", EXAMPLE, "--out", self.out, success=False)
        self.assertEqual([keep], list(self.out.iterdir()))
        self.assertEqual(keep.read_bytes(), b"unchanged")

    def test_invalid_second_profile_does_not_partially_build(self):
        for invalid in ("alpha", "../escape", "/root", "", "Alpha", "con", "name@example.invalid"):
            with self.subTest(invalid=invalid):
                self.demo["profiles"][1]["id"] = invalid
                self.write_input()
                self.cli("build", self.input, "--out", self.out, success=False)
                self.assertFalse(self.out.exists())

    def test_duplicate_keys_and_private_fields_are_rejected(self):
        self.input.write_text('{"profiles":[],"profiles":[]}', encoding="ascii")
        result = self.cli("check", self.input, success=False)
        self.assertIn("Duplicate JSON", result.stderr)
        self.demo["profiles"][0]["routes"][0]["host"] = "example.invalid"
        self.write_input()
        result = self.cli("check", self.input, success=False)
        self.assertNotIn("example.invalid", result.stderr)

    def test_bad_routes(self):
        profile = self.demo["profiles"][0]
        original = profile["routes"][1]
        for change in (
            {"id": "us"}, {"id": "off"}, {"port": 18081}, {"port": 0}, {"port": 65536},
            {"port": True}, {"port": "1234"}, {"label": "a\nb"}, {"label": ""},
        ):
            with self.subTest(change=change):
                profile["routes"][1] = {**original, **change}
                self.write_input()
                self.cli("check", self.input, success=False)
        profile["routes"][1] = original
        profile["defaultRoute"] = "missing"
        self.write_input()
        self.cli("check", self.input, success=False)

    def test_restore_only_the_requested_profile(self):
        self.cli("build", EXAMPLE, "--out", self.out)
        snapshot = self.out / "alpha/snapshot.json"
        recovered = self.base / "recovered"
        self.cli("restore", snapshot, "--profile", "bravo", "--out", recovered, success=False)
        self.assertFalse(recovered.exists())
        self.cli("restore", snapshot, "--profile", "alpha", "--out", recovered)
        self.assertEqual([recovered / "alpha"], list(recovered.iterdir()))
        self.assertEqual(snapshot.read_bytes(), (recovered / "alpha/snapshot.json").read_bytes())
        self.cli("restore", snapshot, "--profile", "alpha", "--out", recovered, success=False)

    def test_snapshot_change_blocks_restore(self):
        self.cli("build", EXAMPLE, "--out", self.out)
        snapshot = self.out / "alpha/snapshot.json"
        data = json.loads(snapshot.read_text(encoding="ascii"))
        data["profile"]["routes"][0]["port"] = 18100
        snapshot.write_text(json.dumps(data), encoding="ascii")
        recovered = self.base / "recovered"
        result = self.cli("restore", snapshot, "--profile", "alpha", "--out", recovered, success=False)
        self.assertIn("checksum", result.stderr)
        self.assertFalse(recovered.exists())


if __name__ == "__main__":
    unittest.main()
