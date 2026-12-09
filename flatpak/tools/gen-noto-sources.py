#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Writes flatpak/fonts/noto-sources.json: the flatpak-builder sources (URL and
SHA-256 of every file) for the Noto fonts that Tor Browser bundles on Linux.

Tor Browser's list is projects/fonts/config in tor-browser-build (the lists
noto_fonts_common and noto_fonts_linux), and its rule for choosing files is in
projects/fonts/build and projects/fonts/fetch-noto-fonts: from every family
directory of the notofonts.github.io monthly release, take the hinted
`*-Regular.ttf` files, except `*UI-Regular.ttf`. This script follows that rule
for the same commit, so the bundled set is the one Tor Browser 16.0 ships.

It needs git and network access. It lists the files with a blob-less fetch
(only the tree of the commit is downloaded), then downloads every font once to
compute its SHA-256. Run it again only when Tor Browser changes its fonts, and
review the diff: a different font set is a different fingerprint.

  python3 flatpak/tools/gen-noto-sources.py            # rewrite the JSON file
  python3 flatpak/tools/gen-noto-sources.py --check    # fail if it is out of date
"""

import argparse
import concurrent.futures
import hashlib
import json
import pathlib
import subprocess
import sys
import tempfile
import urllib.request

# tor-browser-build tag tbb-16.0.4-build2, projects/fonts/config.
NOTO_COMMIT = '0dd6225462349adf863bf50d1a69ead98342e14d'  # noto-monthly-release-2026.02.01
NOTO_REPO = 'https://github.com/notofonts/notofonts.github.io'
NOTO_RAW = 'https://raw.githubusercontent.com/notofonts/notofonts.github.io/' + NOTO_COMMIT

# var/noto_fonts_common
COMMON = '''
NotoSansAdlam NotoSansBalinese NotoSansBamum NotoSansBassaVah NotoSansBatak
NotoSansBengali NotoSansBuginese NotoSansBuhid NotoSansCanadianAboriginal
NotoSansChakma NotoSansCham NotoSansCherokee NotoSansCoptic NotoSansDeseret
NotoSansDevanagari NotoSansElbasan NotoSansEthiopic NotoSansGeorgian
NotoSansGrantha NotoSansGujarati NotoSansGunjalaGondi NotoSansGurmukhi
NotoSansHanifiRohingya NotoSansHanunoo NotoSansKannada NotoSansKhmer
NotoSansJavanese NotoSansKayahLi NotoSansKhojki NotoSansKhudawadi NotoSansLao
NotoSansLepcha NotoSansLimbu NotoSansLisu NotoSansMahajani NotoSansMalayalam
NotoSansMandaic NotoSansMasaramGondi NotoSansMedefaidrin NotoSansMeeteiMayek
NotoSansMendeKikakui NotoSansMiao NotoSansModi NotoSansMongolian NotoSansMro
NotoSansMultani NotoSansNewa NotoSansNewTaiLue NotoSansNKo NotoSansOlChiki
NotoSansOriya NotoSansOsage NotoSansOsmanya NotoSansPahawhHmong
NotoSansPauCinHau NotoSansRejang NotoSansRunic NotoSansSamaritan
NotoSansSaurashtra NotoSansSharada NotoSansShavian NotoSansSinhala
NotoSansSoraSompeng NotoSansSoyombo NotoSansSundanese NotoSansSylotiNagri
NotoSansSymbols2 NotoSansSymbols NotoSansSyriac NotoSansTagalog
NotoSansTagbanwa NotoSansTaiLe NotoSansTaiTham NotoSansTaiViet NotoSansTakri
NotoSansTamil NotoSansTelugu NotoSansThaana NotoSansTifinagh NotoSansTirhuta
NotoSansVai NotoSansWancho NotoSansWarangCiti NotoSansYi
NotoSansZanabazarSquare NotoSerifBalinese NotoSerifBengali NotoSerifDevanagari
NotoSerifDogra NotoSerifEthiopic NotoSerifGeorgian NotoSerifGrantha
NotoSerifGujarati NotoSerifGurmukhi NotoSerifKannada NotoSerifKhmer
NotoSerifKhojki NotoSerifLao NotoSerifMalayalam NotoSerifMyanmar
NotoSerifNPHmong NotoSerifSinhala NotoSerifTamil NotoSerifTelugu
NotoSerifTibetan NotoSerifYezidi
'''.split()

# var/noto_fonts_linux
LINUX = '''
NotoNaskhArabic NotoSansArmenian NotoSansHebrew NotoSansSymbols NotoSansSymbols2
NotoSansThaana NotoSansThai NotoSerifArmenian NotoSerifHebrew NotoSerifThai
'''.split()

OUTPUT = pathlib.Path(__file__).resolve().parent.parent / 'fonts' / 'noto-sources.json'


def list_files():
    """Returns the sorted paths of the fonts Tor Browser's rule selects."""
    with tempfile.TemporaryDirectory() as directory:

        def git(*args):
            return subprocess.run(['git', '-C', directory, *args],
                                  check=True,
                                  capture_output=True,
                                  text=True).stdout

        git('init', '-q')
        git('remote', 'add', 'origin', NOTO_REPO + '.git')
        # No blobs: the listing needs only the tree of the commit.
        git('fetch', '-q', '--depth', '1', '--filter=blob:none', 'origin', NOTO_COMMIT)
        # Without --long: asking for sizes would fetch every blob.
        names = git('ls-tree', '-r', '--name-only', 'FETCH_HEAD').splitlines()
    selected = set()
    for family in sorted(set(COMMON + LINUX)):
        prefix = f'fonts/{family}/hinted/ttf/'
        found = [
            name for name in names
            if name.startswith(prefix) and '/' not in name[len(prefix):]
            and name.endswith('-Regular.ttf') and not name.endswith('UI-Regular.ttf')
        ]
        if not found:
            raise SystemExit(f'no hinted Regular font found for {family}')
        selected.update(found)
    return sorted(selected)


def sha256_of_url(url):
    """Download url and return the SHA-256 of its body."""
    digest = hashlib.sha256()
    with urllib.request.urlopen(url, timeout=120) as response:
        for chunk in iter(lambda: response.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def build():
    """Return the JSON text of all Noto file sources."""
    paths = list_files()
    urls = [f'{NOTO_RAW}/{path}' for path in paths]
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        hashes = list(pool.map(sha256_of_url, urls))
    sources = [{
        'type': 'file',
        'url': url,
        'sha256': digest,
        'dest': 'noto',
    } for url, digest in zip(urls, hashes)]
    return json.dumps(sources, indent=2) + '\n'


def main():
    """Write the sources file, or compare with it when --check is given."""
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--check',
                        action='store_true',
                        help='compare with the file instead of writing it')
    args = parser.parse_args()
    text = build()
    count = len(json.loads(text))
    if args.check:
        if OUTPUT.read_text(encoding='utf-8') != text:
            print(f'{OUTPUT} is out of date', file=sys.stderr)
            return 1
        print(f'{OUTPUT} is up to date')
        return 0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(text, encoding='utf-8')
    print(f'wrote {OUTPUT} ({count} fonts)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
