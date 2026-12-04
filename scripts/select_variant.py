#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Switch or verify the active Tiny Tapeout chip variant (alpha vs alpha-lite)."""

from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VARIANTS_DIR = ROOT / "variants"
VARIANT_NAMES = ("alpha-lite", "alpha")
FILES = (
    ("info.yaml", ROOT / "info.yaml"),
    ("config.json", ROOT / "src" / "config.json"),
    ("timing.sdc", ROOT / "src" / "timing.sdc"),
    ("info.md", ROOT / "docs" / "info.md"),
)


def matching_variant() -> tuple[str | None, dict[str, list[str]]]:
    """Return matching variant name (or None) plus per-variant mismatched targets."""
    mismatches: dict[str, list[str]] = {}
    for name in VARIANT_NAMES:
        vdir = VARIANTS_DIR / name
        bad: list[str] = []
        for src_name, dst_path in FILES:
            src_path = vdir / src_name
            if not src_path.is_file() or not dst_path.is_file():
                bad.append(str(dst_path.relative_to(ROOT)))
            elif src_path.read_bytes() != dst_path.read_bytes():
                bad.append(str(dst_path.relative_to(ROOT)))
        mismatches[name] = bad
        if not bad:
            return name, mismatches
    return None, mismatches


def select_variant(name: str) -> None:
    """Copy the 4 variant configuration files into their active repository locations."""
    vdir = VARIANTS_DIR / name
    if not vdir.is_dir():
        raise SystemExit(f"Unknown variant {name!r}: expected {vdir}")
    for src_name, dst_path in FILES:
        shutil.copyfile(vdir / src_name, dst_path)
    print(f"Selected variant: {name}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("variant", nargs="?", choices=VARIANT_NAMES, help="Activate variant files at repo root")
    group.add_argument("--show", action="store_true", help="Print the currently active variant")
    group.add_argument("--check", action="store_true", help="Verify active files match one variant cleanly")
    args = parser.parse_args()

    if args.show or args.check:
        active, mismatches = matching_variant()
        if active is not None:
            print(active)
            return 0
        print("Active root files do not match any variant cleanly:", file=sys.stderr)
        for name, bad in mismatches.items():
            print(f"  {name}: differs in {', '.join(bad)}", file=sys.stderr)
        return 1

    select_variant(args.variant)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
