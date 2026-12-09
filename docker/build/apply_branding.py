#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Replaces Chromium's app icons with davidium's (resources/branding).

Usage: apply_branding.py CHROMIUM_SRC [BRANDING_DIR]

Binary files cannot be carried in the text patches under patches/, so the build
copies them over the source tree after the patches are applied. macOS also needs
patches/davidium/branding-use-app-icns.patch, which makes the app use app.icns
instead of Chromium's prebuilt icon catalog.
"""

import re
import shutil
import sys
from pathlib import Path


def plan(src, branding):
    """[(source, destination)] for every icon the build replaces."""
    theme = src / 'chrome' / 'app' / 'theme' / 'chromium'
    pairs = [
        (branding / 'macos' / 'davidium.icns', theme / 'mac' / 'app.icns'),
        (branding / 'windows' / 'davidium.ico', theme / 'win' / 'chromium.ico'),
    ]

    # Linux and cross-platform window icons: product_logo_<size>.png, taken from the
    # hicolor icon set. The "_mono" ones are single-colour tray icons and stay as they are.
    for folder in (theme, theme / 'linux'):
        for png in sorted(folder.glob('product_logo_*.png')):
            match = re.fullmatch(r'product_logo_(\d+)\.png', png.name)
            if not match:
                continue
            size = match.group(1)
            replacement = branding / 'linux' / 'hicolor' / f'{size}x{size}' / 'apps' / 'davidium.png'
            if replacement.is_file():
                pairs.append((replacement, png))
    return pairs


def destinations(src, branding):
    """The files of the source tree (relative to it) that apply() overwrites. The build keeps
    pristine copies of these, with the files the patches change, to update a tree in place."""
    return [destination.relative_to(src) for _, destination in plan(src, branding)]


def apply(src, branding):
    copied = []
    for source, destination in plan(src, branding):
        if not source.is_file():
            raise SystemExit(f'missing branding file {source}')
        if not destination.is_file():
            raise SystemExit(f'Chromium has no {destination} to replace')
        shutil.copyfile(source, destination)
        copied.append(destination.relative_to(src))
    return copied


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    src = Path(sys.argv[1])
    branding = Path(sys.argv[2]) if len(sys.argv) == 3 else Path(__file__).resolve().parents[2] / 'resources' / 'branding'
    for path in apply(src, branding):
        print(f'branding: {path}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
