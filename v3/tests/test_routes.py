"""Run with python3 -B -m unittest discover -s v3/tests from the repository root."""

import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "examples" / "routes.json"
SPEC = importlib.util.spec_from_file_location("routes", ROOT / "routes.py")
routes = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(routes)


class TestRoutes(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(EXAMPLE.read_text(encoding="utf-8"))
        self.fronts = self.data["fronts"]

    def test_tier_before_latency_and_changed_exit(self):
        result = routes.review(self.data, 10)
        self.assertEqual(result["decision"], "recommend")
        self.assertEqual(result["suggested_front"], "N02")
        self.assertEqual(result["fronts"][1]["median_ms"], 120)
        self.assertEqual(result["fronts"][2]["estimated_quota_gb"], 15)
        self.assertEqual(result["fronts"][3]["excluded"], ["unknown_multiplier"])
        self.assertEqual(result["fronts"][4]["exit_mismatches"], 1)
        self.assertEqual(result["fronts"][4]["passed"], 1)

    def test_subunit_rates_never_win_and_higher_rates_need_approval(self):
        self.fronts[0]["multiplier"] = 0
        self.fronts[1]["multiplier"] = 0.7
        self.fronts[3]["multiplier"] = 2
        result = routes.review(self.data)
        self.assertEqual(result["decision"], "manual_review")
        self.assertEqual(result["suggested_front"], "N03")
        self.assertEqual(result["fronts"][1]["excluded"], ["below_1x"])

    def test_exit_guard(self):
        for patch in ({"exit_healthy": False}, {"observed_exit": "E02"},
                      {"observed_exit": None}, {"fronts": []}):
            result = routes.review({**self.data, **patch})
            self.assertEqual(result["decision"], "blocked")
            self.assertIsNone(result["suggested_front"])

    def test_missing_or_failed_observations(self):
        self.fronts[0]["samples"].clear()
        self.fronts[1]["samples"][0].update(ok=False, ms=None, exit=None)
        self.fronts[2]["samples"][0]["ok"] = False
        result = routes.review(self.data)
        self.assertEqual(result["decision"], "blocked")
        self.assertEqual(result["fronts"][1]["unverified_exits"], 1)

    def test_strict_schema_and_purpose(self):
        for patch in ({"purpose": "payments"}, {"purpose": "shared"},
                      {"pinned_exit": "example.org"}, {"private": "test"},
                      {"exit_healthy": 1}, {"fronts": [self.fronts[0]] * 2}):
            with self.assertRaises(ValueError):
                routes.review({**self.data, **patch})
        for rate in (True, "1", -1, float("inf"), float("nan")):
            self.fronts[0]["multiplier"] = rate
            with self.assertRaises(ValueError):
                routes.review(self.data)
        with self.assertRaises(ValueError):
            routes.unique_keys([("exit", "E01"), ("exit", "E02")])

    def test_cli(self):
        args = [sys.executable, "-B", str(ROOT / "routes.py"), str(EXAMPLE), "--gb"]
        run = subprocess.run(args + ["2"], capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(run.stdout)["fronts"][2]["estimated_quota_gb"], 3)
        run = subprocess.run(args + ["-1"], capture_output=True)
        self.assertEqual(run.returncode, 2)


if __name__ == "__main__":
    unittest.main()
