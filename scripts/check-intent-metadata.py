#!/usr/bin/env python3
"""Fail if App Intents descriptions use words App Store Connect rejects.

App Store Connect refuses an upload whose App Intent descriptions contain
"iPhone" or "Apple" (error 90626, "Invalid Siri Support"); the 0.7.0 upload
failed this way on 3 December 2026. This reads the metadata Xcode compiles into
the app, which is what App Store Connect checks.

Usage: check-intent-metadata.py path/to/OfflineReader.app
"""
import json
import pathlib
import re
import sys

# No word boundaries: App Store Connect says a description "cannot contain" these.
FORBIDDEN = re.compile(r"iphone|ipad|apple", re.IGNORECASE)


def descriptions(node, path=""):
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "descriptionMetadata":
                yield from strings(value, f"{path}.{key}")
            else:
                yield from descriptions(value, f"{path}.{key}")
    elif isinstance(node, list):
        for value in node:
            yield from descriptions(value, path)


def strings(node, path):
    if isinstance(node, str):
        yield path, node
    elif isinstance(node, dict):
        for key, value in node.items():
            yield from strings(value, f"{path}.{key}")
    elif isinstance(node, list):
        for value in node:
            yield from strings(value, path)


def main() -> int:
    app = pathlib.Path(sys.argv[1])
    metadata = app / "Metadata.appintents" / "extract.actionsdata"
    data = json.loads(metadata.read_text())
    found = [(p, s) for p, s in descriptions(data) if FORBIDDEN.search(s)]
    for path, text in found:
        print(f"{path}: {text!r} contains {FORBIDDEN.search(text).group(0)!r}")
    checked = sum(1 for _ in descriptions(data))
    print(f"Checked {checked} App Intents description strings in {metadata}; {len(found)} rejected.")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
