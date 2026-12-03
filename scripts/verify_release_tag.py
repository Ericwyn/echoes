#!/usr/bin/env python3
"""Check a release tag against pubspec without requiring Flutter dependencies."""

import pathlib
import re
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: verify_release_tag.py <tag>", file=sys.stderr)
        return 1
    pubspec = pathlib.Path(__file__).resolve().parents[1] / "pubspec.yaml"
    # pubspec.yaml is UTF-8. Always specify the encoding: Windows runners
    # otherwise decode it with the active code page (cp1252) and can crash.
    match = re.search(
        r"^version:\s*(\S+)\s*$", pubspec.read_text(encoding="utf-8"), re.MULTILINE
    )
    if not match:
        print("Cannot find version in pubspec.yaml", file=sys.stderr)
        return 1
    expected = f"v{match.group(1).split('+', 1)[0]}"
    if sys.argv[1] != expected:
        print(f"Tag {sys.argv[1]} does not match pubspec version; expected {expected}", file=sys.stderr)
        return 1
    print(f"Verified release tag: {expected}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
