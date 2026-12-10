#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Tests for check_updates.py: the Dockerfile and the Flatpak manifest must pin the same Tor and
libevent, the pins of the other components are read from the right files, and the lookups of the
latest versions pick the right release out of what the upstream sources return.

    python3 docker/components/test_check_updates.py
    python3 -m pytest docker/components/test_check_updates.py

No network needed: only the pins in the files of this repository are read, and the answers of the
upstream sources are fixed texts.
"""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import check_updates as cu # pylint: disable=wrong-import-position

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
        self.tmp = tempfile.TemporaryDirectory() # pylint: disable=consider-using-with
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
            self.pins(
                dockerfile=DOCKERFILE.replace(f'TOR_SHA256={TOR_SHA}', f'TOR_SHA256={OTHER_SHA}'))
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
        libevent = cu.pinned_source_archive('libevent', cu.LIBEVENT_ARCHIVE, cu.LIBEVENT_DOCKERFILE,
                                            cu.FLATPAK_MANIFEST, cu.DOCKERFILE)
        self.assertRegex(tor, r'^\d+\.\d+\.\d+\.\d+$')
        self.assertRegex(libevent, r'^\d+\.\d+\.\d+$')
        # The existing bundle and dictionary checks keep working on the real files.
        cu.pinned_tor_bundle(cu.FLATPAK_MANIFEST, cu.DOCKERFILE)
        cu.pinned_dictionary(cu.FLATPAK_MANIFEST, cu.DOCKERFILE)

    def test_other_pins_are_found(self):
        self.assertRegex(
            cu.pinned_ungoogled(cu.REPO / 'chromium_version.txt', cu.REPO / 'revision.txt'),
            r'^\d+(\.\d+){3}-\d+$')
        self.assertRegex(cu.pinned_zypak(cu.FLATPAK_MANIFEST), r'^\d{4}\.\d+')
        runtime, base = cu.pinned_runtime(cu.FLATPAK_MANIFEST)
        self.assertEqual(runtime, base)
        self.assertRegex(cu.pinned_go(cu.DOCKERFILE), r'^\d+\.\d+\.\d+$')


RUNTIME_MANIFEST = """runtime: org.freedesktop.Platform
runtime-version: '26.08'
sdk: org.freedesktop.Sdk
base: org.chromium.Chromium.BaseApp
base-version: '26.08'
modules:
  - name: zypak
    buildsystem: simple
    sources:
      - type: git
        url: https://github.com/refi64/zypak
        tag: v2025.09
        commit: 693a71c5ffa80ec9c9ce2ae03b1ccc493c698e53
"""


class PinFiles(unittest.TestCase):
    """The pins of ungoogled-chromium, zypak, the runtime and Go."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory() # pylint: disable=consider-using-with
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)

    def write(self, name, text):
        """Writes a file of the temporary directory and returns its path."""
        path = self.dir / name
        path.write_text(text, encoding='utf-8')
        return path

    def test_ungoogled(self):
        version = self.write('chromium_version.txt', '159.0.8154.58\n')
        revision = self.write('revision.txt', '1\n')
        self.assertEqual(cu.pinned_ungoogled(version, revision), '159.0.8154.58-1')

    def test_ungoogled_bad_files(self):
        for version, revision in (('159.0.8154', '1'), ('159.0.8154.58', 'one'), ('', '1')):
            with self.subTest(version=version, revision=revision), self.assertRaises(SystemExit):
                cu.pinned_ungoogled(self.write('v.txt', version), self.write('r.txt', revision))

    def test_zypak(self):
        self.assertEqual(cu.pinned_zypak(self.write('m.yml', RUNTIME_MANIFEST)), '2025.09')

    def test_zypak_needs_tag_and_commit(self):
        no_commit = RUNTIME_MANIFEST.replace(
            '        commit: 693a71c5ffa80ec9c9ce2ae03b1ccc493c698e53\n', '')
        with self.assertRaises(SystemExit):
            cu.pinned_zypak(self.write('m.yml', no_commit))
        with self.assertRaises(SystemExit):
            cu.pinned_zypak(self.write('m.yml', 'modules: []\n'))

    def test_runtime(self):
        self.assertEqual(cu.pinned_runtime(self.write('m.yml', RUNTIME_MANIFEST)),
                         ('26.08', '26.08'))

    def test_runtime_and_base_must_agree(self):
        with self.assertRaises(SystemExit):
            cu.pinned_runtime(
                self.write(
                    'm.yml',
                    RUNTIME_MANIFEST.replace("base-version: '26.08'", "base-version: '25.08'")))
        with self.assertRaises(SystemExit):
            cu.pinned_runtime(self.write('m.yml', 'modules: []\n'))

    def test_go(self):
        self.assertEqual(
            cu.pinned_go(self.write('Dockerfile', 'ARG GO_VERSION=go1.26.12\nARG GO_SHA256=ab\n')),
            '1.26.12')

    def test_go_needs_one_version(self):
        with self.assertRaises(SystemExit):
            cu.pinned_go(self.write('Dockerfile', 'FROM ubuntu\n'))
        with self.assertRaises(SystemExit):
            cu.pinned_go(
                self.write('Dockerfile', 'ARG GO_VERSION=go1.26.12\nARG GO_VERSION=go1.26.11\n'))


