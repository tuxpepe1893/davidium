#!/usr/bin/env python3

# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Export davidium's editable SVG into the icon formats the build uses.

Requires Python 3, Pillow, and rsvg-convert (librsvg). No network access.
Pillow and librsvg are not part of the CI or build images: install them on the
machine that regenerates the icons.

Writes resources/branding/linux/hicolor (PNG sizes and the scalable SVG),
windows/davidium.ico, macos/davidium.icns and preview.png.
"""

import argparse
import io
import shutil
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image, ImageDraw  # pylint: disable=import-error

ROOT = Path(__file__).resolve().parents[1]
BRANDING = ROOT / 'resources' / 'branding'
HICOLOR = BRANDING / 'linux' / 'hicolor'
SIZES = (16, 20, 22, 24, 32, 40, 48, 64, 96, 128, 192, 256, 512, 1024)
ICO_SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)


def render(svg, size):
    """Rasterizes SVG bytes to a size x size RGBA image."""
    result = subprocess.run(['rsvg-convert', '--width',
                             str(size), '--height',
                             str(size)],
                            input=svg,
                            check=True,
                            stdout=subprocess.PIPE)
    return Image.open(io.BytesIO(result.stdout)).convert('RGBA')


def _macos_svg(source):
    """The emblem inset into a navy rounded-square plate, as the macOS dock expects."""
    return (b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" fill="none">'
            b'<rect x="64" y="64" width="896" height="896" rx="200" fill="#102B50"/>'
            b'<g transform="translate(128 128) scale(3)">' +
            source[source.index(b'>') + 1:source.rindex(b'</svg>')] + b'</g></svg>')


def _contact_sheet(source, mac_svg):
    """A compact sheet that makes transparency and small-size legibility reviewable."""
    sheet = Image.new('RGB', (1200, 700), '#E7EDF5')
    draw = ImageDraw.Draw(sheet)
    columns = ((40, 'LINUX / WINDOWS / GNOME / KDE', source), (620, 'MACOS', mac_svg))
    for left, label, svg in columns:
        draw.text((left, 24), label, fill='#102B50')
        large = render(svg, 440)
        sheet.paste(large, (left + 40, 70), large)
        cursor = left + 30
        for size in (16, 24, 32, 48, 64, 128):
            icon = render(svg, size)
            sheet.paste(icon, (cursor, 540), icon)
            draw.text((cursor, 545 + size), str(size), fill='#102B50')
            cursor += size + 20
    sheet.save(BRANDING / 'preview.png')


def generate():
    """Renders every icon from source/davidium.svg and verifies the result."""
    if not shutil.which('rsvg-convert'):
        raise SystemExit('Install librsvg to provide rsvg-convert (macOS: brew install librsvg).')
    source = (BRANDING / 'source' / 'davidium.svg').read_bytes()
    for folder in ('macos', 'windows', 'linux/hicolor/scalable/apps'):
        (BRANDING / folder).mkdir(parents=True, exist_ok=True)
    for size in SIZES:
        target = HICOLOR / f'{size}x{size}' / 'apps'
        target.mkdir(parents=True, exist_ok=True)
        render(source, size).save(target / 'davidium.png')
    shutil.copyfile(BRANDING / 'source' / 'davidium.svg',
                    HICOLOR / 'scalable' / 'apps' / 'davidium.svg')
    # Supply individually rasterized small frames rather than shrinking the ICO master.
    frames = [render(source, n) for n in ICO_SIZES]
    frames[-1].save(BRANDING / 'windows' / 'davidium.ico',
                    format='ICO',
                    sizes=[im.size for im in frames],
                    append_images=frames[:-1])
    mac_svg = _macos_svg(source)
    render(mac_svg, 1024).save(BRANDING / 'macos' / 'davidium.icns', format='ICNS')
    _contact_sheet(source, mac_svg)
    verify()


def verify():
    """Checks the exported files: sizes, transparent corners, ICO and ICNS frames."""
    ET.parse(BRANDING / 'source' / 'davidium.svg')
    for size in SIZES:
        with Image.open(HICOLOR / f'{size}x{size}' / 'apps' / 'davidium.png') as image:
            path = image.filename
            assert image.size == (size, size), path
            assert image.mode == 'RGBA', path
            assert image.getpixel((0, 0))[3] == 0, path
    with Image.open(BRANDING / 'windows' / 'davidium.ico') as image:
        assert image.ico.sizes() == {(n, n) for n in ICO_SIZES}
    with Image.open(BRANDING / 'macos' / 'davidium.icns') as image:
        sizes = image.info['sizes']
        assert (512, 512, 2) in sizes
        for size in sizes:
            decoded = image.icns.getimage(size)
            assert decoded.size == (size[0] * size[2], size[1] * size[2])
    print(f'Verified: SVG, {len(SIZES)} transparent PNGs, {len(ICO_SIZES)} ICO frames, '
          'all ICNS frames.')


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
