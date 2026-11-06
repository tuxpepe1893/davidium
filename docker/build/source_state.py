#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""Bookkeeping that lets docker/build/build.sh keep a built source tree and its out/ directory.

A build starts from a downloaded Chromium tree, applies davidium's patches and branding, and then
substitutes domains. Redoing that from the tarball touches every file, so ninja recompiles everything.
When only davidium's own patches, branding or domain lists changed, the tree can be moved to the new
state in place instead. This script holds the parts of that which are easier to write and test in
Python than in shell:

  keys          digests of the build inputs: upstream (Chromium, pruning, toolchain), patches, domsub
  decide        compare them with the ones the tree was built from and say what to do:
                  resume        nothing is built yet, or a fresh preparation was interrupted cleanly
                  current       the tree is already at the current inputs
                  incremental   only patches/branding/domain lists changed: update the tree in place
                  fresh         anything else: extract the tarball again (out/ goes with the old tree)
  begin / complete              record that a tree is being prepared / is ready, with its keys
  targets                       the files the patches and the branding step write
  snapshot / restore            keep the pristine version of those files / put it back
  record / fix-mtimes           keep (hash, mtime) of files that an update rewrites, and give the
                                unchanged ones their old mtime back, so ninja sees only real changes
  check-touched                 fail if the patches wrote a file that is not in the target list

The in-place update is only taken when every check says it is safe, and any doubt means fresh.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tarfile

# File names inside the state directory ($WORK/state).
KEYS = 'keys.json'
PATCHBASE = 'patchbase'
PATCHBASE_MANIFEST = 'patchbase.json'
RECORD = 'mtimes.json'
UPDATING = 'UPDATING'

SOURCE_STEPS = ('download', 'prune', 'patch', 'toolchain', 'prebuilts', 'domsub')
IGNORED_NAMES = {'__pycache__', '.DS_Store'}
HUNK = re.compile(r'^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@')


