#!/usr/bin/env python3
"""Export Davidium's editable SVG into native desktop icon formats.

Requires Python 3, Pillow, and rsvg-convert (librsvg). No network access.
"""

import argparse
import io
from pathlib import Path
import shutil
import subprocess
import xml.etree.ElementTree as ET

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]
BRANDING = ROOT / 'resources' / 'branding'
SIZES = (16, 20, 22, 24, 32, 40, 48, 64, 96, 128, 192, 256, 512, 1024)


def render(svg, size):
    result = subprocess.run(
        ['rsvg-convert', '--width', str(size), '--height', str(size)],
        input=svg, check=True, stdout=subprocess.PIPE)
    return Image.open(io.BytesIO(result.stdout)).convert('RGBA')


def generate():
    if not shutil.which('rsvg-convert'):
        raise SystemExit('Install librsvg to provide rsvg-convert (macOS: brew install librsvg).')
    source = (BRANDING / 'source' / 'davidium.svg').read_bytes()
    for folder in ('universal', 'macos', 'windows', 'linux/hicolor/scalable/apps'):
        (BRANDING / folder).mkdir(parents=True, exist_ok=True)
    for size in SIZES:
        image = render(source, size)
        image.save(BRANDING / 'universal' / f'davidium-{size}.png')
        target = BRANDING / 'linux' / 'hicolor' / f'{size}x{size}' / 'apps'
        target.mkdir(parents=True, exist_ok=True)
        image.save(target / 'davidium.png')
    shutil.copyfile(BRANDING / 'source' / 'davidium.svg',
                    BRANDING / 'linux/hicolor/scalable/apps/davidium.svg')
    # Supply individually rasterized small frames rather than shrinking the ICO master.
    frames = [render(source, n) for n in (16, 20, 24, 32, 40, 48, 64, 128, 256)]
    frames[-1].save(BRANDING / 'windows' / 'davidium.ico', format='ICO',
                    sizes=[im.size for im in frames], append_images=frames[:-1])
    # macOS dock artwork uses a padded rounded-square plate.
    mac_svg = (b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" fill="none">'
               b'<rect x="64" y="64" width="896" height="896" rx="200" fill="#102B50"/>'
               b'<g transform="translate(128 128) scale(3)">' +
               source[source.index(b'>') + 1:source.rindex(b'</svg>')] + b'</g></svg>')
    (BRANDING / 'macos' / 'davidium.svg').write_bytes(mac_svg)
    mac = render(mac_svg, 1024)
    mac.save(BRANDING / 'macos' / 'davidium.png')
    mac.save(BRANDING / 'macos' / 'davidium.icns', format='ICNS')
    iconset = BRANDING / 'macos' / 'davidium.iconset'
    iconset.mkdir(exist_ok=True)
    for point_size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            suffix = '@2x' if scale == 2 else ''
            render(mac_svg, point_size * scale).save(
                iconset / f'icon_{point_size}x{point_size}{suffix}.png')
    # A compact contact sheet makes transparency and small-size legibility reviewable.
    sheet = Image.new('RGB', (1200, 700), '#E7EDF5')
    draw = ImageDraw.Draw(sheet)
    for x, label, svg in ((40, 'UNIVERSAL / WINDOWS / GNOME / KDE', source),
                           (620, 'MACOS', mac_svg)):
        draw.text((x, 24), label, fill='#102B50')
        sheet.paste(render(svg, 440), (x + 40, 70), render(svg, 440))
        cursor = x + 30
        for size in (16, 24, 32, 48, 64, 128):
            icon = render(svg, size)
            sheet.paste(icon, (cursor, 540), icon)
            draw.text((cursor, 545 + size), str(size), fill='#102B50')
            cursor += size + 20
    sheet.save(BRANDING / 'preview.png')
    verify()


def verify():
    ET.parse(BRANDING / 'source' / 'davidium.svg')
    for size in SIZES:
        for path in (BRANDING / 'universal' / f'davidium-{size}.png',
                     BRANDING / 'linux/hicolor' / f'{size}x{size}/apps/davidium.png'):
            with Image.open(path) as image:
                assert image.size == (size, size), path
                assert image.mode == 'RGBA', path
                assert image.getpixel((0, 0))[3] == 0, path
    with Image.open(BRANDING / 'windows/davidium.ico') as image:
        assert image.ico.sizes() == {(n, n) for n in (16, 20, 24, 32, 40, 48, 64, 128, 256)}
    with Image.open(BRANDING / 'macos/davidium.icns') as image:
        sizes = image.info['sizes']
        assert (512, 512, 2) in sizes
        for size in sizes:
            decoded = image.icns.getimage(size)
            assert decoded.size == (size[0] * size[2], size[1] * size[2])
    print('Verified: SVG, 28 transparent PNGs, 9 ICO frames, all ICNS frames, macOS iconset.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify', action='store_true', help='Check existing exports without regenerating')
    args = parser.parse_args()
    verify() if args.verify else generate()
