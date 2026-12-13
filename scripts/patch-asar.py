#!/usr/bin/env python3
"""Byte-level patches to Granola's app.asar.

Usage: patch-asar.py <path/to/app.asar>

An .asar is a header that records every file's offset and size, followed by
the file contents. Each replacement is therefore padded with spaces to exactly
the length of the text it replaces, so no offset moves. Stock Electron does not
verify asar integrity on Linux, so an in-place edit is safe.

Each patch fails the install rather than leave a half-patched app: when it
finds nothing to patch, or code it does not recognise. Running this twice on
the same file is safe.
"""

import re
import sys
from pathlib import Path

# A JS fallback that passes a value through: an identifier or property chain
# such as `process.platform`, optionally followed by `?? <literal>`.
PASS_THROUGH = re.compile(
    rb"[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)*"
    rb"(?:\s*\?\?\s*(?:`[^`]*`|\"[^\"]*\"|'[^']*'|null|void 0))?"
)
# A fixed fallback such as `null` or `"unknown"`, which does not leak the real
# platform and is left alone.
LITERAL = re.compile(rb"(?:`[^`]*`|\"[^\"]*\"|'[^']*'|null|undefined|void 0)")


def platform_label(data: bytes) -> tuple[bytes, str]:
    """Make the app report its platform as Windows to Granola's servers.

    api.granola.ai answers 500 Internal Server Error to any request carrying
    platform=linux, including the sign-in URL, so login is impossible without
    this. Granola maps the OS name everywhere with the same shape:

        p === "darwin" ? "macOS" : p === "win32" ? "Windows" : <fallback>

    in minified (backticks, no spaces) and formatted (double quotes, spaces)
    code alike. A fallback that passes the raw platform through, such as
    `window.electron.platform` or `e ?? "unknown"`, becomes "Windows".

    A literal fallback such as `null` is left alone on purpose: those mappings
    gate Windows- and macOS-only features (meeting-app automation, for
    example), and "Windows" would switch them on. Code checking
    process.platform directly is never touched either, so the app still runs
    its Linux code paths.

    Any other fallback fails the install: Granola changed how it writes this,
    and a person should decide whether it leaks the platform.
    """
    site = re.compile(rb"""===\s*([`"'])win32\1\s*\?\s*\1Windows\1\s*:\s*""")
    out = bytearray(data)
    patched = already = kept = 0
    for m in site.finditer(data):
        quote = m.group(1)
        label = quote + b"Windows" + quote
        start = m.end()
        nxt = data[start:start + 200]

        if nxt.startswith(label) and re.match(rb"\s*[,;)}\]\n]", nxt[len(label):]):
            already += 1  # an earlier run already patched this site
            continue
        lit = LITERAL.match(nxt)
        if lit and re.match(rb"\s*[,;)}\]\n]", nxt[lit.end():]):
            kept += 1
            continue
        ex = PASS_THROUGH.match(nxt)
        # The expression must end there: `a.b(c)` or `a[b]` is not a plain read.
        if not ex or not re.match(rb"\s*[,;)}\]\n]", nxt[ex.end():]):
            context = data[max(0, m.start() - 60):start + 60].decode("utf-8", "replace")
            raise SystemExit(f"unrecognised platform fallback, check by hand:\n    ...{context}...")
        if ex.end() < len(label):
            raise SystemExit(f"platform fallback {ex.group().decode()!r} is too short to replace in place")
        out[start:start + ex.end()] = label.ljust(ex.end())
        patched += 1

    if patched + already == 0:
        raise SystemExit("no platform mapping found to patch. Granola's bundler output may have changed")
    return bytes(out), (
        f"reported platform: {patched} site(s) patched, {already} already patched, "
        f"{kept} feature gate(s) left alone"
    )


PATCHES = [platform_label]


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit("usage: patch-asar.py <path/to/app.asar>")
    path = Path(sys.argv[1])
    data = path.read_bytes()
    size = len(data)
    for patch in PATCHES:
        data, summary = patch(data)
        print(f"    {summary}")
    assert len(data) == size, "a patch changed the file size"
    path.write_bytes(data)


if __name__ == "__main__":
    main()
