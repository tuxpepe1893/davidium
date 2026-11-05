#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Downloads the bundled browser extensions, checks their SHA-256, unpacks them and
applies davidium's patches.

Output layout (what the browser expects next to its executable):

    <out>/noscript/        NoScript, set up like Tor Browser
    <out>/ubol/            uBlock Origin Lite, complete filtering by default

Each directory gets a ".davidium-bundle-id" file. The browser copies the
extension into the profile and replaces the copy when this id changes.

The patches under docker/components/patches change GPL-licensed programs, so
they are GPL-licensed too (see NOTICE).
"""

import argparse
import hashlib
import shutil
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent

# env prefix -> (output directory, patch file)
COMPONENTS = {
    'NOSCRIPT': ('noscript', 'noscript-davidium-security-level.patch'),
    'UBOL': ('ubol', 'ubol-complete-filtering.patch'),
}


def read_env(path):
    """Parses KEY=VALUE lines, ignoring comments and blanks."""
    values = {}
    for line in Path(path).read_text(encoding='utf-8').splitlines():
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        key, _, value = line.partition('=')
        values[key.strip()] = value.strip()
    return values


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def download(url, destination):
    if not url.startswith('https://'):
        raise SystemExit(f'refusing to download from a non-HTTPS URL: {url}')
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_suffix(destination.suffix + '.part')
    with urllib.request.urlopen(url, timeout=60) as response, open(temporary, 'wb') as handle:
        shutil.copyfileobj(response, handle)
    temporary.replace(destination)


def safe_extract(archive, destination):
    """Extracts a zip, refusing entries that would land outside destination."""
    root = destination.resolve()
    with zipfile.ZipFile(archive) as bundle:
        for member in bundle.infolist():
            target = (destination / member.filename).resolve()
            if root != target and root not in target.parents:
                raise SystemExit(f'unsafe path in {archive}: {member.filename}')
        bundle.extractall(destination)


def apply_patch(directory, patch):
    subprocess.run(['patch', '-p1', '--forward', '--batch', '-d',
                    str(directory), '-i', str(patch)],
                   check=True,
                   stdout=subprocess.DEVNULL)


def build(env, out_dir, cache_dir, patches_dir):
    out_dir.mkdir(parents=True, exist_ok=True)
    for prefix, (name, patch_name) in COMPONENTS.items():
        url, expected = env[f'{prefix}_URL'], env[f'{prefix}_SHA256'].lower()
        archive = cache_dir / url.rsplit('/', 1)[1]
        if not archive.exists() or sha256_of(archive) != expected:
            print(f'downloading {url}')
            download(url, archive)
        actual = sha256_of(archive)
        if actual != expected:
            archive.unlink()
            raise SystemExit(f'{name}: checksum mismatch\n  expected {expected}\n  got      {actual}')

        target = out_dir / name
        if target.exists():
            shutil.rmtree(target)
        safe_extract(archive, target)
        patch = patches_dir / patch_name
        apply_patch(target, patch)

        # The id changes when either the upstream archive or our patch does.
        bundle_id = hashlib.sha256(
            (expected + sha256_of(patch)).encode()).hexdigest()
        (target / '.davidium-bundle-id').write_text(bundle_id, encoding='utf-8')
        if not any((target / n).exists() for n in ('LICENSE', 'LICENSE.txt')):
            raise SystemExit(f'{name}: upstream license file is missing')
        print(f'{name} {env[prefix + "_VERSION"]} ready in {target}')


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--env', type=Path, default=HERE.parent / 'components.env')
    parser.add_argument('--patches', type=Path, default=HERE / 'patches')
    parser.add_argument('--cache', type=Path, default=Path('build/download_cache'))
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    build(read_env(args.env), args.out, args.cache, args.patches)
    return 0


if __name__ == '__main__':
    sys.exit(main())
