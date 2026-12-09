#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Tests for source_state.py: the decisions, the patch target list, snapshot/restore and timestamps.

    python3 docker/build/test_source_state.py
"""
import os
from pathlib import Path
import sys
import tempfile
import time
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import source_state as ss  # pylint: disable=wrong-import-position

ALL = set(ss.SOURCE_STEPS)


def write(path, text='', mtime_ns=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    if mtime_ns is not None:
        os.utime(path, ns=(mtime_ns, mtime_ns))


def make_repo(root, patch_body='+new line\n'):
    for name, text in {
            'chromium_version.txt': '1.2.3\n',
            'downloads.ini': '[chromium]\n',
            'pruning.list': '',
            'domain_regex.list': 'google\\.com#qjz.local\n',
            'domain_substitution.list': 'a.c\n',
            'patches/series': 'davidium/p1.patch\n',
            'patches/davidium/p1.patch': '--- a/a.c\n+++ b/a.c\n@@ -1 +1,2 @@\n x\n' + patch_body,
            'resources/branding/linux/hicolor/16x16/apps/davidium.png': 'png',
            'docker/build/apply_branding.py': (HERE / 'apply_branding.py').read_text(),
    }.items():
        write(root / name, text)
    return root


class PatchParsing(unittest.TestCase):

    def test_files_and_created_files(self):
        text = ('--- a/x/one.cc\n+++ b/x/one.cc\n@@ -1,2 +1,2 @@\n a\n-b\n+c\n'
                '--- /dev/null\n+++ b/x/new.cc\n@@ -0,0 +1 @@\n+hello\n'
                '--- a/gone.cc\n+++ /dev/null\n@@ -1 +0,0 @@\n-bye\n')
        self.assertEqual(ss.patch_files(text), [('x/one.cc', False), ('x/new.cc', True), ('gone.cc', False)])

    def test_a_removed_line_that_looks_like_a_file_header_is_not_one(self):
        # A removed SQL comment "-- x" is the hunk line "--- x", and an added "++ y" is "+++ y".
        text = ('--- a/q.sql\n+++ b/q.sql\n@@ -1,3 +1,3 @@\n a\n--- removed comment\n+++ added\n b\n'
                '--- a/other.cc\n+++ b/other.cc\n@@ -1 +1 @@\n-1\n+2\n')
        self.assertEqual([name for name, _ in ss.patch_files(text)], ['q.sql', 'other.cc'])

    def test_timestamps_after_the_name_are_ignored(self):
        self.assertEqual(ss.patch_files('--- a/f.cc\t2026-01-01\n+++ b/f.cc\t2026-01-02\n@@ -1 +1 @@\n-a\n+b\n'),
                         [('f.cc', False)])

    def test_a_header_without_a_directory_is_an_error(self):
        with self.assertRaises(ss.StateError):
            ss.patch_files('--- f.cc\n+++ f.cc\n@@ -1 +1 @@\n-a\n+b\n')


class Keys(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = make_repo(Path(self.tmp.name) / 'repo')

    def tearDown(self):
        self.tmp.cleanup()

    def test_each_input_moves_only_its_own_key(self):
        before = ss.keys(self.repo, 'tc', 'amd64 arm64')
        write(self.repo / 'patches/davidium/p1.patch', 'changed')
        patched = ss.keys(self.repo, 'tc', 'amd64 arm64')
        self.assertNotEqual(before['patches'], patched['patches'])
        self.assertEqual((before['upstream'], before['domsub']), (patched['upstream'], patched['domsub']))
        write(self.repo / 'chromium_version.txt', '1.2.4\n')
        bumped = ss.keys(self.repo, 'tc', 'amd64 arm64')
        self.assertNotEqual(patched['upstream'], bumped['upstream'])
        self.assertNotEqual(ss.keys(self.repo, 'other-toolchain')['upstream'], bumped['upstream'])
        write(self.repo / 'domain_substitution.list', 'a.c\nb.c\n')
        self.assertNotEqual(bumped['domsub'], ss.keys(self.repo, 'tc')['domsub'])

    def test_unrelated_files_change_nothing(self):
        before = ss.keys(self.repo, 'tc', 'amd64')
        write(self.repo / 'README.md', 'docs')
        write(self.repo / 'docker/build/build.sh', '# only the toolchain steps are part of the key')
        self.assertEqual(before, ss.keys(self.repo, 'tc', 'amd64'))

    def test_branding_belongs_to_the_patches_key(self):
        before = ss.keys(self.repo)['patches']
        write(self.repo / 'resources/branding/linux/hicolor/16x16/apps/davidium.png', 'other icon')
        self.assertNotEqual(before, ss.keys(self.repo)['patches'])


class Decisions(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.state = Path(self.tmp.name) / 'state'
        self.state.mkdir()
        self.repo = make_repo(Path(self.tmp.name) / 'repo')
        self.keys = ss.keys(self.repo, 'tc', 'amd64 arm64')

    def tearDown(self):
        self.tmp.cleanup()

    def prepared(self, complete=True):
        ss.write_json(self.state / ss.KEYS, dict(self.keys, version=1, complete=complete))

    def with_patchbase(self, patches_key=None):
        (self.state / ss.PATCHBASE).mkdir()
        ss.write_json(self.state / ss.PATCHBASE_MANIFEST, {'patches': patches_key or self.keys['patches']})

    def changed(self, **fields):
        return dict(self.keys, **fields)

    def decide(self, current=None, stamps=ALL, **kwargs):
        return ss.decide(current or self.keys, self.state, stamps, **kwargs)[0]

    def test_an_empty_work_directory_just_runs(self):
        self.assertEqual(self.decide(stamps=set()), 'resume')

    def test_a_tree_without_recorded_inputs_is_never_trusted(self):
        self.assertEqual(self.decide(), 'fresh')

    def test_unchanged_inputs_are_current(self):
        self.prepared()
        self.assertEqual(self.decide(), 'current')

    def test_new_patches_update_in_place_when_the_pristine_files_exist(self):
        self.prepared()
        self.with_patchbase()
        self.assertEqual(self.decide(self.changed(patches='new')), 'incremental')
        self.assertEqual(self.decide(self.changed(domsub='new')), 'incremental')

    def test_in_place_needs_the_pristine_files_and_the_substitution_cache(self):
        self.prepared()
        self.assertEqual(self.decide(self.changed(patches='new')), 'fresh')
        self.with_patchbase('some older patches')
        self.assertEqual(self.decide(self.changed(patches='new')), 'fresh')
        (self.state / ss.PATCHBASE_MANIFEST).unlink()
        self.with_patchbase_manifest_only()
        self.assertEqual(self.decide(self.changed(patches='new'), cache_present=False), 'fresh')

    def with_patchbase_manifest_only(self):
        ss.write_json(self.state / ss.PATCHBASE_MANIFEST, {'patches': self.keys['patches']})

    def test_anything_upstream_means_fresh(self):
        self.prepared()
        self.with_patchbase()
        self.assertEqual(self.decide(self.changed(upstream='new chromium', patches='new')), 'fresh')

    def test_a_missing_sysroot_means_fresh_but_extra_ones_do_not(self):
        self.prepared()
        self.assertEqual(self.decide(self.changed(sysroots=['amd64', 'arm64', 'riscv'])), 'fresh')
        self.assertEqual(self.decide(self.changed(sysroots=['amd64'])), 'current')

    def test_an_unfinished_update_means_fresh(self):
        self.prepared()
        (self.state / ss.UPDATING).write_text('')
        self.assertEqual(self.decide(), 'fresh')

    def test_an_unfinished_preparation_resumes_only_for_the_same_inputs(self):
        self.prepared(complete=False)
        self.assertEqual(self.decide(stamps={'download', 'prune'}), 'resume')
        self.assertEqual(self.decide(self.changed(patches='new'), stamps={'download', 'prune'}), 'fresh')

    def test_a_removed_stamp_in_a_prepared_tree_means_fresh(self):
        self.prepared()
        self.assertEqual(self.decide(stamps=ALL - {'toolchain'}), 'fresh')
        self.assertEqual(self.decide(stamps=ALL - {'download'}), 'fresh')

    def test_force(self):
        self.prepared()
        self.assertEqual(self.decide(force_fresh=True), 'fresh')


class TreeFiles(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.repo = make_repo(root / 'repo')
        self.src = root / 'src'
        self.state = root / 'state'
        write(self.src / 'a.c', 'x\n', 1_000_000_000)
        write(self.src / 'b.c', 'b\n', 1_000_000_000)

    def tearDown(self):
        self.tmp.cleanup()

    def test_snapshot_and_restore_bring_back_pristine_files_and_remove_created_ones(self):
        write(self.repo / 'patches/davidium/p2.patch', '--- /dev/null\n+++ b/new.c\n@@ -0,0 +1 @@\n+n\n')
        write(self.repo / 'patches/series', 'davidium/p1.patch\ndavidium/p2.patch\n')
        kept, _ = ss.snapshot(self.src, self.repo, self.state)
        self.assertEqual(kept, 1)
        self.assertIn('new.c', ss.read_json(self.state / ss.PATCHBASE_MANIFEST)['absent'])
        write(self.src / 'a.c', 'patched\n')
        write(self.src / 'new.c', 'n\n')
        ss.restore(self.src, self.state)
        self.assertEqual((self.src / 'a.c').read_text(), 'x\n')
        self.assertEqual((self.src / 'a.c').stat().st_mtime_ns, 1_000_000_000)
        self.assertFalse((self.src / 'new.c').exists())

    def test_a_patch_that_creates_an_existing_file_is_refused(self):
        write(self.repo / 'patches/davidium/p2.patch', '--- /dev/null\n+++ b/b.c\n@@ -0,0 +1 @@\n+n\n')
        write(self.repo / 'patches/series', 'davidium/p2.patch\n')
        with self.assertRaises(ss.StateError):
            ss.snapshot(self.src, self.repo, self.state)

    def test_unchanged_files_get_their_old_time_and_changed_ones_the_current_time(self):
        write(self.repo / 'domain_substitution.list', 'a.c\nb.c\n')
        ss.snapshot(self.src, self.repo, self.state)
        ss.record(self.src, self.repo, self.state)
        write(self.src / 'a.c', 'x\n')  # rewritten with the same content: new mtime
        write(self.src / 'b.c', 'changed\n', 5_000_000_000)  # other content, but an old timestamp
        started = time.time_ns() - 10**9
        self.assertEqual(ss.fix_mtimes(self.src, self.state), (1, 1))
        self.assertEqual((self.src / 'a.c').stat().st_mtime_ns, 1_000_000_000)
        self.assertGreater((self.src / 'b.c').stat().st_mtime_ns, started)

    def test_check_touched_finds_a_file_the_target_list_does_not_name(self):
        started = time.time_ns()
        time.sleep(0.05)
        write(self.src / 'a.c', 'patched\n')
        self.assertGreater(ss.check_touched(self.src, self.repo, started), 0)
        write(self.src / 'sneaky.c', 'written by a patch the parser missed\n')
        with self.assertRaises(ss.StateError):
            ss.check_touched(self.src, self.repo, started)

    def test_substituted_files_are_read_from_the_cache(self):
        import io, tarfile  # pylint: disable=multiple-imports,import-outside-toplevel
        cache = Path(self.tmp.name) / 'cache.tar.gz'
        with tarfile.open(cache, 'w:gz') as archive:
            for name in ('orig/a/b.cc', 'cache_index.list'):
                info = tarfile.TarInfo(name)
                info.size = 1
                archive.addfile(info, io.BytesIO(b'x'))
        self.assertEqual(ss.substituted_files(cache), {'a/b.cc'})
        self.assertEqual(ss.substituted_files(Path(self.tmp.name) / 'missing'), set())


if __name__ == '__main__':
    unittest.main()