class StateError(Exception):
    """The recorded state cannot be trusted; the caller falls back to a fresh extraction."""


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as stream:
        for block in iter(lambda: stream.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def _files_below(root, base):
    """All regular files below base (a file or a directory), as paths relative to root."""
    path = root / base
    if path.is_file():
        yield Path(base)
    elif path.is_dir():
        for current, directories, names in os.walk(path):
            directories[:] = sorted(d for d in directories if d not in IGNORED_NAMES)
            for name in sorted(names):
                if name not in IGNORED_NAMES and not name.endswith('.pyc'):
                    yield (Path(current) / name).relative_to(root)


def digest_of(root, bases, extra=''):
    """One digest over the relative names and contents of the files below the given bases."""
    digest = hashlib.sha256()
    digest.update(extra.encode())
    for base in bases:
        for relative in _files_below(root, base):
            digest.update(('%s\0%s\n' % (relative.as_posix(), sha256_file(root / relative))).encode())
    return digest.hexdigest()


def keys(repo, toolchain_digest='', sysroots=''):
    """The input digests of the current checkout. toolchain_digest covers the shell code and the pinned
    versions of the steps that fetch Chromium and its toolchain (build.sh computes it)."""
    repo = Path(repo)
    return {
        'upstream':
        digest_of(repo, ('chromium_version.txt', 'downloads.ini', 'pruning.list', 'utils/downloads.py',
                         'utils/prune_binaries.py'),
                  extra=toolchain_digest),
        'patches':
        digest_of(repo, ('patches', 'resources/branding', 'docker/build/apply_branding.py', 'utils/patches.py')),
        'domsub':
        digest_of(repo, ('domain_regex.list', 'domain_substitution.list', 'utils/domain_substitution.py')),
        'sysroots':
        sorted(sysroots.split()),
    }


def tree_key(current):
    """One digest for "the source tree these inputs produce"."""
    return hashlib.sha256(json.dumps([current['upstream'], current['patches'],
                                      current['domsub']]).encode()).hexdigest()


def read_json(path):
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return None


def write_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.tmp')
    temporary.write_text(json.dumps(value, indent=1, sort_keys=True) + '\n')
    os.replace(temporary, path)


def decide(current, state, stamps, cache_present=True, force_fresh=False):
    """(action, reason). stamps is the set of source step names that have a stamp."""
    state = Path(state)
    if force_fresh:
        return 'fresh', 'DAVIDIUM_FRESH is set'
    if (state / UPDATING).exists():
        return 'fresh', 'an earlier in-place update did not finish, the tree is in an unknown state'
    stored = read_json(state / KEYS)
    if not stamps and not stored:
        return 'resume', 'no source tree yet'
    if stored is None or stored.get('version') != 1:
        return 'fresh', 'the tree has no recorded inputs (built by an older build.sh)'
    if 'download' not in stamps:
        return 'fresh', 'the source tree is not (completely) extracted'
    if not set(current['sysroots']) <= set(stored.get('sysroots', [])):
        return 'fresh', 'a Debian sysroot is missing from the tree and can only be fetched before domain substitution'
    if stored['upstream'] != current['upstream']:
        return 'fresh', 'Chromium, its download or pruning list, or the toolchain steps changed'
    changed = [name for name in ('patches', 'domsub') if stored[name] != current[name]]
    if not stored.get('complete'):
        if not changed:
            return 'resume', 'source preparation was interrupted between steps'
        return 'fresh', 'the inputs changed while the source preparation was unfinished'
    if set(stamps) != set(SOURCE_STEPS):
        return 'fresh', 'a source step stamp is missing from a prepared tree'
    if not changed:
        return 'current', 'the source tree matches the inputs'
    manifest = read_json(state / PATCHBASE_MANIFEST)
    if not manifest or manifest.get('patches') != stored['patches'] or not (state / PATCHBASE).is_dir():
        return 'fresh', 'no pristine copy of the patched files was kept'
    if not cache_present:
        return 'fresh', 'the domain substitution cache is missing, so substitution cannot be undone'
    return 'incremental', '%s changed' % ' and '.join(changed)


def _patch_path(header):
    """The tree path of a '--- a/x' / '+++ b/x' header (-p1), or None for /dev/null."""
    name = header.split('\t')[0].strip()
    if name == '/dev/null':
        return None
    parts = name.split('/', 1)
    if len(parts) != 2 or not parts[1]:
        raise StateError('cannot read the file name in patch header %r' % header)
    return parts[1]


def patch_files(text):
    """[(path, created)] for each file a unified diff changes. Hunk bodies are skipped by their line
    counts, because a removed line "-- x" looks like a "--- x" file header."""
    lines = text.splitlines()
    found = []
    index = 0
    while index < len(lines):
        line = lines[index]
        if line.startswith('--- ') and index + 1 < len(lines) and lines[index + 1].startswith('+++ '):
            old, new = _patch_path(line[4:]), _patch_path(lines[index + 1][4:])
            target = new if new is not None else old
            if target is None:
                raise StateError('a patch has a file header without a path')
            found.append((target, old is None))
            index += 2
        elif HUNK.match(line):
            match = HUNK.match(line)
            old_left = int(match.group(1)) if match.group(1) is not None else 1
            new_left = int(match.group(2)) if match.group(2) is not None else 1
            index += 1
            while index < len(lines) and (old_left > 0 or new_left > 0):
                kind = lines[index][:1]
                if kind == '-':
                    old_left -= 1
                elif kind == '+':
                    new_left -= 1
                elif kind in (' ', ''):
                    old_left -= 1
                    new_left -= 1
                index += 1
        else:
            index += 1
    return found


def series_targets(repo):
    """(touched, created): the files the patch series writes (relative to the source tree) and the
    subset that is created by a patch that starts from /dev/null."""
    repo = Path(repo)
    touched, created = set(), set()
    for line in (repo / 'patches' / 'series').read_text(encoding='utf-8').splitlines():
        line = line.strip().split(' #')[0]
        if not line or line.startswith('#'):
            continue
        text = (repo / 'patches' / line).read_text(encoding='utf-8', errors='surrogateescape')
        for target, is_new in patch_files(text):
            touched.add(target)
            if is_new:
                created.add(target)
    return touched, created


def branding_targets(src, repo):
    """The files apply_branding.py overwrites in the tree."""
    sys.path.insert(0, str(Path(repo) / 'docker' / 'build'))
    try:
        import apply_branding  # pylint: disable=import-outside-toplevel
        return {
            path.as_posix()
            for path in apply_branding.destinations(Path(src), Path(repo) / 'resources' / 'branding')
        }
    finally:
        sys.path.pop(0)


def all_targets(src, repo):
    touched, created = series_targets(repo)
    return touched | branding_targets(src, repo), created


def snapshot(src, repo, state):
    """Keep the pristine version of every file the patches and branding step will write.
    Must run on the unpatched tree."""
    src, state = Path(src), Path(state)
    touched, created = all_targets(src, repo)
    base = state / PATCHBASE
    if base.exists():
        shutil.rmtree(base)
    kept, absent = [], []
    for relative in sorted(touched):
        source = src / relative
        if source.is_symlink() or not source.exists():
            absent.append(relative)
            continue
        destination = base / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, destination)
        kept.append(relative)
    unexpected = sorted(created & set(kept))
    if unexpected:
        raise StateError('patches create files that already exist in the tree: %s' % ', '.join(unexpected[:5]))
    write_json(state / PATCHBASE_MANIFEST, {
        'version': 1,
        'patches': keys(repo)['patches'],
        'files': kept,
        'absent': absent,
    })
    return len(kept), len(absent)


