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

Each directory also gets a plain-text "DAVIDIUM-MODIFICATIONS.txt". It is the
notice that GPL-3.0 section 5(a) asks for (the program was modified, and when),
and it is written from the header of the patch, so the date and the description
of the change live in one place: the lines of the patch before its first
"--- a/" line, which `patch` ignores. The extension's own license files are not
touched.

The patches under docker/components/patches change GPL-licensed programs, so
they are GPL-licensed too (see NOTICE).
"""

import argparse
import datetime
import hashlib
import re
import shutil
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent

# The notice written into each patched extension, and where the patches are.
NOTICE_FILE_NAME = 'DAVIDIUM-MODIFICATIONS.txt'
REPOSITORY_URL = 'https://github.com/tuxpepe1893/davidium'
PATCHES_PATH = 'docker/components/patches'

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


def parse_patch_header(patch_text):
    """Reads the modification notice at the top of one of our patches.

    The header is the text before the first "--- " line. It must say, in one
    paragraph: "... made by davidium on YYYY-MM-DD to <program and version>
    (<upstream URL>, <license>, <copyright>). <what the patch changes>. Every
    changed place ... / The modified program ...". Returns a dict with the keys
    date, program, url, license, copyright, change and files (the files the
    patch changes). Raises ValueError when the header does not say these things,
    so that a patch cannot ship without a notice.
    """
    header = []
    for line in patch_text.splitlines():
        if line.startswith('--- '):
            break
        header.append(line)
    text = ' '.join(' '.join(header).split())
    found = re.search(
        r'made by davidium on (\d{4}-\d{2}-\d{2}) to ([^()]+?) \(([^()]*)\)\.\s*(.*)', text)
    if not found:
        raise ValueError('the patch header has no "made by davidium on <date> to <program> '
                         '(<url>, <license>, <copyright>)." sentence')
    date, program, details, rest = found.groups()
    datetime.date.fromisoformat(date)  # Raises ValueError for 2026-13-45 and the like.
    parts = [part.strip() for part in details.split(',', 2)]
    if len(parts) != 3 or not parts[0].startswith('https://') or not all(parts):
        raise ValueError(f'the patch header has "({details})", not "(<https url>, <license>, '
                         '<copyright>)"')
    change = re.split(r'\bEvery changed place\b|\bThe modified program\b', rest)[0].strip()
    if not change:
        raise ValueError('the patch header does not say what the patch changes')
    files = re.findall(r'^\+\+\+ b/(\S+)', patch_text, flags=re.MULTILINE)
    if not files:
        raise ValueError('the patch changes no file')
    return {
        'date': date,
        'program': program,
        'url': parts[0],
        'license': parts[1],
        'copyright': re.sub(r'^Copyright\s+', '', parts[2]),
        'change': change,
        'files': files,
    }


def modification_notice(info, patch_name):
    """The text of DAVIDIUM-MODIFICATIONS.txt for one patched extension."""
    return f"""This extension was modified by davidium.

Program:      {info['program']}
Upstream:     {info['url']}
License:      {info['license']}
Copyright:    {info['copyright']}
Modified by:  The davidium Authors ({REPOSITORY_URL})
Modified on:  {info['date']}

What the modification changes (one line per patch):
  {patch_name}: {info['change']}

Files changed: {', '.join(info['files'])}

Patch source: {PATCHES_PATH}/{patch_name}
              in {REPOSITORY_URL}

The patch applies to the upstream release named above and gives this
extension. The modified program stays under the license named above. The
license files of the extension that are in this directory are the upstream
ones and have not been changed. The NOTICE file of davidium says whose work
the other parts are.
"""


def write_modification_notice(target, patch, program_version):
    """Writes NOTICE_FILE_NAME into the extension directory `target`.

    `program_version` is the version pinned in components.env. It must be the
    one the patch header names, because the notice states the version.
    """
    destination = target / NOTICE_FILE_NAME
    if destination.exists():
        raise SystemExit(f'{target.name}: the upstream archive already has a {NOTICE_FILE_NAME}')
    try:
        info = parse_patch_header(patch.read_text(encoding='utf-8'))
    except ValueError as error:
        raise SystemExit(f'{patch.name}: {error}') from error
    if program_version not in info['program'].split():
        raise SystemExit(f'{patch.name}: the header names "{info["program"]}", but '
                         f'components.env pins version {program_version}. Check that the patch '
                         'still applies and update the header (name, version and date).')
    destination.write_text(modification_notice(info, patch.name), encoding='utf-8')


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
        write_modification_notice(target, patch, env[f'{prefix}_VERSION'])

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
