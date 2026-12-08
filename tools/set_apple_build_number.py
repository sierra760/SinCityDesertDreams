#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Show or raise the build number of the Apple exports.

Usage: python3 tools/set_apple_build_number.py            show it
       python3 tools/set_apple_build_number.py 7          set it to 7
       python3 tools/set_apple_build_number.py --next     add one

The build number is CFBundleVersion: the `application/version` option of the
macOS, macOS App Store and iOS presets in game/export_presets.cfg. It is a
whole number, the same in all three, and separate from the version players see
(`config/version` in game/project.godot, which the presets' blank
`application/short_version` falls back to).

App Store Connect and TestFlight take each build number once, and a Mac build
number must be higher than every earlier upload. Raise it before every export
that will be uploaded, including a second upload of the same version. Close
the Godot editor first, or reopen the project afterwards, so the editor does
not write the old value back.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = ROOT / "game" / "export_presets.cfg"
PLATFORMS = ('"macOS"', '"iOS"')
KEY = "application/version"


def build_lines(text: str) -> list[tuple[str, re.Match[str]]]:
    """The build-number line of every Apple preset, with the preset's name."""
    found = []
    for header in re.finditer(r"(?m)^\[preset\.(\d+)\]\s*$", text):
        end = text.find("\n[", header.end())
        body = text[header.end():end if end >= 0 else len(text)]
        platform = re.search(r"(?m)^platform=(.*)$", body)
        if platform is None or platform.group(1).strip() not in PLATFORMS:
            continue
        name = re.search(r'(?m)^name="(.*)"\s*$', body)
        options = re.search(r"(?m)^\[preset\." + header.group(1) + r"\.options\]\s*$", text)
        if name is None or options is None:
            raise ValueError(f"preset.{header.group(1)} has no name or no options section")
        stop = text.find("\n[", options.end())
        lines = list(re.compile(r"(?m)^" + re.escape(KEY) + r'="(.*)"\s*$').finditer(
            text, options.end(), stop if stop >= 0 else len(text)))
        if len(lines) != 1:
            raise ValueError(f"{name.group(1)}: expected one {KEY} option, found {len(lines)}")
        found.append((name.group(1), lines[0]))
    if not found:
        raise ValueError("no macOS or iOS export preset")
    return found


def current(text: str) -> dict[str, str]:
    return {name: match.group(1) for name, match in build_lines(text)}


def highest(values: dict[str, str]) -> int:
    return max((int(value) for value in values.values() if value.isdigit()), default=0)


def with_build(text: str, build: int) -> str:
    if build < 1:
        raise ValueError("the build number is a whole number, 1 or higher")
    before = highest(current(text))
    if build <= before:
        raise ValueError(f"the build number must go up: it is {before} now")
    for _name, match in reversed(build_lines(text)):
        text = text[:match.start(1)] + str(build) + text[match.end(1):]
    return text


def main(argv: list[str]) -> int:
    path = DEFAULT
    if len(argv) >= 2 and argv[0] == "--presets":
        path, argv = Path(argv[1]), argv[2:]
    if len(argv) > 1 or (argv and argv[0] in ("-h", "--help")):
        print(__doc__)
        return 0 if argv and argv[0] in ("-h", "--help") else 2
    try:
        with path.open(encoding="utf-8", newline="") as handle:
            text = handle.read()
        values = current(text)
        if not argv:
            for name, value in values.items():
                print(f"{name}: build {value or '(blank: falls back to the version)'}")
            if len(set(values.values())) != 1 or highest(values) < 1:
                print("The Apple presets must share one whole build number. Set it with this tool.", file=sys.stderr)
                return 1
            return 0
        if argv[0] != "--next" and not argv[0].isdigit():
            raise ValueError(f"not a whole number: {argv[0]}")
        build = highest(values) + 1 if argv[0] == "--next" else int(argv[0])
        updated = with_build(text, build)
        path.write_text(updated, encoding="utf-8", newline="")
    except (OSError, ValueError) as exc:
        print(f"{path}: {exc}", file=sys.stderr)
        return 1
    print(f"{path}: build {build} for " + ", ".join(values))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