def restore(src, state):
    """Put the pristine files back and remove the files the patches created."""
    src, state = Path(src), Path(state)
    manifest = read_json(state / PATCHBASE_MANIFEST)
    if not manifest:
        raise StateError('no patchbase manifest')
    for relative in manifest['files']:
        saved = state / PATCHBASE / relative
        if not saved.is_file():
            raise StateError('the pristine copy of %s is missing' % relative)
        destination = src / relative
        if destination.is_symlink():
            destination.unlink()
        shutil.copy2(saved, destination)
    for relative in manifest['absent']:
        path = src / relative
        if path.is_symlink() or path.exists():
            path.unlink()
    return len(manifest['files']), len(manifest['absent'])


def check_touched(src, repo, since_ns):
    """Fail if a file other than the expected targets was written since since_ns."""
    src = Path(src)
    expected, _ = all_targets(src, repo)
    unexpected = []
    for current, directories, names in os.walk(src):
        if Path(current) == src:
            directories[:] = [d for d in directories if d not in ('out', '.git')]
        for name in names:
            path = Path(current) / name
            try:
                if path.lstat().st_mtime_ns >= since_ns and path.relative_to(src).as_posix() not in expected:
                    unexpected.append(path.relative_to(src).as_posix())
            except OSError:
                continue
    if unexpected:
        raise StateError('files changed that are not patch or branding targets (target list too small?): %s' %
                         ', '.join(sorted(unexpected)[:10]))
    return len(expected)


def substituted_files(cache):
    """The files an applied domain substitution changed, from its cache (originals under orig/)."""
    if not cache or not Path(cache).is_file():
        return set()
    with tarfile.open(cache, 'r:*') as archive:
        return {member.name[len('orig/'):] for member in archive if member.name.startswith('orig/')}


def record(src, repo, state, domsub_cache=None):
    """Remember (hash, mtime) of every file an in-place update may rewrite: the old and new patch
    targets, the files the applied substitution changed and the current domain-substitution list."""
    src, repo, state = Path(src), Path(repo), Path(state)
    candidates = set(all_targets(src, repo)[0])
    manifest = read_json(state / PATCHBASE_MANIFEST) or {}
    candidates |= set(manifest.get('files', [])) | set(manifest.get('absent', []))
    candidates |= substituted_files(domsub_cache)
    candidates |= {
        line.strip() for line in (repo / 'domain_substitution.list').read_text().splitlines() if line.strip()
    }
    saved = {}
    for relative in sorted(candidates):
        path = src / relative
        if path.is_symlink() or not path.is_file():
            continue
        info = path.stat()
        saved[relative] = [sha256_file(path), info.st_atime_ns, info.st_mtime_ns]
    write_json(state / RECORD, saved)
    return len(saved)


