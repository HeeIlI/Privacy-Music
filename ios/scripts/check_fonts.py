#!/usr/bin/env python3
"""One type scale on every screen (PT in PhoneDesign.swift): fail on fonts that drift away from it.

A line that has to stay as it is carries the comment `fonts-ok` with the reason.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / "PrivacyMusic"
ALWAYS = re.compile(r"fontWidth\(|design: \.rounded|weight: \.heavy|\.weight\(\.heavy\)")
SECTION = re.compile(r"\.font\(\.title3(\.bold\(\)|\.weight\(\.bold\))\)")


def main() -> int:
    bad = []
    for path in sorted(ROOT.rglob("*.swift")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if "fonts-ok" in line:
                continue
            # An SF Symbol sized with .title3 is an icon, not a section title; PT itself defines the style.
            section = SECTION.search(line) and "Image(systemName:" not in line and path.name != "PhoneDesign.swift"
            if ALWAYS.search(line) or section:
                bad.append(f"{path.relative_to(ROOT.parent)}:{number}: {line.strip()}")
    for entry in bad:
        print(entry)
    if bad:
        print(f"check_fonts: {len(bad)} line(s) outside the type scale; use PT.* from PhoneDesign.swift")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
