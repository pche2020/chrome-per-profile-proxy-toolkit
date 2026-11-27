#!/usr/bin/env python3
import json
import tempfile
import unittest
from pathlib import Path
import check_extension as ce


def write_prefs(profile: Path, settings: dict, kind="Secure Preferences"):
    data = {"extensions": {"settings": settings, "ui": {"developer_mode": True}}}
    (profile / kind).write_text(json.dumps(data), encoding="utf-8")


class CheckExtensionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.profile = self.root / "Profile X"
        self.ext = self.root / "chrome-extension"
        self.profile.mkdir()
        self.ext.mkdir()
        (self.ext / "manifest.json").write_text("{}", encoding="utf-8")

    def tearDown(self):
        self.tmp.cleanup()

    def test_loaded_and_enabled_without_state(self):
        write_prefs(self.profile, {
            "abcdefghijklmnop": {
                "path": str(self.ext),
                "location": 4,
                "disable_reasons": [],
                "from_webstore": False,
            }
        })
        info = ce.check_extension(str(self.profile), str(self.ext))
        self.assertTrue(info["ok"])
        self.assertTrue(info["loaded"])
        self.assertTrue(info["enabled"])
        blob = json.dumps(info).lower()
        self.assertNotIn("uuid", blob)
        self.assertNotIn("password", blob)

    def test_not_loaded(self):
        write_prefs(self.profile, {
            "abcdefghijklmnop": {
                "path": str(self.root / "other-ext"),
                "location": 4,
                "disable_reasons": [],
            }
        })
        info = ce.check_extension(str(self.profile), str(self.ext))
        self.assertFalse(info["ok"])
        self.assertEqual(info["status"], "not_loaded")

    def test_disabled_via_reasons(self):
        write_prefs(self.profile, {
            "abcdefghijklmnop": {
                "path": str(self.ext),
                "location": 4,
                "disable_reasons": [1],
            }
        })
        info = ce.check_extension(str(self.profile), str(self.ext))
        self.assertTrue(info["loaded"])
        self.assertFalse(info["enabled"])
        self.assertEqual(info["status"], "disabled")

    def test_disabled_via_state_zero(self):
        write_prefs(self.profile, {
            "abcdefghijklmnop": {
                "path": str(self.ext),
                "location": 4,
                "state": 0,
                "disable_reasons": [],
            }
        }, kind="Preferences")
        info = ce.check_extension(str(self.profile), str(self.ext))
        self.assertEqual(info["status"], "disabled")

    def test_old_style_state_enabled_in_preferences(self):
        write_prefs(self.profile, {
            "abcdefghijklmnop": {
                "path": str(self.ext),
                "location": 4,
                "state": 1,
            }
        }, kind="Preferences")
        info = ce.check_extension(str(self.profile), str(self.ext))
        self.assertTrue(info["ok"])

    def test_refuses_other_filenames(self):
        with self.assertRaises(ValueError):
            ce.load_allowed_json(self.profile / "Cookies")

    def test_output_has_no_extension_id_or_secrets(self):
        write_prefs(self.profile, {
            "secretid0123456789": {
                "path": str(self.ext),
                "location": 4,
                "disable_reasons": [],
                "manifest": {"name": "demo", "uuid": "should-not-leak"},
            }
        })
        info = ce.check_extension(str(self.profile), str(self.ext))
        text = json.dumps(info, ensure_ascii=False)
        self.assertNotIn("secretid0123456789", text)
        self.assertNotIn("should-not-leak", text)
        self.assertNotIn("uuid", text.lower())


if __name__ == "__main__":
    unittest.main()
