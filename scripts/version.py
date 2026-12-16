#!/usr/bin/env python3
"""Read or validate the stable SemVer release version for this repository."""

import argparse
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
PATTERN = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")


def parse_version(text):
    """Accept MAJOR.MINOR.PATCH with an optional final newline."""
    value = text.removesuffix("\n")
    match = PATTERN.fullmatch(value)
    if not match:
        raise ValueError("VERSION must contain MAJOR.MINOR.PATCH without leading zeros")
    return tuple(map(int, match.groups()))


def validate_bump(previous, current):
    if previous is None:
        if current != (0, 1, 0):
            raise ValueError("the initial release must be 0.1.0")
        return
    major, minor, patch = previous
    allowed = {
        (major, minor, patch + 1),
        (major, minor + 1, 0),
        (major + 1, 0, 0),
    }
    if current not in allowed:
        raise ValueError("VERSION must increment exactly one SemVer component and reset lower components")


def git(*args):
    return subprocess.run(
        ["git", *args], cwd=ROOT, check=True, text=True, capture_output=True
    ).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", help="validate the bump against this base commit and reject an existing tag")
    args = parser.parse_args()
    try:
        version = parse_version((ROOT / "VERSION").read_text(encoding="ascii"))
        tag = "v" + ".".join(map(str, version))
        if args.base:
            # Distinguish an absent VERSION (first release) from a Git error.
            git("rev-parse", "--verify", args.base + "^{commit}")
            has_version = bool(git("ls-tree", "--name-only", args.base, "--", "VERSION").strip())
            previous = parse_version(git("show", args.base + ":VERSION")) if has_version else None
            validate_bump(previous, version)
            if git("tag", "--list", tag).strip():
                raise ValueError(f"release tag {tag} already exists")
        print(tag)
    except (OSError, UnicodeError, ValueError, subprocess.CalledProcessError) as err:
        print(f"Version validation failed: {err}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
