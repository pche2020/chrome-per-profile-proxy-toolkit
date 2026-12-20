"""Validate anonymous profiles and build unpacked extensions without touching Chrome."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import sys


TEMPLATES = Path(__file__).resolve().parent / "extension"
FILES = ("manifest.json", "background.js", "popup.html", "popup.js", "popup.css")
ID = re.compile(r"[a-z][a-z0-9_-]{0,31}")
DEVICE = re.compile(r"con|prn|aux|nul|com[1-9]|lpt[1-9]")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_keys(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs), "Duplicate JSON object key.")
    return result


def read_json(path):
    require(path.is_file(), "Expected a JSON file.")
    limit = 1024 * 1024
    with path.open("rb") as stream:
        data = stream.read(limit + 1)
    require(len(data) <= limit, "Input exceeds 1 MiB.")
    return json.loads(data.decode("utf-8-sig"), object_pairs_hook=unique_keys)


def fields(obj, names, where):
    require(isinstance(obj, dict) and set(obj) == set(names.split()),
            f"{where} must contain only these fields: {names}.")


def validate_profile(profile, where):
    fields(profile, "id defaultRoute routes", where)
    name = profile["id"]
    require(isinstance(name, str) and ID.fullmatch(name) and not DEVICE.fullmatch(name),
            f"{where} needs a portable, lowercase profile ID.")
    routes = profile["routes"]
    require(isinstance(routes, list) and routes, f"{where} needs at least one route.")
    ids, ports = set(), set()
    for index, entry in enumerate(routes):
        pos = f"{where}.routes[{index}]"
        fields(entry, "id label port", pos)
        key, label, port = entry["id"], entry["label"], entry["port"]
        require(isinstance(key, str) and ID.fullmatch(key) and key != "off" and key not in ids,
                f"{pos} needs a unique lowercase ID other than off.")
        require(isinstance(label, str) and 1 <= len(label) <= 48 and label == label.strip()
                and label.isprintable() and not any(c in label for c in ("@", "://", "<", ">")),
                f"{pos} needs a plain label of 1 to 48 characters, without contact details or URLs.")
        require(type(port) is int and 1 <= port <= 65535 and port not in ports,
                f"{pos} needs a unique integer port from 1 to 65535.")
        ids.add(key)
        ports.add(port)
    default = profile["defaultRoute"]
    require(isinstance(default, str) and (default == "off" or default in ids),
            f"{where}.defaultRoute must be off or an existing route ID.")


def load_profiles(data):
    fields(data, "profiles", "Input")
    profiles = data["profiles"]
    require(isinstance(profiles, list) and profiles, "Expected a nonempty profiles list.")
    seen = set()
    for index, profile in enumerate(profiles):
        validate_profile(profile, f"profiles[{index}]")
        require(profile["id"] not in seen, "Duplicate profile ID.")
        seen.add(profile["id"])
    return profiles


def checksum(profile):
    raw = json.dumps(profile, sort_keys=True, separators=(",", ":")).encode("ascii")
    return hashlib.sha256(raw).hexdigest()


def restore(data, expected):
    """A checksum detects accidental changes. Only restore trusted local snapshots."""
    fields(data, "schema profile sha256", "Snapshot")
    require(type(data["schema"]) is int and data["schema"] == 1, "Unsupported snapshot format.")
    profile = data["profile"]
    validate_profile(profile, "Snapshot profile")
    require(profile["id"] == expected, "Snapshot belongs to a different profile.")
    require(data["sha256"] == checksum(profile), "Snapshot checksum mismatch.")
    return [profile]


def build(profiles, output):
    require(not TEMPLATES.is_symlink(), "The template directory cannot be a symbolic link.")
    require(TEMPLATES not in output.resolve().parents, "Choose a destination outside the templates.")
    templates = {}
    for name in FILES:
        source = TEMPLATES / name
        require(source.is_file() and not source.is_symlink(), f"Missing or unsafe template: {name}.")
        templates[name] = source.read_bytes()
    # Reserve a fresh destination before writing anything. Never reuse an existing tree.
    output.mkdir(mode=0o700)
    for profile in profiles:
        root = output / profile["id"]
        root.mkdir(mode=0o700)
        extension = root / "extension"
        extension.mkdir(mode=0o700)
        for name, content in templates.items():
            with (extension / name).open("xb") as target:
                target.write(content)
        with (extension / "config.js").open("x", encoding="ascii") as target:
            target.write("globalThis.PROFILE_CONFIG = " + json.dumps(profile) + ";\n")
        snapshot = {"schema": 1, "profile": profile, "sha256": checksum(profile)}
        with (root / "snapshot.json").open("x", encoding="ascii") as target:
            target.write(json.dumps(snapshot, indent=2) + "\n")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for name, purpose in (
        ("check", "Validate profile JSON offline. No network or output files."),
        ("build", "Create one extension and snapshot per profile."),
        ("restore", "Rebuild one snapshot with the current templates. No browser data."),
    ):
        command = commands.add_parser(name, help=purpose, description=purpose)
        command.add_argument("file", type=Path, metavar="FILE")
        if name == "restore":
            command.add_argument("--profile", required=True, help="Expected profile ID.")
        if name != "check":
            command.add_argument("--out", type=Path, required=True, metavar="NEW_DIR",
                                 help="A new directory inside an existing parent.")
    args = parser.parse_args(argv)
    try:
        data = read_json(args.file)
        profiles = restore(data, args.profile) if args.action == "restore" else load_profiles(data)
        if args.action != "check":
            build(profiles, args.out)
            print(f"Built {len(profiles)} extension(s) in {args.out}.")
        else:
            print(f"Validated {len(profiles)} profile(s) offline. No connections were tested.")
        return 0
    except FileExistsError:
        print("Error: destination exists. Choose a new directory.", file=sys.stderr)
    except RecursionError:
        print("Error: JSON nesting is too deep.", file=sys.stderr)
    except (OSError, ValueError) as error:
        print(f"Error: {error}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
