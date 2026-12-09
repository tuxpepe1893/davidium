#!/usr/bin/env python3

# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Export davidium's editable SVG into the icon formats the build uses.

Requires Python 3, Pillow, and rsvg-convert (librsvg). No network access.
Pillow and librsvg are not part of the CI or build images: install them on the
machine that regenerates the icons.

Writes resources/branding/linux/hicolor (PNG sizes and the scalable SVG) and
preview.png. davidium is built for Linux only.
"""

import argparse
import io
import shutil
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image, ImageDraw # pylint: disable=import-error

ROOT = Path(__file__).resolve().parents[1]
BRANDING = ROOT / 'resources' / 'branding'
HICOLOR = BRANDING / 'linux' / 'hicolor'
SIZES = (16, 20, 22, 24, 32, 40, 48, 64, 96, 128, 192, 256, 512, 1024)


def render(svg, size):
    """Rasterizes SVG bytes to a size x size RGBA image."""
    command = ['rsvg-convert', '--width', str(size), '--height', str(size)]
    result = subprocess.run(command, input=svg, check=True, stdout=subprocess.PIPE)
    return Image.open(io.BytesIO(result.stdout)).convert('RGBA')


def _contact_sheet(source):
    """A compact sheet that makes transparency and small-size legibility reviewable."""
    sheet = Image.new('RGB', (600, 700), '#E7EDF5')
    draw = ImageDraw.Draw(sheet)
    left = 40
    draw.text((left, 24), 'LINUX / GNOME / KDE', fill='#102B50')
    large = render(source, 440)
    sheet.paste(large, (left + 40, 70), large)
    cursor = left + 30
    for size in (16, 24, 32, 48, 64, 128):
        icon = render(source, size)
        sheet.paste(icon, (cursor, 540), icon)
        draw.text((cursor, 545 + size), str(size), fill='#102B50')
        cursor += size + 20
    sheet.save(BRANDING / 'preview.png')


def generate():
    """Renders every icon from source/davidium.svg and verifies the result."""
    if not shutil.which('rsvg-convert'):
        raise SystemExit('Install librsvg to provide rsvg-convert.')
    source = (BRANDING / 'source' / 'davidium.svg').read_bytes()
    (HICOLOR / 'scalable' / 'apps').mkdir(parents=True, exist_ok=True)
    for size in SIZES:
        target = HICOLOR / f'{size}x{size}' / 'apps'
        target.mkdir(parents=True, exist_ok=True)
        render(source, size).save(target / 'davidium.png')
    shutil.copyfile(BRANDING / 'source' / 'davidium.svg',
                    HICOLOR / 'scalable' / 'apps' / 'davidium.svg')
    _contact_sheet(source)
    verify()


def verify():
    """Checks the exported files: sizes and transparent corners."""
    ET.parse(BRANDING / 'source' / 'davidium.svg')
    for size in SIZES:
        with Image.open(HICOLOR / f'{size}x{size}' / 'apps' / 'davidium.png') as image:
            path = image.filename
            assert image.size == (size, size), path
            assert image.mode == 'RGBA', path
            assert image.getpixel((0, 0))[3] == 0, path
    print(f'Verified: SVG and {len(SIZES)} transparent PNGs.')


def main():
    """CLI entrypoint"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify',
                        action='store_true',
                        help='Check existing exports without regenerating')
    args = parser.parse_args()
    if args.verify:
        verify()
    else:
        generate()


if __name__ == '__main__':
    main()