class LatestVersions(unittest.TestCase):
    """The lookups, with fixed answers in place of the network."""

    def latest(self, lookup, text, *args):
        """Calls a latest_*() function with `text` as the document it downloads."""
        with mock.patch.object(cu, 'fetch_text', return_value=text):
            return lookup(*args)

    def test_ungoogled_ignores_older_and_odd_tags(self):
        refs = ('001e# service=git-upload-pack\n0000'
                '00a1deadbeef refs/tags/158.0.8127.107-1\0multi_ack\n'
                '0047aaaa refs/tags/159.0.8154.58-1\n'
                '0047bbbb refs/tags/159.0.8154.58-1^{}\n'
                '0047cccc refs/tags/159.0.8154.9-2\n'
                '0047dddd refs/tags/160.0.1-rc1\n'
                '0047eeee refs/heads/master\n')
        self.assertEqual(self.latest(cu.latest_ungoogled, refs), '159.0.8154.58-1')

    def test_ungoogled_compares_numbers_and_the_revision(self):
        refs = ('x refs/tags/159.0.8154.58-1\nx refs/tags/159.0.8154.58-2\n'
                'x refs/tags/159.0.900.1-9\n')
        self.assertEqual(self.latest(cu.latest_ungoogled, refs), '159.0.8154.58-2')

    def test_ungoogled_without_tags(self):
        with self.assertRaises(cu.VersionLookupError):
            self.latest(cu.latest_ungoogled, 'x refs/heads/master\n')

    def test_zypak(self):
        refs = ('x refs/tags/v2024.01.17\nx refs/tags/v2025.09\n'
                'x refs/tags/v2025.09^{}\nx refs/tags/v2023.02\n')
        self.assertEqual(self.latest(cu.latest_zypak, refs), '2025.09')

    def test_runtime_skips_beta_and_rc_tags(self):
        refs = (
            'x refs/tags/freedesktop-sdk-25.08.20\nx refs/tags/freedesktop-sdk-26.08.6\n'
            'x refs/tags/freedesktop-sdk-26.08.6^{}\nx refs/tags/freedesktop-sdk-27.08rc.1\n'
            'x refs/tags/freedesktop-sdk-27.08beta.2\nx refs/tags/freedesktop-sdk-export-test\n')
        self.assertEqual(self.latest(cu.latest_runtime, refs), '26.08')
        self.assertEqual(
            self.latest(cu.latest_runtime, refs + 'x refs/tags/freedesktop-sdk-27.08.0\n'), '27.08')

    def test_baseapp_uses_the_branch_names_only(self):
        refs = ('x refs/heads/branch/25.08\nx refs/heads/branch/26.08\nx refs/heads/master\n'
                'x refs/heads/update-branch/27.08-50df06b\nx refs/heads/branch/27.08-test\n')
        self.assertEqual(self.latest(cu.latest_baseapp, refs), '26.08')

    @staticmethod
    def releases(*versions):
        """A go.dev release list with these stable versions (and one unstable)."""
        return json.dumps([{
            'version': v,
            'stable': True
        } for v in versions] + [{
            'version': 'go1.99rc1',
            'stable': False
        }])

    def test_go_takes_the_pinned_line(self):
        text = self.releases('go1.27.5', 'go1.26.12')
        self.assertEqual(self.latest(cu.latest_go, text, '1.26.11'), '1.26.12')
        self.assertEqual(self.latest(cu.latest_go, text, '1.26.12'), '1.26.12')
        self.assertEqual(self.latest(cu.latest_go, text, '1.27.1'), '1.27.5')

    def test_go_line_that_is_not_listed_any_more(self):
        self.assertEqual(
            self.latest(cu.latest_go, self.releases('go1.27.5', 'go1.26.12'), '1.25.9'), '1.27.5')

    def test_go_bad_answers(self):
        for text in ('[]', '{}', '[{"x": 1}]', 'not json'):
            with self.subTest(text=text), self.assertRaises(cu.VersionLookupError):
                self.latest(cu.latest_go, text, '1.26.12')


