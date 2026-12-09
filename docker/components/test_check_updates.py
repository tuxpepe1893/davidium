#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Tests for check_updates.py: the Dockerfile and the Flatpak manifest must pin the same Tor and
libevent.

    python3 docker/components/test_check_updates.py
    python3 -m pytest docker/components/test_check_updates.py

No network needed: only the pins in the files of this repository are read.
"""
from pathlib import Path
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import check_updates as cu  # pylint: disable=wrong-import-position

TOR_SHA = 'd40321e3b9fadd8783e2c9d1606586592f2c65184b1c6e81d1fbe3fd586cdc59'
LIBEVENT_SHA = 'f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c'
OTHER_SHA = '0' * 64

MANIFEST = f"""modules:
  - name: libevent
    sources:
      - type: archive
        url: https://github.com/libevent/libevent/releases/download/release-2.1.13-stable/libevent-2.1.13-stable.tar.gz
        sha256: {LIBEVENT_SHA}
  - name: tor
    sources:
      - type: archive
        url: https://dist.torproject.org/tor-0.4.9.18.tar.gz
        sha256: {TOR_SHA}
"""

DOCKERFILE = f"""FROM ubuntu AS tor-build
ARG LIBEVENT_VERSION=2.1.13-stable
ARG LIBEVENT_SHA256={LIBEVENT_SHA}
ARG TOR_VERSION=0.4.9.18
ARG TOR_SHA256={TOR_SHA}
"""


class PinnedSourceArchive(unittest.TestCase):
    """pinned_source_archive() for Tor and libevent."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()  # pylint: disable=consider-using-with
        self.addCleanup(self.tmp.cleanup)
        self.manifest = Path(self.tmp.name) / 'manifest.yml'
        self.dockerfile = Path(self.tmp.name) / 'Dockerfile'

    def pins(self, manifest=MANIFEST, dockerfile=DOCKERFILE):
        """Writes the two files and returns the (Tor, libevent) versions that agree."""
        self.manifest.write_text(manifest, encoding='utf-8')
        self.dockerfile.write_text(dockerfile, encoding='utf-8')
        return (cu.pinned_source_archive('Tor', cu.TOR_ARCHIVE, cu.TOR_DOCKERFILE, self.manifest,
                                         self.dockerfile),
                cu.pinned_source_archive('libevent', cu.LIBEVENT_ARCHIVE, cu.LIBEVENT_DOCKERFILE,
                                         self.manifest, self.dockerfile))

    def test_agreeing_files(self):
        self.assertEqual(self.pins(), ('0.4.9.18', '2.1.13'))

    def test_tor_version_differs(self):
        with self.assertRaises(SystemExit) as raised:
            self.pins(dockerfile=DOCKERFILE.replace('TOR_VERSION=0.4.9.18', 'TOR_VERSION=0.4.9.17'))
        self.assertIn('Tor version or SHA-256 differs', str(raised.exception))

    def test_tor_sha256_differs(self):
        with self.assertRaises(SystemExit) as raised:
            self.pins(dockerfile=DOCKERFILE.replace(f'TOR_SHA256={TOR_SHA}', f'TOR_SHA256={OTHER_SHA}'))
        self.assertIn('Tor version or SHA-256 differs', str(raised.exception))

    def test_libevent_version_differs(self):
        with self.assertRaises(SystemExit) as raised:
            self.pins(dockerfile=DOCKERFILE.replace('LIBEVENT_VERSION=2.1.13-stable',
                                                    'LIBEVENT_VERSION=2.1.12-stable'))
        self.assertIn('libevent version or SHA-256 differs', str(raised.exception))

    def test_libevent_sha256_differs(self):
        with self.assertRaises(SystemExit) as raised:
            self.pins(dockerfile=DOCKERFILE.replace(f'LIBEVENT_SHA256={LIBEVENT_SHA}',
                                                    f'LIBEVENT_SHA256={OTHER_SHA}'))
        self.assertIn('libevent version or SHA-256 differs', str(raised.exception))

    def test_manifest_sha256_differs(self):
        with self.assertRaises(SystemExit):
            self.pins(manifest=MANIFEST.replace(TOR_SHA, OTHER_SHA))
        with self.assertRaises(SystemExit):
            self.pins(manifest=MANIFEST.replace(LIBEVENT_SHA, OTHER_SHA))

    def test_missing_dockerfile_pin(self):
        no_tor = '\n'.join(line for line in DOCKERFILE.splitlines() if 'TOR_' not in line)
        with self.assertRaises(SystemExit):
            self.pins(dockerfile=no_tor)
        no_libevent = '\n'.join(line for line in DOCKERFILE.splitlines() if 'LIBEVENT_' not in line)
        with self.assertRaises(SystemExit):
            self.pins(dockerfile=no_libevent)

    def test_missing_manifest_pin(self):
        with self.assertRaises(SystemExit):
            self.pins(manifest='modules: []\n')

    def test_two_archives_in_the_manifest(self):
        with self.assertRaises(SystemExit):
            self.pins(manifest=MANIFEST + MANIFEST.replace('0.4.9.18', '0.4.9.17'))

    def test_manifest_tag_and_file_name_must_match(self):
        with self.assertRaises(SystemExit):
            self.pins(manifest=MANIFEST.replace('release-2.1.13-stable/', 'release-2.1.12-stable/'))


class RepositoryPins(unittest.TestCase):
    """The pins in this repository's own Dockerfile and Flatpak manifest."""

    def test_dockerfile_and_manifest_agree(self):
        self.assertTrue(cu.FLATPAK_MANIFEST.is_file(), cu.FLATPAK_MANIFEST)
        self.assertTrue(cu.DOCKERFILE.is_file(), cu.DOCKERFILE)
        tor = cu.pinned_source_archive('Tor', cu.TOR_ARCHIVE, cu.TOR_DOCKERFILE,
                                       cu.FLATPAK_MANIFEST, cu.DOCKERFILE)
        libevent = cu.pinned_source_archive('libevent', cu.LIBEVENT_ARCHIVE,
                                            cu.LIBEVENT_DOCKERFILE, cu.FLATPAK_MANIFEST,
                                            cu.DOCKERFILE)
        self.assertRegex(tor, r'^\d+\.\d+\.\d+\.\d+$')
        self.assertRegex(libevent, r'^\d+\.\d+\.\d+$')
        # The existing bundle and dictionary checks keep working on the real files.
        cu.pinned_tor_bundle(cu.FLATPAK_MANIFEST, cu.DOCKERFILE)
        cu.pinned_dictionary(cu.FLATPAK_MANIFEST, cu.DOCKERFILE)


if __name__ == '__main__':
    unittest.main()
