#!/usr/bin/env python3
"""Refuse an Android core that was not built with every patch beside it.

    python3 -I tool/core_patches.py [android/core]

A full build (android/core/build.sh) writes one line into checksums.txt for
each patch it applied, patches/*.patch and patches/psiphon-quic-go/*.patch:

    # Patch:              xray-autoselect.patch sha256 <sha256 of the file>

The app links the committed .aar, but Windows, the router and iOS build the
core from the patches in the tree. So a patch that was added or changed
without a new build reaches those platforms and not Android. This compares
the Patch lines with the files and lists every difference.

tool/core_vulncheck.sh runs it before its scan, and tool/release.sh runs
that before it tags a release.

Exit status: 0 when each patch is listed with its own sha256 and every
Patch line names a patch that is there, 1 otherwise. Standard library only.
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

PATCH_LINE = re.compile(r"^# Patch:\s+(\S+) sha256 ([0-9a-f]{64})\s*$")
FOLDERS = ("patches", "patches/psiphon-quic-go")


def listed(checksums: Path) -> dict[str, str]:
    """The patches checksums.txt names, each with its sha256."""
    found: dict[str, str] = {}
    for line in checksums.read_text().splitlines():
        m = PATCH_LINE.match(line)
        if m:
            found[m.group(1)] = m.group(2)
    return found


def present(core: Path) -> dict[str, str]:
    """The patches in the tree, named as build.sh names them, each with its sha256."""
    found: dict[str, str] = {}
    for folder in FOLDERS:
        for p in sorted((core / folder).glob("*.patch")):
            name = str(p.relative_to(core / "patches"))
            found[name] = hashlib.sha256(p.read_bytes()).hexdigest()
    return found


def problems(core: Path) -> list[str]:
    checksums = core / "checksums.txt"
    if not checksums.is_file():
        return [f"{checksums} is missing"]
    have, built = present(core), listed(checksums)
    out = []
    for name, sha in have.items():
        if name not in built:
            out.append(f"{name} is not in checksums.txt: the core was built without it")
        elif built[name] != sha:
            out.append(f"{name} changed after the core was built (sha256 {sha}, checksums.txt has {built[name]})")
    for name in built:
        if name not in have:
            out.append(f"checksums.txt lists {name}, which is not in patches/")
    return out


def main(argv: list[str]) -> int:
    if len(argv) > 2:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    core = Path(argv[1]) if len(argv) == 2 else Path(__file__).resolve().parent.parent / "android" / "core"
    found = problems(core)
    if not found:
        return 0
    for p in found:
        print(f"error: {p}", file=sys.stderr)
    print(
        "The committed .aar does not match the patches in the tree. Build the core\n"
        "again with android/core/build-in-linux.sh after the last change to a patch,\n"
        "and commit the .aar with checksums.txt.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
