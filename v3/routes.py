"""Review one AI-only exit and anonymized front-node observations offline.

Run from the repository root:
    python3 -B v3/routes.py v3/examples/routes.json --gb 10

Use stable local aliases E01, E02, ... and N01, N02, ... only. Never include
addresses, account names or credentials. Keep the alias map private. Mark a
sample ok only after the whole AI path meets your requirements. Use null for
an unknown multiplier, or for an unobserved exit or latency on a failed test.
Use one recent, comparable test window per file. No freshness is inferred.

Every sample must succeed through the pinned exit. Rank by multiplier (>= 1)
then median latency. A candidate above 1x always requires human approval.
Estimated quota = traffic GB x advertised multiplier, excluding overhead.
Exit 0 for a suggestion, 1 for blocked, 2 for invalid input. No network or
configuration writes. Aliases cannot prove the identity of a real exit.
"""

import argparse
import json
import re
import sys
from decimal import Decimal, InvalidOperation
from pathlib import Path
from statistics import median


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def fields(obj, names):
    require(isinstance(obj, dict) and set(obj) == set(names.split()),
            "Missing or unexpected field. See examples/routes.json.")


def alias(value, prefix):
    require(isinstance(value, str) and re.fullmatch(prefix + r"[0-9]{2,4}", value),
            "Use anonymous E or N aliases with two to four digits only.")


def number(value):
    require(type(value) in (int, float, Decimal), "Expected a number.")
    value = Decimal(str(value))
    require(value.is_finite() and 0 <= value <= 10**9, "Number outside supported range.")
    return value


def unique_keys(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), "Duplicate JSON field.")
    return obj


def summarize(node, pinned, gb):
    fields(node, "id multiplier samples")
    alias(node["id"], "N")
    rate = node["multiplier"]
    if rate is not None:
        rate = number(rate)
    samples = node["samples"]
    require(isinstance(samples, list), "Expected a list of samples.")
    changed = missing = 0
    latencies = []
    for row in samples:
        fields(row, "exit ok ms")
        require(type(row["ok"]) is bool, "Sample ok must be a boolean.")
        if row["exit"] is None:
            missing += 1
        else:
            alias(row["exit"], "E")
            changed += row["exit"] != pinned
        ms = None if row["ms"] is None else number(row["ms"])
        if row["ok"]:
            require(ms is not None and ms > 0, "A successful test requires positive latency.")
            if row["exit"] == pinned:
                latencies.append(ms)
    reasons = []
    if rate is None:
        reasons.append("unknown_multiplier")
    elif rate < 1:
        reasons.append("below_1x")
    if not samples:
        reasons.append("no_tests")
    if changed:
        reasons.append("exit_changed")
    if missing:
        reasons.append("unverified_exit")
    if any(not row["ok"] for row in samples):
        reasons.append("failed_test")
    latency = median(latencies) if latencies else None
    report = dict(id=node["id"], tests=len(samples), passed=len(latencies),
                  exit_mismatches=changed, unverified_exits=missing,
                  median_ms=float(latency) if latency is not None else None,
                  multiplier=float(rate) if rate is not None else None,
                  estimated_quota_gb=float(gb * rate) if rate is not None else None,
                  excluded=reasons)
    return report, (rate, latency, node["id"])


def review(data, gb=1):
    gb = number(gb)
    fields(data, "purpose pinned_exit observed_exit exit_healthy fronts")
    require(data["purpose"] == "ai_only", "Only a dedicated AI exit is allowed.")
    pinned = data["pinned_exit"]
    alias(pinned, "E")
    if data["observed_exit"] is not None:
        alias(data["observed_exit"], "E")
    require(type(data["exit_healthy"]) is bool, "Exit health must be a boolean.")
    require(isinstance(data["fronts"], list), "Expected a list of fronts.")
    reports, eligible, seen = [], [], set()
    for node in data["fronts"]:
        report, rank = summarize(node, pinned, gb)
        require(report["id"] not in seen, "Duplicate front alias.")
        seen.add(report["id"])
        reports.append(report)
        if not report["excluded"]:
            eligible.append(rank)
    result = dict(decision="blocked", pinned_exit=pinned, suggested_front=None,
                  traffic_gb=float(gb), fronts=reports)
    if data["observed_exit"] != pinned:
        result["reason"] = "exit_changed_or_unknown"
    elif not data["exit_healthy"]:
        result["reason"] = "unhealthy_exit"
    elif not eligible:
        result["reason"] = "no_eligible_front"
    else:
        rate, _, selected = min(eligible)
        result.update(decision="manual_review" if rate > 1 else "recommend",
                      suggested_front=selected)
    return result


def main():
    parser = argparse.ArgumentParser(description="Offline review of AI-only routes.")
    parser.add_argument("file", type=Path)
    parser.add_argument("--gb", default="1", help="Estimated traffic in GB (default 1).")
    args = parser.parse_args()
    try:
        data = json.loads(args.file.read_text(encoding="utf-8"),
                          object_pairs_hook=unique_keys, parse_float=Decimal)
        result = review(data, Decimal(args.gb))
    except (OSError, InvalidOperation, UnicodeError, json.JSONDecodeError, RecursionError):
        parser.error("Expected a readable UTF-8 JSON file and numeric GB.")
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2, allow_nan=False))
    return int(result["decision"] == "blocked")


if __name__ == "__main__":
    sys.exit(main())
