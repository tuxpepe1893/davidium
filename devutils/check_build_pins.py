#!/usr/bin/env python3
# -*- coding: UTF-8 -*-

# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Check that the build tool pins match what Chromium expects

Chromium's source tarball lacks several prebuilt tools that docker/build/build.sh (and the
Dockerfile) download or provide by hand. Each is pinned to what one Chromium version expects. When
chromium_version.txt moves, a stale pin fails the build late, hours in. This compares the pins with
the Chromium source:

    * TypeScript compiler:  TSC_VERSION in build.sh   - DEPS, third_party/typescript/linux-amd64/src
    * libclang:             LIBCLANG_OBJECT and LIBCLANG_SHA256 in build.sh
                                                      - DEPS, third_party/llvm-libclang (Linux_x64)
    * Node.js:              NODE_VERSION in Dockerfile - third_party/node/update_node_binaries
    * esbuild:              ESBUILD_VERSION_FALLBACK in build.sh
                                                      - devtools-frontend package.json
    * Go (for Dawn):        GO_VERSION in Dockerfile   - at least dawn_go_version in Dawn's DEPS
                                                        and the go line of Dawn's go.mod

The SHA-256 of the TypeScript compiler zip cannot be checked: DEPS names the CIPD version only, and
build.sh verifies the zip against its pinned hash when it downloads it.

The Chromium source comes from a source tree (--tree), or, without it, from Google's servers (the
DEPS files and the few other files named above, for the version in chromium_version.txt).

Exit codes:
    * 0 if every pin matches
    * 1 if a pin does not match, or what it is compared with cannot be found
