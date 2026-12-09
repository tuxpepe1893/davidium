#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Tests for build_components.py: the modification notice written into each patched extension.

    python3 docker/components/test_build_components.py

No network and no Chromium needed. The end-to-end test builds both extensions from tiny zip
files that it makes itself, so it needs the `patch` program (the build needs it too).
"""
import hashlib
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
import zipfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build_components as bc  # pylint: disable=wrong-import-position

HEADER = """Modification notice (GPL-3.0 section 5(a)).
This file is a change made by davidium on 2026-12-09 to NoScript 13.6.40
(https://github.com/hackademix/noscript, GPL-3.0-or-later, Copyright Giorgio
Maone). davidium modified bg/main.js so that NoScript applies Tor Browser's
security level policy. Every changed place is marked "davidium:" in the code.
The modified program stays under the GPL-3.0-or-later; see NOTICE.
"""
DIFF = """--- a/bg/main.js
+++ b/bg/main.js
@@ -1,2 +1,2 @@
-old
+new
 same
"""


def make_zip(path, files):
    with zipfile.ZipFile(path, 'w') as archive:
        for name, text in files.items():
            archive.writestr(name, text)


class ParsePatchHeader(unittest.TestCase):

    def test_reads_every_field(self):
        info = bc.parse_patch_header(HEADER + DIFF)
        self.assertEqual(info['date'], '2026-12-09')
        self.assertEqual(info['program'], 'NoScript 13.6.40')
        self.assertEqual(info['url'], 'https://github.com/hackademix/noscript')
        self.assertEqual(info['license'], 'GPL-3.0-or-later')
        self.assertEqual(info['copyright'], 'Giorgio Maone')
        self.assertEqual(info['change'],
                         "davidium modified bg/main.js so that NoScript applies Tor Browser's "
                         'security level policy.')
        self.assertEqual(info['files'], ['bg/main.js'])

    def test_the_date_is_the_one_in_the_header(self):
        info = bc.parse_patch_header(HEADER.replace('2026-12-09', '2027-01-31') + DIFF)
        self.assertEqual(info['date'], '2027-01-31')

    def test_lists_every_changed_file(self):
        second = '--- a/js/b.js\n+++ b/js/b.js\n@@ -1 +1 @@\n-x\n+y\n'
        info = bc.parse_patch_header(HEADER + DIFF + second)
        self.assertEqual(info['files'], ['bg/main.js', 'js/b.js'])

    def test_text_after_the_first_diff_line_is_not_header(self):
        # A line of the diff that looks like a header sentence must not be read.
        body = DIFF + '+made by davidium on 1999-01-01 to Other 1 (https://x, MIT, Me).\n'
        self.assertEqual(bc.parse_patch_header(HEADER + body)['date'], '2026-12-09')

    def test_change_without_the_closing_sentences(self):
        header = ('This file is a change made by davidium on 2026-12-09 to Foo 1.0 '
                  '(https://example.org/foo, MIT, Copyright A B). davidium changed x.\n')
        self.assertEqual(bc.parse_patch_header(header + DIFF)['change'], 'davidium changed x.')

    def test_rejects_a_header_without_the_sentence(self):
        with self.assertRaises(ValueError):
            bc.parse_patch_header('Just a patch.\n' + DIFF)

    def test_rejects_an_impossible_date(self):
        with self.assertRaises(ValueError):
            bc.parse_patch_header(HEADER.replace('2026-12-09', '2026-13-45') + DIFF)

    def test_rejects_a_missing_license_or_url(self):
        for wrong in ('(https://example.org, GPL-3.0)', '(example.org, GPL-3.0, Copyright A)',
                      '(https://example.org, , Copyright A)'):
            header = ('made by davidium on 2026-12-09 to Foo 1.0 ' + wrong +
                      '. davidium changed x.\n')
            with self.assertRaises(ValueError, msg=wrong):
                bc.parse_patch_header(header + DIFF)

    def test_rejects_an_empty_change(self):
        header = 'made by davidium on 2026-12-09 to Foo 1.0 (https://e.org, MIT, Copyright A).\n'
        with self.assertRaises(ValueError):
            bc.parse_patch_header(header + DIFF)

    def test_rejects_a_patch_that_changes_no_file(self):
        with self.assertRaises(ValueError):
            bc.parse_patch_header(HEADER)


class ShippedPatches(unittest.TestCase):
    """The patches in this repository must have a header the build can read."""

    def test_headers_of_the_real_patches(self):
        env = bc.read_env(HERE.parent / 'components.env')
        for prefix, (_, patch_name) in bc.COMPONENTS.items():
            with self.subTest(patch=patch_name):
                info = bc.parse_patch_header((HERE / 'patches' / patch_name).read_text())
                self.assertIn(env[f'{prefix}_VERSION'], info['program'].split())
                self.assertTrue(info['files'])
                self.assertTrue(info['change'].endswith('.'))


class WriteNotice(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.patch = self.root / 'one.patch'
        self.patch.write_text(HEADER + DIFF)
        self.target = self.root / 'ext'
        self.target.mkdir()

    def test_writes_the_notice(self):
        bc.write_modification_notice(self.target, self.patch, '13.6.40')
        text = (self.target / bc.NOTICE_FILE_NAME).read_text()
        self.assertIn('modified by davidium', text)
        self.assertIn('Program:      NoScript 13.6.40', text)
        self.assertIn('Modified on:  2026-12-09', text)
        self.assertIn('License:      GPL-3.0-or-later', text)
        self.assertIn('Copyright:    Giorgio Maone\n', text)
        self.assertIn("one.patch: davidium modified bg/main.js so that NoScript applies Tor "
                      "Browser's security level policy.\n", text)
        self.assertIn('Files changed: bg/main.js', text)
        self.assertIn(f'{bc.PATCHES_PATH}/one.patch', text)
        self.assertIn(bc.REPOSITORY_URL, text)
        self.assertTrue(text.endswith('\n'))

    def test_one_line_per_patch(self):
        bc.write_modification_notice(self.target, self.patch, '13.6.40')
        text = (self.target / bc.NOTICE_FILE_NAME).read_text()
        self.assertEqual(sum(1 for line in text.splitlines() if line.startswith('  one.patch:')), 1)

    def test_does_not_touch_the_license_files(self):
        (self.target / 'LICENSE').write_text('upstream license')
        bc.write_modification_notice(self.target, self.patch, '13.6.40')
        self.assertEqual((self.target / 'LICENSE').read_text(), 'upstream license')

    def test_does_not_overwrite_a_file_of_the_extension(self):
        (self.target / bc.NOTICE_FILE_NAME).write_text('upstream')
        with self.assertRaises(SystemExit):
            bc.write_modification_notice(self.target, self.patch, '13.6.40')
        self.assertEqual((self.target / bc.NOTICE_FILE_NAME).read_text(), 'upstream')

    def test_a_version_mismatch_stops_the_build(self):
        with self.assertRaises(SystemExit) as raised:
            bc.write_modification_notice(self.target, self.patch, '13.7.0')
        self.assertIn('13.7.0', str(raised.exception))
        self.assertFalse((self.target / bc.NOTICE_FILE_NAME).exists())

    def test_a_bad_header_stops_the_build(self):
        self.patch.write_text(DIFF)
        with self.assertRaises(SystemExit):
            bc.write_modification_notice(self.target, self.patch, '13.6.40')


@unittest.skipUnless(shutil.which('patch'), 'the patch program is needed')
class BuildEndToEnd(unittest.TestCase):

    def test_build_adds_the_notice_and_keeps_the_rest(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cache, patches, out = root / 'cache', root / 'patches', root / 'out'
            cache.mkdir()
            patches.mkdir()
            env = {}
            for prefix, (name, patch_name) in bc.COMPONENTS.items():
                archive = cache / f'{name}.zip'
                make_zip(archive, {'LICENSE': f'{name} license\n', 'bg/main.js': 'old\nsame\n'})
                program = {'NOSCRIPT': 'NoScript 1.2.3', 'UBOL': 'uBlock Origin Lite 4.5.6'}[prefix]
                (patches / patch_name).write_text(
                    f'This file is a change made by davidium on 2026-01-02 to {program} '
                    f'(https://example.org/{name}, GPL-3.0, Copyright Someone). davidium '
                    f'modified {name} things.\n' + DIFF)
                env[f'{prefix}_VERSION'] = program.rsplit(' ', 1)[1]
                env[f'{prefix}_URL'] = f'https://example.org/{name}.zip'
                env[f'{prefix}_SHA256'] = hashlib.sha256(archive.read_bytes()).hexdigest()
            bc.build(env, out, cache, patches)
            for name in ('noscript', 'ubol'):
                directory = out / name
                notice = (directory / bc.NOTICE_FILE_NAME).read_text()
                self.assertIn('Modified on:  2026-01-02', notice)
                self.assertIn(f'{name} things.', notice)
                self.assertEqual((directory / 'LICENSE').read_text(), f'{name} license\n')
                self.assertEqual((directory / 'bg/main.js').read_text(), 'new\nsame\n')
                self.assertTrue((directory / '.davidium-bundle-id').is_file())


if __name__ == '__main__':
    unittest.main()