def fix_mtimes(src, state):
    """Give files whose content did not change their old timestamps back. A file whose content did
    change gets the current time: a file restored to its pristine content carries the old timestamp
    of the tarball, which is older than the object files built from the patched version, and ninja
    would keep them."""
    src, state = Path(src), Path(state)
    saved = read_json(state / RECORD)
    if saved is None:
        raise StateError('no recorded timestamps')
    same = changed = 0
    for relative, (digest, atime, mtime) in saved.items():
        path = src / relative
        if path.is_symlink() or not path.is_file():
            continue
        if sha256_file(path) == digest:
            os.utime(path, ns=(atime, mtime))
            same += 1
        else:
            os.utime(path)
            changed += 1
    (state / RECORD).unlink()
    return same, changed


def build_parser():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)

    def command(name, *options):
        p = sub.add_parser(name)
        for option in options:
            p.add_argument(option, required=True)
        return p

    for name in ('keys', 'decide', 'begin'):
        p = command(name, '--repo')
        p.add_argument('--toolchain-digest', default='')
        p.add_argument('--sysroots', default='')
        if name != 'keys':
            p.add_argument('--state', required=True)
        if name == 'decide':
            p.add_argument('--stamps', required=True, help='directory with the step stamps')
            p.add_argument('--no-domsub-cache', action='store_true')
            p.add_argument('--fresh', action='store_true')
    command('complete', '--state')
    p = sub.add_parser('tree-key', help='digest of the stored (--state) or the current (--repo) inputs')
    p.add_argument('--state')
    p.add_argument('--repo')
    p.add_argument('--toolchain-digest', default='')
    p.add_argument('--sysroots', default='')
    command('targets', '--repo', '--src')
    command('snapshot', '--repo', '--src', '--state')
    p = command('record', '--repo', '--src', '--state')
    p.add_argument('--domsub-cache')
    command('restore', '--src', '--state')
    command('fix-mtimes', '--src', '--state')
    p = command('check-touched', '--repo', '--src')
    p.add_argument('--since-ns', type=int, required=True)
    return parser


def run(args):
    if args.command == 'keys':
        print(json.dumps(keys(args.repo, args.toolchain_digest, args.sysroots), indent=1, sort_keys=True))
    elif args.command == 'decide':
        current = keys(args.repo, args.toolchain_digest, args.sysroots)
        stamps = {step for step in SOURCE_STEPS if (Path(args.stamps) / step).is_file()}
        print(*decide(current, args.state, stamps, not args.no_domsub_cache, args.fresh))
    elif args.command == 'begin':
        write_json(
            Path(args.state) / KEYS,
            dict(keys(args.repo, args.toolchain_digest, args.sysroots), version=1, complete=False))
    elif args.command == 'complete':
        stored = read_json(Path(args.state) / KEYS)
        if not stored:
            raise StateError('no keys to complete')
        stored['complete'] = True
        write_json(Path(args.state) / KEYS, stored)
    elif args.command == 'tree-key':
        if args.repo:
            print(tree_key(keys(args.repo, args.toolchain_digest, args.sysroots)))
        else:
            stored = read_json(Path(args.state) / KEYS) if args.state else None
            if not stored or not stored.get('complete'):
                raise StateError('the source tree is not prepared')
            print(tree_key(stored))
    elif args.command == 'targets':
        touched, created = all_targets(args.src, args.repo)
        for relative in sorted(touched):
            print(('+ ' if relative in created else '  ') + relative)
    elif args.command == 'snapshot':
        print('kept %d files, %d do not exist yet' % snapshot(args.src, args.repo, args.state))
    elif args.command == 'restore':
        print('restored %d files, removed up to %d created ones' % restore(args.src, args.state))
    elif args.command == 'record':
        print('recorded %d files' % record(args.src, args.repo, args.state, args.domsub_cache))
    elif args.command == 'fix-mtimes':
        print('%d files unchanged (old timestamp restored), %d changed' % fix_mtimes(args.src, args.state))
    elif args.command == 'check-touched':
        print('patches and branding wrote only the %d expected files' % check_touched(args.src, args.repo, args.since_ns))


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        run(args)
    except StateError as error:
        print('source_state: %s' % error, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
