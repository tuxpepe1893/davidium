# -*- coding: UTF-8 -*-

# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Test check_build_pins.py"""

import json
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import check_build_pins

sys.path.pop(0)

_BUILD_SH = """\
TSC_VERSION='2@7.0.2'  # third_party/typescript/linux-amd64/src in DEPS
TSC_SHA256=848c8198d586273d0cd6f21c66d52510c27bdecd03954d9acc5a0c95894a0a71
LIBCLANG_OBJECT='Linux_x64/rust-libclang-aaa-1.tar.xz'
LIBCLANG_SHA256=505dfa0b8c6c7abb332437c83e1ba169595e53aa8eef8f0aa1ea7adce4576835
ESBUILD_VERSION_FALLBACK='0.28.2'
"""

_DOCKERFILE = """\
ARG NODE_VERSION=v24.12.0
ARG GO_VERSION=go1.26.10
"""

_DEPS = """\
vars = {'chromium_git': 'https://chromium.googlesource.com'}
deps = {
  'src/third_party/typescript/linux-amd64/src': {
    'dep_type': 'cipd',
    'packages': [{'package': 'chromium/third_party/typescript/linux-amd64',
                  'version': 'version:2@7.0.2'}],
  },
  'src/third_party/llvm-libclang': {
    'dep_type': 'gcs',
    'objects': [
      {'object_name': 'Linux_x64/rust-libclang-aaa-1.tar.xz',
       'sha256sum': '505dfa0b8c6c7abb332437c83e1ba169595e53aa8eef8f0aa1ea7adce4576835'},
      {'object_name': 'Mac/rust-libclang-aaa-1.tar.xz', 'sha256sum': '00'},
    ],
  },
  'src/third_party/dawn': Var('chromium_git') + '/dawn.git@1111',
  'src/third_party/devtools-frontend/src': Var('chromium_git') + '/devtools.git@2222',
}
"""

_DAWN_DEPS = """\
vars = {'dawn_go_version': Str('version:3@1.26.6')}
"""


def _make_tree(tree, node='v24.12.0', go_mod='go 1.26'):
    files = {
        'DEPS': _DEPS,
        'third_party/node/update_node_binaries': f'set -eu\nNODE_VERSION="{node}"\n',
        'third_party/dawn/DEPS': _DAWN_DEPS,
        'third_party/dawn/go.mod': f'module dawn\n\n{go_mod}\n',
        'third_party/devtools-frontend/src/package.json': json.dumps(
            {'devDependencies': {
                'esbuild': '0.28.2'
            }}),
    }
    for name, content in files.items():
        path = tree / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='UTF-8')


def _run(build_sh=_BUILD_SH, dockerfile=_DOCKERFILE, **tree_options):
    with tempfile.TemporaryDirectory() as tmpdirname:
        tmp = Path(tmpdirname)
        _make_tree(tmp / 'tree', **tree_options)
        (tmp / 'build.sh').write_text(build_sh, encoding='UTF-8')
        (tmp / 'Dockerfile').write_text(dockerfile, encoding='UTF-8')
        return check_build_pins.check_build_pins(check_build_pins.TreeSource(tmp / 'tree'),
                                                 tmp / 'build.sh', tmp / 'Dockerfile')


def test_matching_pins():
    """No problem is reported when every pin matches"""
    assert _run() == []


def test_go_may_be_newer_than_dawn_needs():
    """A newer patch release of Go is fine, an older one is not"""
    assert _run(dockerfile=_DOCKERFILE.replace('go1.26.10', 'go1.27.0')) == []
    problems = _run(dockerfile=_DOCKERFILE.replace('go1.26.10', 'go1.26.5'))
    assert len(problems) == 1 and 'GO_VERSION' in problems[0]
    problems = _run(go_mod='go 1.27')
    assert len(problems) == 1 and 'go1.27' in problems[0]


def test_stale_pins_are_reported():
    """Each pin that differs from the Chromium source is reported"""
    problems = _run(build_sh=_BUILD_SH.replace('2@7.0.2', '2@7.0.1'))
    assert len(problems) == 1 and 'TSC_VERSION' in problems[0]
    problems = _run(build_sh=_BUILD_SH.replace('-aaa-', '-bbb-'))
    assert len(problems) == 1 and 'LIBCLANG_OBJECT' in problems[0]
    problems = _run(build_sh=_BUILD_SH.replace('505dfa0b', '505dfa0c'))
    assert len(problems) == 1 and 'LIBCLANG_SHA256' in problems[0]
    problems = _run(build_sh=_BUILD_SH.replace("'0.28.2'", "'0.28.1'"))
    assert len(problems) == 1 and 'ESBUILD_VERSION_FALLBACK' in problems[0]
    problems = _run(node='v24.13.0')
    assert len(problems) == 1 and 'NODE_VERSION' in problems[0]


def test_all_problems_are_reported_at_once():
    """A Chromium update that moves several pins shows all of them in one run"""
    problems = _run(build_sh=_BUILD_SH.replace('2@7.0.2', '2@7.0.1').replace("'0.28.2'", "'0.1'"),
                    node='v25.0.0')
    assert len(problems) == 3
