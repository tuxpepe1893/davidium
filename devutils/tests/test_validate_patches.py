# -*- coding: UTF-8 -*-

# Copyright (c) 2020 The ungoogled-chromium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Test validate_patches.py"""

import logging
import tempfile
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent / 'utils'))
from _common import ENCODING, get_logger, set_logging_level

sys.path.pop(0)

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import validate_patches

sys.path.pop(0)

# What current Chromium child DEPS files contain: Str() and Var() calls, string concatenation, vars
# and deps tables, recursedeps and hooks. Modeled on third_party/dawn/DEPS and DEPS of
# Chromium 158.0.8127.107 (the first line that failed was `'android_ndk_version': Str(...)`).
_CURRENT_DEPS = """
use_relative_paths = True
vars = {
  'chromium_git': 'https://chromium.googlesource.com',
  'android_ndk_version': Str('2@30.0.16248370'),
  'dawn_go_version': 'version:3@1.26.6',
  'dawn_standalone': True,
  'dawn_node': False,
  'abseil_revision': '0123456789abcdef0123456789abcdef01234567',
}
deps = {
  'third_party/abseil-cpp': {
    'url': Var('chromium_git') + '/chromium/src/third_party/abseil-cpp.git' + '@' +
        Var('abseil_revision'),
    'condition': 'dawn_standalone',
  },
  'tools/golang/linux-amd64': {
    'packages': [{
      'package': 'infra/3pp/tools/go/linux-amd64',
      'version': Var('dawn_go_version'),
    }],
    'dep_type': 'cipd',
  },
  'third_party/glfw': Var('chromium_git') + '/external/github.com/glfw/glfw@abc',
}
recursedeps = ['third_party/abseil-cpp']
hooks = [{'name': 'sysroot', 'pattern': '.', 'action': ['python3', 'build/x.py']}]
"""


def test_parse_current_deps_file():
    """_parse_deps handles Str() and Var(), which current Chromium DEPS files use"""

    #pylint: disable=protected-access
    deps_globals = validate_patches._parse_deps(_CURRENT_DEPS)
    assert deps_globals['vars']['android_ndk_version'] == '2@30.0.16248370'
    assert deps_globals['deps']['third_party/abseil-cpp']['url'] == (
        'https://chromium.googlesource.com/chromium/src/third_party/abseil-cpp.git'
        '@0123456789abcdef0123456789abcdef01234567')
    assert deps_globals['deps']['tools/golang/linux-amd64']['packages'][0]['version'] == (
        'version:3@1.26.6')
    assert deps_globals['recursedeps'] == ['third_party/abseil-cpp']


def test_parse_current_deps_file_gives_dependency_urls():
    """The Str()-using DEPS also goes through the code that reads its dependency URLs"""

    #pylint: disable=protected-access
    deps_globals = validate_patches._parse_deps(_CURRENT_DEPS)
    child_tree = {}
    validate_patches._process_deps_entries(deps_globals, child_tree, Path('.'), True)
    repo, version, grandchild = child_tree[Path('third_party/abseil-cpp')]
    assert repo == 'https://chromium.googlesource.com/chromium/src/third_party/abseil-cpp.git'
    assert version == '0123456789abcdef0123456789abcdef01234567'
    assert grandchild == 'DEPS' # Listed in recursedeps, so its DEPS is fetched when needed


def test_parse_deps_refuses_anything_else():
    """The restricted validation stays: nothing but Var(), Str() and plain data runs"""

    #pylint: disable=protected-access
    for bad_text in (
            "vars = {'a': __import__('os').system('true')}",
            "vars = {'a': Str(__import__('os'))}",
            "vars = {'a': Var(__import__('os'))}",
            "vars = {'a': open('/etc/passwd')}",
            "vars = {'a': Str('x', y=1)}",
            "vars = {'a': Str('x').__class__}",
            "vars = {'a': [x for x in 'ab']}",
            "vars = {'a': (lambda: 1)()}",
            "vars = {'a': ().__class__.__bases__}",
            "import os",
            "vars = {'a': Var('b')['c']}",
            "vars = {'a': 'x' * 2}",
            "vars = {'a': (Str if 1 else Var)('b')}",
    ):
        try:
            validate_patches._parse_deps(bad_text)
        except validate_patches._UnexpectedSyntaxError:
            continue
        raise AssertionError(f'DEPS text was not refused: {bad_text}')


def test_test_patches():
    """Test _dry_check_patched_file"""

    #pylint: disable=protected-access
    set_logging_level(logging.DEBUG)

    orig_file_content = """bye world"""
    series_iter = ['test.patch']

    def _run_test_patches(patch_content):
        with tempfile.TemporaryDirectory() as tmpdirname:
            Path(tmpdirname, 'foobar.txt').write_text(orig_file_content, encoding=ENCODING)
            Path(tmpdirname, 'test.patch').write_text(patch_content, encoding=ENCODING)
            _, patch_cache = validate_patches._load_all_patches(series_iter, Path(tmpdirname))
            required_files = validate_patches._get_required_files(patch_cache)
            files_under_test = validate_patches._retrieve_local_files(required_files,
                                                                      Path(tmpdirname))
            return validate_patches._test_patches(series_iter, patch_cache, files_under_test)

    get_logger().info('Check valid modification')
    patch_content = """--- a/foobar.txt
+++ b/foobar.txt
@@ -1 +1 @@
-bye world
+hello world
"""
    assert not _run_test_patches(patch_content)

    get_logger().info('Check invalid modification')
    patch_content = """--- a/foobar.txt
+++ b/foobar.txt
@@ -1 +1 @@
-hello world
+olleh world
"""
    assert _run_test_patches(patch_content)

    get_logger().info('Check correct removal')
    patch_content = """--- a/foobar.txt
+++ /dev/null
@@ -1 +0,0 @@
-bye world
"""
    assert not _run_test_patches(patch_content)

    get_logger().info('Check incorrect removal')
    patch_content = """--- a/foobar.txt
+++ /dev/null
@@ -1 +0,0 @@
-this line does not exist in foobar
"""
    assert _run_test_patches(patch_content)


if __name__ == '__main__':
    test_test_patches()
