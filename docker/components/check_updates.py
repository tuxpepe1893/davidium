#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Compares the pinned versions of the bundled extensions (docker/components.env)
with the latest releases and exits non-zero when one is out of date.

Where the latest version comes from:

    NoScript            addons.mozilla.org API (the version Giorgio Maone publishes)
    uBlock Origin Lite  manifest.json of the Chromium build in uBlockOrigin/uBOL-home
                        (its version is the release tag and the zip name)

Exit status: 0 everything is up to date, 1 at least one pin is out of date,
2 a latest version could not be determined (network or format problem) and
nothing is known to be out of date.

This script only reads. To update a pin, change the version, URL and SHA256 in
docker/components.env together, run docker/components/build_components.py to
check that the patches still apply, and update NOTICE if the license changed.
"""

import argparse
import json
import sys
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent

NOSCRIPT_API = 'https://addons.mozilla.org/api/v5/addons/addon/noscript/'
UBOL_MANIFEST = ('https://raw.githubusercontent.com/uBlockOrigin/uBOL-home/main/'
                 'chromium/manifest.json')

USER_AGENT = 'davidium-check-component-updates'


class VersionLookupError(Exception):
    """The latest version could not be determined."""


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


def fetch_json(url):
    """Downloads and parses a JSON document over HTTPS."""
    if not url.startswith('https://'):
        raise VersionLookupError(f'refusing a non-HTTPS URL: {url}')
    request = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    except (OSError, ValueError) as exc:
        raise VersionLookupError(f'{url}: {exc}') from exc


def parse_version(text):
    """Turns "13.6.40" or "2026.1204.2038" into a tuple of integers."""
    try:
        return tuple(int(part) for part in text.split('.'))
    except ValueError as exc:
        raise VersionLookupError(f'unexpected version string: {text!r}') from exc


def latest_noscript():
    """Latest NoScript version published on addons.mozilla.org."""
    data = fetch_json(NOSCRIPT_API)
    try:
        return data['current_version']['version']
    except (KeyError, TypeError) as exc:
        raise VersionLookupError('NoScript: no version in the AMO response') from exc


def latest_ubol():
    """Latest uBlock Origin Lite version of the Chromium build."""
    data = fetch_json(UBOL_MANIFEST)
    try:
        return data['version']
    except (KeyError, TypeError) as exc:
        raise VersionLookupError('uBOL: no version in manifest.json') from exc


# env prefix -> (display name, function returning the latest version)
COMPONENTS = {
    'NOSCRIPT': ('NoScript', latest_noscript),
    'UBOL': ('uBlock Origin Lite', latest_ubol),
}


def main():
    """CLI entrypoint."""
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--env', type=Path, default=HERE.parent / 'components.env')
    args = parser.parse_args()
    env = read_env(args.env)

    outdated = False
    failed = False
    for prefix, (name, latest_of) in COMPONENTS.items():
        pinned = env[f'{prefix}_VERSION']
        try:
            latest = latest_of()
            if parse_version(latest) > parse_version(pinned):
                status = 'OUT OF DATE'
                outdated = True
            elif parse_version(latest) < parse_version(pinned):
                status = 'pin is newer than the published release'
            else:
                status = 'up to date'
        except VersionLookupError as exc:
            print(f'{name}: pinned {pinned}, latest unknown ({exc})', file=sys.stderr)
            failed = True
            continue
        print(f'{name}: pinned {pinned}, latest {latest}: {status}')

    if outdated:
        return 1
    return 2 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
