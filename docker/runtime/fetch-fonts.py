#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Downloads the font set of Tor Browser 16.0 for the Docker image.

The list is the one the Flatpak already uses, so both builds ship the same fonts:
the `fonts` module of flatpak/io.github.tuxpepe1893.Davidium.yml, whose file
sources (URL and SHA-256) are listed there and in flatpak/fonts/noto-sources.json
(written by flatpak/tools/gen-noto-sources.py). Every download is checked against
its SHA-256 and the build stops on a mismatch.

Font files (.ttf, .otf) go to --fonts-dir; license texts (the sources that have a
dest-filename ending in .txt) go to --licenses-dir. Sources that are local files
(fonts.conf) are skipped: the Dockerfile installs that file itself.

  fetch-fonts.py --manifest flatpak/io.github.tuxpepe1893.Davidium.yml \\
      --fonts-dir /out/fonts --licenses-dir /out/licenses
"""

import argparse
import hashlib
import json
import pathlib
import sys
import time
import urllib.request

import yaml  # python3-yaml; the Dockerfile installs it in the font stage only.

FONT_SUFFIXES = ('.ttf', '.otf')
ATTEMPTS = 4


def font_sources(manifest_path):
    """The file sources (dicts with url, sha256 and maybe dest-filename) of the fonts module."""
    manifest = yaml.safe_load(manifest_path.read_text(encoding='utf-8'))
    modules = [m for m in manifest['modules'] if isinstance(m, dict) and m.get('name') == 'fonts']
    if len(modules) != 1:
        sys.exit('error: the manifest has no single module named "fonts"')
    sources = []
    for source in modules[0]['sources']:
        if isinstance(source, str):
            # A JSON file of sources, relative to the manifest.
            listed = json.loads((manifest_path.parent / source).read_text(encoding='utf-8'))
            sources.extend(listed)
        elif isinstance(source, dict):
            sources.append(source)
    return [s for s in sources if s.get('type') == 'file' and 'url' in s]


def download(url, sha256):
    """Returns the bytes of url after checking their SHA-256 (retries on network errors)."""
    for attempt in range(1, ATTEMPTS + 1):
        try:
            with urllib.request.urlopen(url, timeout=120) as response:  # nosec: HTTPS only
                data = response.read()
        except OSError as error:
            if attempt == ATTEMPTS:
                sys.exit(f'error: {url}: {error}')
            time.sleep(2 * attempt)
            continue
        actual = hashlib.sha256(data).hexdigest()
        if actual != sha256:
            sys.exit(f'error: {url}: SHA-256 is {actual}, the manifest says {sha256}')
        return data
    raise AssertionError('unreachable')


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n', maxsplit=1)[0])
    parser.add_argument('--manifest', required=True, type=pathlib.Path)
    parser.add_argument('--fonts-dir', required=True, type=pathlib.Path)
    parser.add_argument('--licenses-dir', required=True, type=pathlib.Path)
    args = parser.parse_args()

    args.fonts_dir.mkdir(parents=True, exist_ok=True)
    args.licenses_dir.mkdir(parents=True, exist_ok=True)
    fonts = 0
    licenses = 0
    for source in font_sources(args.manifest):
        url = source['url']
        if not url.startswith('https://'):
            sys.exit(f'error: {url} is not an https URL')
        name = source.get('dest-filename') or url.rsplit('/', 1)[-1]
        if name.lower().endswith(FONT_SUFFIXES):
            target = args.fonts_dir / name
            fonts += 1
        elif name.lower().endswith('.txt'):
            target = args.licenses_dir / name
            licenses += 1
        else:
            sys.exit(f'error: do not know where to put {name}')
        target.write_bytes(download(url, source['sha256']))
        target.chmod(0o644)
    if fonts == 0 or licenses == 0:
        sys.exit('error: no fonts or no license texts found in the manifest')
    print(f'fetched {fonts} font files and {licenses} license texts')


if __name__ == '__main__':
    main()
