#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Compares the pinned versions of the bundled components with the latest releases
and exits non-zero when one is out of date.

What is pinned where, and where the latest version comes from:

    NoScript            docker/components.env; addons.mozilla.org API (the
                        version Giorgio Maone publishes)
    uBlock Origin Lite  docker/components.env; manifest.json of the Chromium
                        build in uBlockOrigin/uBOL-home (its version is the
                        release tag and the zip name)
    Tor                 the Flatpak manifest (tarball URL); the newest stable
                        tor-X.Y.Z.W.tar.gz on dist.torproject.org
    libevent            the Flatpak manifest (tarball URL); the newest
                        release-X.Y.Z-stable tag of libevent/libevent
    Tor pluggable       the Flatpak manifest (tor expert bundle URL, which must
    transports          agree with TOR_EXPERT_BUNDLE_VERSION in the Dockerfile);
                        the newest stable Tor Browser release directory on
                        archive.torproject.org (lyrebird and conjure-client come
                        from that release's tor expert bundle)

The Docker image builds Tor from the tarball pinned in the Dockerfile (the same
version and checksum as the Flatpak manifest); the transports are pinned there
too, by the version and checksums that this script compares with the manifest.

Exit status: 0 everything is up to date, 1 at least one pin is out of date,
2 a latest version could not be determined (network or format problem) and
nothing is known to be out of date.

This script only reads. To update a pin, change the version, URL and SHA256 in
docker/components.env together, run docker/components/build_components.py to
check that the patches still apply, and update NOTICE if the license changed.
"""

import argparse
import json
import re
import sys
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
FLATPAK_MANIFEST = REPO / 'flatpak' / 'io.github.tuxpepe1893.Davidium.yml'
DOCKERFILE = REPO / 'Dockerfile'

NOSCRIPT_API = 'https://addons.mozilla.org/api/v5/addons/addon/noscript/'
UBOL_MANIFEST = ('https://raw.githubusercontent.com/uBlockOrigin/uBOL-home/main/'
                 'chromium/manifest.json')
TOR_DIST = 'https://dist.torproject.org/'
TOR_BROWSER_ARCHIVE = 'https://archive.torproject.org/tor-package-archive/torbrowser/'
# Git's smart HTTP ref advertisement lists the tags without the GitHub API.
LIBEVENT_REFS = 'https://github.com/libevent/libevent.git/info/refs?service=git-upload-pack'

TOR_TARBALL = re.compile(r'https://dist\.torproject\.org/tor-(\d+(?:\.\d+){3})\.tar\.gz')
LIBEVENT_TARBALL = re.compile(r'/libevent-(\d+(?:\.\d+){2})-stable\.tar\.gz')
# One URL per architecture in the Flatpak manifest, so the pin is the set of versions found.
TOR_BUNDLE_URL = re.compile(r'/torbrowser/(\d+(?:\.\d+){1,2})/tor-expert-bundle-linux-')
TOR_BUNDLE_ARG = re.compile(r'^ARG TOR_EXPERT_BUNDLE_VERSION=(\d+(?:\.\d+){1,2})$', re.MULTILINE)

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


def fetch_text(url):
    """Downloads a text document over HTTPS."""
    if not url.startswith('https://'):
        raise VersionLookupError(f'refusing a non-HTTPS URL: {url}')
    request = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.read().decode('utf-8', errors='replace')
    except OSError as exc:
        raise VersionLookupError(f'{url}: {exc}') from exc


def fetch_json(url):
    """Downloads and parses a JSON document over HTTPS."""
    try:
        return json.loads(fetch_text(url))
    except ValueError as exc:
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


def newest(versions, what):
    """The highest of a set of version strings."""
    if not versions:
        raise VersionLookupError(f'{what}: no release found')
    return max(versions, key=parse_version)


def latest_tor():
    """Newest stable Tor release on dist.torproject.org (no -alpha or -rc)."""
    listing = fetch_text(TOR_DIST)
    return newest(set(re.findall(r'"tor-(\d+(?:\.\d+){3})\.tar\.gz"', listing)), 'Tor')


def latest_tor_browser():
    """Newest stable Tor Browser release directory (no alpha, so no "a" in the name)."""
    listing = fetch_text(TOR_BROWSER_ARCHIVE)
    return newest(set(re.findall(r'href="(\d+(?:\.\d+){1,2})/"', listing)), 'Tor Browser')


def latest_libevent():
    """Newest release-X.Y.Z-stable tag of libevent."""
    refs = fetch_text(LIBEVENT_REFS)
    return newest(set(re.findall(r'refs/tags/release-(\d+(?:\.\d+){2})-stable', refs)), 'libevent')


def pinned_in_manifest(pattern, manifest):
    """The version in the one tarball URL of the Flatpak manifest that matches."""
    found = set(pattern.findall(Path(manifest).read_text(encoding='utf-8')))
    if len(found) != 1:
        raise SystemExit(f'{manifest}: expected one pinned version for {pattern.pattern}, '
                         f'found {sorted(found)}')
    return found.pop()


def pinned_tor_bundle(manifest, dockerfile):
    """The tor expert bundle version, which the Flatpak manifest and the Dockerfile must share."""
    in_manifest = set(TOR_BUNDLE_URL.findall(Path(manifest).read_text(encoding='utf-8')))
    in_dockerfile = set(TOR_BUNDLE_ARG.findall(Path(dockerfile).read_text(encoding='utf-8')))
    if len(in_manifest) != 1 or in_manifest != in_dockerfile:
        raise SystemExit(f'the tor expert bundle version differs between {manifest} '
                         f'({sorted(in_manifest)}) and {dockerfile} ({sorted(in_dockerfile)})')
    return in_manifest.pop()


# key -> (display name, function returning the latest version)
COMPONENTS = {
    'NOSCRIPT': ('NoScript', latest_noscript),
    'UBOL': ('uBlock Origin Lite', latest_ubol),
    'TOR': ('Tor (Flatpak)', latest_tor),
    'LIBEVENT': ('libevent (Flatpak)', latest_libevent),
    'TOR_PT': ('Tor pluggable transports (tor expert bundle)', latest_tor_browser),
}


def main():
    """CLI entrypoint."""
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--env', type=Path, default=HERE.parent / 'components.env')
    parser.add_argument('--flatpak-manifest', type=Path, default=FLATPAK_MANIFEST)
    parser.add_argument('--dockerfile', type=Path, default=DOCKERFILE)
    args = parser.parse_args()
    env = read_env(args.env)
    pins = {
        'NOSCRIPT': env['NOSCRIPT_VERSION'],
        'UBOL': env['UBOL_VERSION'],
        'TOR': pinned_in_manifest(TOR_TARBALL, args.flatpak_manifest),
        'LIBEVENT': pinned_in_manifest(LIBEVENT_TARBALL, args.flatpak_manifest),
        'TOR_PT': pinned_tor_bundle(args.flatpak_manifest, args.dockerfile),
    }

    outdated = False
    failed = False
    for key, (name, latest_of) in COMPONENTS.items():
        pinned = pins[key]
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