"""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'utils'))
from _common import get_logger, get_chromium_version

sys.path.pop(0)

sys.path.insert(0, str(Path(__file__).resolve().parent))
from validate_patches import _parse_deps, _get_requests_session, _download_googlesource_file

sys.path.pop(0)

_ROOT_DIR = Path(__file__).resolve().parent.parent
_CHROMIUM_REPO = 'https://chromium.googlesource.com/chromium/src.git'
_TSC_DEPS_PATH = 'src/third_party/typescript/linux-amd64/src'
_LIBCLANG_DEPS_PATH = 'src/third_party/llvm-libclang'
_DAWN_DEPS_PATH = 'src/third_party/dawn'
_DEVTOOLS_DEPS_PATH = 'src/third_party/devtools-frontend/src'


class _PinError(Exception):
    """Raised when something to compare with, or a pin, cannot be found"""


class TreeSource:
    """Reads Chromium files from a source tree"""

    def __init__(self, tree):
        self._tree = Path(tree)

    def describe(self):
        """Returns a short description for messages"""
        return f'source tree {self._tree}'

    def read(self, relative_path, dep=None):
        """Returns the text of a file of the tree. dep is only used by RemoteSource"""
        del dep
        path = self._tree / relative_path
        try:
            return path.read_text(encoding='UTF-8')
        except OSError as exc:
            raise _PinError(f'Cannot read {path}: {exc}') from exc


class RemoteSource:
    """Reads Chromium files from googlesource.com for the Chromium version of this repository"""

    _REPO_PREFIXES = {
        _DAWN_DEPS_PATH: 'third_party/dawn/',
        _DEVTOOLS_DEPS_PATH: 'third_party/devtools-frontend/src/',
    }

    def __init__(self, version):
        self._version = version
        self._session = _get_requests_session()

    def describe(self):
        """Returns a short description for messages"""
        return f'Chromium {self._version} on googlesource.com'

    def read(self, relative_path, dep=None):
        """
        Returns the text of a file. Files of Dawn and DevTools frontend live in their own
        repositories: dep is then (DEPS path, repository URL, revision) of that dependency.
        """
        try:
            if dep is None:
                return _download_googlesource_file(self._session, _CHROMIUM_REPO, self._version,
                                                   relative_path)
            dep_path, repo_url, revision = dep
            prefix = self._REPO_PREFIXES[dep_path]
            return _download_googlesource_file(self._session, repo_url, revision,
                                               relative_path[len(prefix):])
        except Exception as exc: #pylint: disable=broad-except
            raise _PinError(f'Cannot download {relative_path}: {exc!r}') from exc


def _read_pins(build_sh, dockerfile):
    """Returns a dict of the pins found in build.sh and the Dockerfile"""
    build_text = build_sh.read_text(encoding='UTF-8')
    docker_text = dockerfile.read_text(encoding='UTF-8')

    def find(text, pattern, where):
        match = re.search(pattern, text, re.MULTILINE)
        if not match:
            raise _PinError(f'Cannot find the pin matching {pattern!r} in {where}')
        return match.group(1)

    return {
        'tsc_version': find(build_text, r"^TSC_VERSION='?([^'\s#]+)", build_sh),
        'libclang_object': find(build_text, r"^LIBCLANG_OBJECT='?([^'\s#]+)", build_sh),
        'libclang_sha256': find(build_text, r"^LIBCLANG_SHA256='?([0-9A-Fa-f]+)", build_sh),
        'esbuild_version': find(build_text, r"^ESBUILD_VERSION_FALLBACK='?([^'\s#]+)", build_sh),
        'node_version': find(docker_text, r'^ARG NODE_VERSION=(\S+)', dockerfile),
        'go_version': find(docker_text, r'^ARG GO_VERSION=go(\S+)', dockerfile),
    }


def _version_tuple(text):
    """Returns the numbers of a version like 1.26.10 as a tuple"""
    numbers = re.match(r'(\d+(?:\.\d+)*)', text)
    if not numbers:
        raise _PinError(f'Not a version: {text!r}')
    return tuple(int(part) for part in numbers.group(1).split('.'))


def _dep(deps_globals, dep_path):
    """Returns (DEPS path, repository URL, revision) of a git entry in DEPS"""
    try:
        entry = deps_globals['deps'][dep_path]
    except KeyError as exc:
        raise _PinError(f'DEPS has no entry {dep_path}') from exc
    url = entry['url'] if isinstance(entry, dict) else entry
    if '{' in url:
        url = url.format(**deps_globals['vars'])
    repo_url, revision = url.split('@')
    return dep_path, repo_url, revision


def _check_tsc(deps_globals, pins):
    """Returns a list of problems with the TypeScript pin"""
    try:
        packages = deps_globals['deps'][_TSC_DEPS_PATH]['packages']
        wanted = packages[0]['version']
    except (KeyError, IndexError, TypeError):
        return [f'DEPS has no CIPD package for {_TSC_DEPS_PATH}']
    if wanted != f"version:{pins['tsc_version']}":
        return [
            f"TSC_VERSION is 'version:{pins['tsc_version']}' but DEPS wants '{wanted}' for "
            f'{_TSC_DEPS_PATH} (update TSC_VERSION and TSC_SHA256 in docker/build/build.sh)'
        ]
    return []


def _check_libclang(deps_globals, pins):
    """Returns a list of problems with the libclang pin"""
    try:
        objects = deps_globals['deps'][_LIBCLANG_DEPS_PATH]['objects']
    except (KeyError, TypeError):
        return [f'DEPS has no entry {_LIBCLANG_DEPS_PATH}']
    linux = [obj for obj in objects if obj.get('object_name', '').startswith('Linux_x64/')]
    if not linux:
        return [f'DEPS has no Linux_x64 object for {_LIBCLANG_DEPS_PATH}']
    problems = []
    if linux[0]['object_name'] != pins['libclang_object']:
        problems.append(f"LIBCLANG_OBJECT is '{pins['libclang_object']}' but DEPS wants "
                        f"'{linux[0]['object_name']}' (update LIBCLANG_OBJECT and LIBCLANG_SHA256 "
                        'in docker/build/build.sh)')
    if linux[0]['sha256sum'].lower() != pins['libclang_sha256'].lower():
        problems.append(f"LIBCLANG_SHA256 is {pins['libclang_sha256']} but DEPS wants "
                        f"{linux[0]['sha256sum']}")
    return problems


def _check_node(source, pins):
    """Returns a list of problems with the Node.js pin"""
    text = source.read('third_party/node/update_node_binaries')
    match = re.search(r'^NODE_VERSION="?([^"\s]+)', text, re.MULTILINE)
    if not match:
        return ['third_party/node/update_node_binaries has no NODE_VERSION line']
    if match.group(1) != pins['node_version']:
        return [
            f"NODE_VERSION in the Dockerfile is {pins['node_version']} but Chromium expects "
            f'{match.group(1)} (third_party/node/update_node_binaries). Update NODE_VERSION and '
            'NODE_SHA256 in the Dockerfile.'
        ]
    return []


def _check_esbuild(source, deps_globals, pins):
    """Returns a list of problems with the esbuild pin"""
    package_json = json.loads(
        source.read('third_party/devtools-frontend/src/package.json',
                    _dep(deps_globals, _DEVTOOLS_DEPS_PATH)))
    try:
        wanted = package_json['devDependencies']['esbuild']
    except KeyError:
        return ['devtools-frontend package.json has no devDependencies.esbuild']
    if wanted != pins['esbuild_version']:
        return [
            f"ESBUILD_VERSION_FALLBACK is {pins['esbuild_version']} but devtools-frontend wants "
            f'{wanted} (build.sh reads the right one from package.json, and uses the fallback '
            'only if it cannot; update ESBUILD_VERSION_FALLBACK)'
        ]
    return []


def _check_go(source, deps_globals, pins):
    """Returns a list of problems with the Go pin"""
    dawn = _dep(deps_globals, _DAWN_DEPS_PATH)
    dawn_deps = _parse_deps(source.read('third_party/dawn/DEPS', dawn))
    match = re.search(r'@(\d+(?:\.\d+)*)', dawn_deps.get('vars', {}).get('dawn_go_version', ''))
    if not match:
        return ["Dawn's DEPS has no dawn_go_version"]
    wanted = [match.group(1)]
    go_mod = source.read('third_party/dawn/go.mod', dawn)
    match = re.search(r'^go (\d+(?:\.\d+)*)', go_mod, re.MULTILINE)
    if match:
        wanted.append(match.group(1))
    have = _version_tuple(pins['go_version'])
    problems = []
    for need in wanted:
        if have < _version_tuple(need):
            problems.append(f"GO_VERSION in the Dockerfile is go{pins['go_version']} but Dawn "
                            f'needs at least go{need} (dawn_go_version in its DEPS, or the go '
                            'line of its go.mod). Update GO_VERSION and GO_SHA256.')
    return problems


def check_build_pins(source, build_sh, dockerfile):
    """
    Compares the pins in build_sh and dockerfile (Paths) with the Chromium source.

    source is a TreeSource or RemoteSource. Returns a list of problems; empty means all is fine.
    """
    pins = _read_pins(build_sh, dockerfile)
    deps_globals = _parse_deps(source.read('DEPS'))
    problems = []
    problems += _check_tsc(deps_globals, pins)
    problems += _check_libclang(deps_globals, pins)
    problems += _check_node(source, pins)
    problems += _check_esbuild(source, deps_globals, pins)
    problems += _check_go(source, deps_globals, pins)
    return problems


def main():
    """CLI entrypoint"""

    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--tree',
                        type=Path,
                        help='Chromium source tree to compare with. Default: download the '
                        'files from googlesource.com for the version in chromium_version.txt')
    parser.add_argument('--build-sh',
                        type=Path,
                        default=_ROOT_DIR / 'docker' / 'build' / 'build.sh',
                        help='Build script with the pins. Default: %(default)s')
    parser.add_argument('--dockerfile',
                        type=Path,
                        default=_ROOT_DIR / 'Dockerfile',
                        help='Dockerfile with the pins. Default: %(default)s')
    parser.add_argument('--chromium-version',
                        help='Chromium version for the download. Default: chromium_version.txt')
    args = parser.parse_args()

    if args.tree:
        source = TreeSource(args.tree)
    else:
        source = RemoteSource(args.chromium_version or get_chromium_version())
    try:
        problems = check_build_pins(source, args.build_sh, args.dockerfile)
    except _PinError as exc:
        get_logger().error('%s', exc)
        sys.exit(1)
    for problem in problems:
        get_logger().error('%s', problem)
    if problems:
        sys.exit(1)
    get_logger().info('Build pins match %s', source.describe())
    sys.exit(0)


if __name__ == '__main__':
    main()