class Main(unittest.TestCase):
    """The exit status of main() for this repository's pins, with the lookups answered offline."""

    def run_main(self, bump=None):
        """Runs main() with every lookup returning the pin, except `bump` (a key and a version)."""
        pins = cu.read_pins(
            mock.Mock(env=cu.HERE.parent / 'components.env',
                      flatpak_manifest=cu.FLATPAK_MANIFEST,
                      dockerfile=cu.DOCKERFILE,
                      chromium_version=cu.REPO / 'chromium_version.txt',
                      revision=cu.REPO / 'revision.txt'))
        answers = dict(pins)
        if bump:
            answers[bump[0]] = bump[1]
        fakes = {
            key: (name, mock.Mock(return_value=answers[key]))
            for key, (name, _) in cu.COMPONENTS.items()
        }
        with mock.patch.dict(cu.COMPONENTS, fakes), \
                mock.patch.object(cu, 'latest_go', return_value=answers['GO']), \
                mock.patch.object(cu, 'check_dictionary', return_value=(False, False)), \
                mock.patch.object(sys, 'argv', ['check_updates.py']), \
                mock.patch('builtins.print'):
            return cu.main()

    def test_everything_current(self):
        self.assertEqual(self.run_main(), 0)

    def test_new_ungoogled_chromium_release(self):
        self.assertEqual(self.run_main(('UNGOOGLED', '160.0.1.1-1')), 1)

    def test_new_zypak_runtime_baseapp_and_go(self):
        """Each of the four makes the run fail."""
        for key, version in (('ZYPAK', '2099.01'), ('RUNTIME', '99.08'), ('BASEAPP', '99.08'),
                             ('GO', '1.26.99')):
            with self.subTest(key=key):
                self.assertEqual(self.run_main((key, version)), 1)

    def test_lookup_failure_is_exit_2(self):
        """A lookup that fails, with nothing out of date, is status 2."""
        pins = {key: mock.Mock(side_effect=cu.VersionLookupError('down')) for key in ('ZYPAK', )}
        fakes = {
            key: (name, pins.get(key, mock.Mock(return_value='0')))
            for key, (name, _) in cu.COMPONENTS.items()
        }
        with mock.patch.dict(cu.COMPONENTS, fakes), \
                mock.patch.object(cu, 'latest_go', return_value='1.0'), \
                mock.patch.object(cu, 'check_dictionary', return_value=(False, False)), \
                mock.patch.object(sys, 'argv', ['check_updates.py']), \
                mock.patch('builtins.print'):
            self.assertEqual(cu.main(), 2)


if __name__ == '__main__':
    unittest.main()
