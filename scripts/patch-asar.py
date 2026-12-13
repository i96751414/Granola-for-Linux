#!/usr/bin/env python3
"""Byte-level patches to Granola's app.asar.

Usage: patch-asar.py <path/to/app.asar>

An .asar is a header that records every file's offset and size, followed by
the file contents. Each replacement is therefore padded with spaces to exactly
the length of the text it replaces, so no offset moves. Stock Electron does not
verify asar integrity on Linux, so an in-place edit is safe.

To add a patch, append to PATCHES. A patch fails the install when none of its
patterns match, since that means Granola's bundler output changed and the
result would be a broken app, not an unpatched one.
"""

import pathlib
import sys

PATCHES = [
    {
        # api.granola.ai answers 500 Internal Server Error to any request
        # carrying platform=linux, including the sign-in URL, so login is
        # impossible without this. The app maps darwin->macOS and
        # win32->Windows and passes anything else through verbatim; rewrite
        # that fallback so Linux reports Windows.
        "name": "platform fallback",
        "patterns": [
            b"?`Windows`:window.electron.platform",
            b"?`Windows`:process.platform",
        ],
        "replacement": b"?`Windows`:`Windows`",
    },
]


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__.strip().splitlines()[2])
    path = pathlib.Path(sys.argv[1])
    data = path.read_bytes()

    for patch in PATCHES:
        total = 0
        for pattern in patch["patterns"]:
            replacement = patch["replacement"]
            if len(replacement) > len(pattern):
                sys.exit(f"{patch['name']}: replacement is longer than {pattern!r}")
            total += data.count(pattern)
            data = data.replace(pattern, replacement.ljust(len(pattern)))
        if total == 0:
            sys.exit(f"no {patch['name']} found. Granola's bundler output may have changed")
        print(f"    rewrote {total} {patch['name']}(s)")

    path.write_bytes(data)


if __name__ == "__main__":
    main()
