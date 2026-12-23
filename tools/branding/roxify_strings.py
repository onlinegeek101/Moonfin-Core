#!/usr/bin/env python3
"""Rebrand user-visible strings from Moonfin to Roxy.

Rewrites the ARB sources and the generated app_localizations*.dart files in
place, so no `flutter gen-l10n` run (and its unrelated churn) is needed.
Safe to re-run after merging upstream: it only touches the word "Moonfin"
standing on its own, and leaves alone lines that name things that really are
called Moonfin (the server plugin, upstream URLs, the Downloads folder).
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
L10N = ROOT / "lib" / "l10n"

WORD = re.compile(r"(?<![\w/-])Moonfin(?![\w-])")
KEEP = (
    "github.com",
    "Moonfin-Client",
    "Moonfin plugin",
    "Downloads/Moonfin",
    "moonfin.app",
)


def roxify(text: str) -> tuple[str, int]:
    out, count = [], 0
    for line in text.splitlines(keepends=True):
        if any(k in line for k in KEEP):
            out.append(line)
            continue
        new, n = WORD.subn("Roxy", line)
        count += n
        out.append(new)
    return "".join(out), count


def main() -> int:
    total = 0
    files = sorted(L10N.glob("*.arb")) + sorted(L10N.glob("app_localizations*.dart"))
    for path in files:
        old = path.read_text(encoding="utf-8")
        new, n = roxify(old)
        if n:
            path.write_text(new, encoding="utf-8")
            total += n
    print(f"roxify: {total} replacements in {len(files)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
