# syntax=docker/dockerfile:1.7
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Two targets:
#
#   build-env  Everything needed to build davidium. Run docker/build/build.sh in
#              it (see docker-compose.yml, service "build"). Building takes
#              hours and about 60 GB, so it is a run step, not an image layer.
#   runtime    The finished browser with Tor, noVNC and the MCP server. Needs
#              the build output in build/work/dist (made by the build service).
#              Tor is built from source in the tor-build stage (the same version
#              and options as the Flatpak), the fonts are the Tor Browser font
#              set (fonts stage, the list of the Flatpak manifest), and the en-US
#              spell-check dictionary is the one of the Flatpak (dictionary stage).
#
# The build runs on linux/amd64 hosts. It builds the amd64 browser by default and can
# cross-compile the Linux arm64 browser (TARGET_CPU=arm64, see docker/build/build.sh).
# The runtime image below is amd64 only; it does not take the arm64 output.

ARG UBUNTU=ubuntu:24.04

# ---------------------------------------------------------------------------
FROM ${UBUNTU} AS build-env

ARG NODE_VERSION=v24.12.0
ARG NODE_SHA256=bdebee276e58d0ef5448f3d5ac12c67daa963dd5e0a9bb621a53d1cefbc852fd

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bison build-essential ca-certificates ccache clang-format curl flex git gperf \
      ninja-build patch perl pkg-config python3 python3-setuptools \
      xz-utils zip zstd \
 && rm -rf /var/lib/apt/lists/*

# Programs built during the build (the V8 snapshot generator) run on this
# machine and load the shared libraries a browser needs.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libcups2t64 \
      libdbus-1-3 libdrm2 libfontconfig1 libgbm1 libglib2.0-0t64 libgtk-3-0t64 \
      libnspr4 libnss3 libpango-1.0-0 libx11-6 libxcomposite1 libxdamage1 \
      libxext6 libxfixes3 libxkbcommon0 libxrandr2 \
 && rm -rf /var/lib/apt/lists/*

# Node.js is not in the source tarball. Verified against a pinned checksum.
RUN curl -fsSL "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-x64.tar.xz" \
      -o /tmp/node.tar.xz \
 && echo "${NODE_SHA256}  /tmp/node.tar.xz" | sha256sum -c - \
 && mkdir -p /opt/node && tar -xJf /tmp/node.tar.xz -C /opt/node --strip-components=1 \
 && rm /tmp/node.tar.xz
ENV PATH=/opt/node/bin:$PATH

# Go, for Dawn's code generators (Dawn expects 1.26 or newer).
ARG GO_VERSION=go1.26.10
ARG GO_SHA256=ccfe7ae822d2c2f41f4fe7c956199967a4dac22d0ee0d2b2bfdb440aab3b20c5
RUN curl -fsSL "https://go.dev/dl/${GO_VERSION}.linux-amd64.tar.gz" -o /tmp/go.tar.gz \
 && echo "${GO_SHA256}  /tmp/go.tar.gz" | sha256sum -c - \
 && tar -xzf /tmp/go.tar.gz -C /opt && rm /tmp/go.tar.gz
ENV PATH=/opt/go/bin:$PATH

# Build as an ordinary user so build output is not owned by root on the host.
ARG BUILD_UID=1000
RUN userdel -r ubuntu 2>/dev/null || true \
 && useradd --create-home --uid ${BUILD_UID} --shell /bin/bash builder
USER builder
WORKDIR /davidium
ENTRYPOINT ["/davidium/docker/build/build.sh"]

# ---------------------------------------------------------------------------
# Tor, built from source, the way flatpak/io.github.tuxpepe1893.Davidium.yml builds it:
# the same libevent and tor versions (the ones of Tor Browser 16.0.4, tor-browser-build
# tag tbb-16.0.4-build2) and the same configure options. The differences: OpenSSL, zlib,
# xz and zstd are Ubuntu's (the Flatpak uses the Freedesktop runtime's), and libevent is
# linked statically so that the image needs no copy of it. Keep the versions and the
# checksums in step with the manifest. --enable-gpl is what Tor Browser builds with; it
# makes the tor program GPL (it is a separate program that the browser starts; see NOTICE).
FROM ${UBUNTU} AS tor-build

ARG LIBEVENT_VERSION=2.1.13-stable
ARG LIBEVENT_SHA256=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c
ARG TOR_VERSION=0.4.9.18
ARG TOR_SHA256=d40321e3b9fadd8783e2c9d1606586592f2c65184b1c6e81d1fbe3fd586cdc59
# The pluggable transport clients (lyrebird for obfs4, meek and webtunnel, and Snowflake;
# conjure-client) and their pt_config.json come from the tor expert bundle of Tor Browser
# 16.0.4, the way Tor Browser ships them next to tor. Only those files are taken from it:
# tor itself is built above. The SHA-256 sums are the ones in sha256sums-signed-build.txt in
# https://archive.torproject.org/tor-package-archive/torbrowser/16.0.4/ and were checked
# against the downloaded files. Keep them in step with flatpak/*.yml (same version, same sums).
ARG TOR_EXPERT_BUNDLE_VERSION=16.0.4
ARG TOR_EXPERT_BUNDLE_SHA256_X86_64=a5ac5838df392c793e98170ff86b4de01d85e9ac11a6471e5c8b6b60c83fc6c7
ARG TOR_EXPERT_BUNDLE_SHA256_AARCH64=e0d3c391e5e94a9052e2a88c3d37548923b6f4a1b6011645d399a0ee7932ce98

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl liblzma-dev libssl-dev libzstd-dev \
      zlib1g-dev \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL "https://github.com/libevent/libevent/releases/download/release-${LIBEVENT_VERSION}/libevent-${LIBEVENT_VERSION}.tar.gz" \
      -o /tmp/libevent.tar.gz \
 && echo "${LIBEVENT_SHA256}  /tmp/libevent.tar.gz" | sha256sum -c - \
 && mkdir /tmp/libevent && tar -xzf /tmp/libevent.tar.gz -C /tmp/libevent --strip-components=1 \
 && cd /tmp/libevent \
 && ./configure --prefix=/opt/libevent --disable-samples --disable-libevent-regress \
      --disable-openssl \
 && make -j"$(nproc)" && make install \
 && rm -rf /tmp/libevent /tmp/libevent.tar.gz

RUN curl -fsSL "https://dist.torproject.org/tor-${TOR_VERSION}.tar.gz" -o /tmp/tor.tar.gz \
 && echo "${TOR_SHA256}  /tmp/tor.tar.gz" | sha256sum -c - \
 && mkdir /tmp/tor && tar -xzf /tmp/tor.tar.gz -C /tmp/tor --strip-components=1 \
 && cd /tmp/tor \
 && ./configure --enable-gpl --disable-asciidoc --disable-manpage --disable-html-manual \
      --disable-unittests --disable-system-torrc --disable-systemd --enable-lzma \
      --enable-zstd --enable-static-libevent --with-libevent-dir=/opt/libevent \
 && make -j"$(nproc)" \
 && install -Dm755 -s src/app/tor /out/tor/tor \
 && install -Dm644 src/config/geoip /out/tor/geoip \
 && install -Dm644 src/config/geoip6 /out/tor/geoip6 \
 && install -Dm644 LICENSE /out/licenses/tor-LICENSE.txt \
 && rm -rf /tmp/tor /tmp/tor.tar.gz

# License notes for NOTICE: conjure-client contains an LGPL-3.0 library (github.com/sergeyfrolov/bsbuffer,
# see conjure-client-LICENSES.txt) and lyrebird has Apache-2.0 components. Both are separate programs
# that the browser starts, not linked into it. Their license texts are installed below.
# The browser looks for the transports at tor/pluggable_transports/ next to tor/tor, and starts
# tor with that tor/ directory as its working directory (chrome/browser/davidium/tor_service.cc).
RUN case "$(dpkg --print-architecture)" in \
      amd64) bundle_arch=x86_64; bundle_sha256="${TOR_EXPERT_BUNDLE_SHA256_X86_64}" ;; \
      arm64) bundle_arch=aarch64; bundle_sha256="${TOR_EXPERT_BUNDLE_SHA256_AARCH64}" ;; \
      *) echo "no pluggable transports are pinned for $(dpkg --print-architecture)" >&2; exit 1 ;; \
    esac \
 && curl -fsSL "https://archive.torproject.org/tor-package-archive/torbrowser/${TOR_EXPERT_BUNDLE_VERSION}/tor-expert-bundle-linux-${bundle_arch}-${TOR_EXPERT_BUNDLE_VERSION}.tar.gz" \
      -o /tmp/tor-expert-bundle.tar.gz \
 && echo "${bundle_sha256}  /tmp/tor-expert-bundle.tar.gz" | sha256sum -c - \
 && mkdir /tmp/tor-expert-bundle && tar -xzf /tmp/tor-expert-bundle.tar.gz -C /tmp/tor-expert-bundle \
 && cd /tmp/tor-expert-bundle \
 && install -Dm755 tor/pluggable_transports/lyrebird /out/tor/pluggable_transports/lyrebird \
 && install -Dm755 tor/pluggable_transports/conjure-client /out/tor/pluggable_transports/conjure-client \
 && install -Dm644 tor/pluggable_transports/pt_config.json /out/tor/pluggable_transports/pt_config.json \
 && install -Dm644 docs/lyrebird.txt /out/licenses/lyrebird-LICENSES.txt \
 && install -Dm644 docs/conjure.txt /out/licenses/conjure-client-LICENSES.txt \
 && rm -rf /tmp/tor-expert-bundle /tmp/tor-expert-bundle.tar.gz

# ---------------------------------------------------------------------------
# The font set of Tor Browser 16.0 (fonts only; the browser sees nothing else, see
# fonts.conf below). The list and the checksums are read from the Flatpak manifest, so
# both builds ship the same fonts; every file is checked against its SHA-256.
FROM ${UBUNTU} AS fonts

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates python3 python3-yaml \
 && rm -rf /var/lib/apt/lists/*
COPY flatpak/io.github.tuxpepe1893.Davidium.yml /src/flatpak/
COPY flatpak/fonts/ /src/flatpak/fonts/
COPY docker/runtime/fetch-fonts.py /src/docker/runtime/
RUN python3 -I /src/docker/runtime/fetch-fonts.py \
      --manifest /src/flatpak/io.github.tuxpepe1893.Davidium.yml \
      --fonts-dir /out/fonts --licenses-dir /out/licenses

# ---------------------------------------------------------------------------
# The en-US spell-check dictionary, the way flatpak/io.github.tuxpepe1893.Davidium.yml (module
# spellcheck-dictionary) ships it. Chromium downloads dictionaries from Google, which davidium
# turns off, so the browser carries the one it needs; Tor Browser does the same. It is
# en-US-10-2.bdic of Chromium's hunspell_dictionaries repository, at the revision that
# Chromium's DEPS pins for this Chromium version (src/third_party/hunspell_dictionaries).
# The repository serves a file as base64 text only, so it is decoded here and checked against
# the SHA-256 of the decoded file. The browser reads <exe dir>/Dictionaries/en-US-10-2.bdic.
# README_en_US.txt carries the notices of the word list (SCOWL and Ispell, among others) and
# is installed as the license text. Keep the values in step with the manifest;
# docker/components/check_updates.py compares them.
FROM ${UBUNTU} AS dictionary

ARG HUNSPELL_REVISION=eb106bd524eea61487644fffeec0d229fa41791a
ARG HUNSPELL_EN_US_FILE=en-US-10-2.bdic
ARG HUNSPELL_EN_US_SHA256=b0d80e6b6c5491879365e176ecbd98074602a663429bcfcfb0a5a8375c051f13
ARG HUNSPELL_EN_US_README_SHA256=168b4c01cb841f766a72f310b065c04d09cff46376c37a81d799593ce751c371

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates coreutils curl \
 && rm -rf /var/lib/apt/lists/*
RUN base="https://chromium.googlesource.com/chromium/deps/hunspell_dictionaries/+/${HUNSPELL_REVISION}" \
 && curl -fsSL "${base}/${HUNSPELL_EN_US_FILE}?format=TEXT" -o /tmp/dictionary.base64 \
 && base64 -d /tmp/dictionary.base64 >"/tmp/${HUNSPELL_EN_US_FILE}" \
 && echo "${HUNSPELL_EN_US_SHA256}  /tmp/${HUNSPELL_EN_US_FILE}" | sha256sum -c - \
 && curl -fsSL "${base}/README_en_US.txt?format=TEXT" -o /tmp/readme.base64 \
 && base64 -d /tmp/readme.base64 >/tmp/README_en_US.txt \
 && echo "${HUNSPELL_EN_US_README_SHA256}  /tmp/README_en_US.txt" | sha256sum -c - \
 && install -Dm644 "/tmp/${HUNSPELL_EN_US_FILE}" "/out/Dictionaries/${HUNSPELL_EN_US_FILE}" \
 && install -Dm644 /tmp/README_en_US.txt /out/licenses/hunspell-en_US-README.txt \
 && rm -f /tmp/dictionary.base64 /tmp/readme.base64 "/tmp/${HUNSPELL_EN_US_FILE}" /tmp/README_en_US.txt

# ---------------------------------------------------------------------------
FROM ${UBUNTU} AS runtime

ENV DEBIAN_FRONTEND=noninteractive
# Tor comes from the tor-build stage, and the fonts from the fonts stage (no fonts-*
# packages: the browser must see only the Tor Browser set). libssl3t64, libzstd1, liblzma5
# and zlib1g are what that tor links against. The libraries are what a Chromium build
# links against dynamically.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl dbus-x11 liblzma5 libssl3t64 libzstd1 zlib1g \
      libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libatspi2.0-0t64 \
      libcairo2 libcups2t64 libdbus-1-3 libdrm2 libexpat1 libgbm1 libglib2.0-0t64 \
      libgtk-3-0t64 libnspr4 libnss3 libpango-1.0-0 libpulse0 libudev1 \
      libx11-6 libx11-xcb1 libxcb1 libxcomposite1 libxdamage1 libxext6 \
      libxfixes3 libxkbcommon0 libxrandr2 libxshmfence1 libxss1 libxtst6 \
      novnc openbox python3 tini websockify x11vnc xvfb \
 && rm -rf /var/lib/apt/lists/*

# /ram is where docker-compose.yml mounts a tmpfs for the profile (see entrypoint.sh).
RUN userdel -r ubuntu 2>/dev/null || true \
 && useradd --create-home --uid 1000 --shell /bin/bash davidium \
 && mkdir -p /opt/davidium /data /ram /tmp/.X11-unix \
 && chmod 1777 /tmp/.X11-unix \
 && chown davidium:davidium /data /ram

# The browser looks for tor/, mcp/, davidium-extensions/ and Dictionaries/ next to its binary.
# tor/ is the one built above, never one from the build output.
COPY build/work/dist/davidium/ /opt/davidium/
RUN rm -rf /opt/davidium/tor
COPY --from=tor-build /out/tor/ /opt/davidium/tor/
COPY --from=tor-build /out/licenses/ /usr/share/doc/davidium/
# The spell-check dictionary (en-US only) and its license text. See the dictionary stage.
COPY --from=dictionary /out/Dictionaries/ /opt/davidium/Dictionaries/
COPY --from=dictionary /out/licenses/ /usr/share/doc/davidium/
RUN chmod 4755 /opt/davidium/chrome_sandbox 2>/dev/null || true

# Fonts: only the Tor Browser set (143 files) is visible, through a fontconfig file that
# does not load the system configuration or any other font directory. It is the file of
# the Flatpak, with the font directory changed. FONTCONFIG_FILE is set in the image and
# again in the entrypoint. Licenses (SIL OFL 1.1 for every font) are in
# /usr/share/doc/davidium-fonts.
COPY --from=fonts /out/fonts/ /usr/share/fonts/davidium/
COPY --from=fonts /out/licenses/ /usr/share/doc/davidium-fonts/
COPY flatpak/fonts/fonts.conf /etc/davidium/fonts.conf
RUN sed -i 's|/app/share/fonts/davidium|/usr/share/fonts/davidium|g' /etc/davidium/fonts.conf \
 && grep -q '/usr/share/fonts/davidium' /etc/davidium/fonts.conf
ENV FONTCONFIG_FILE=/etc/davidium/fonts.conf

COPY docker/runtime/entrypoint.sh /usr/local/bin/davidium-entrypoint
COPY docker/runtime/ram-profile.sh /usr/local/lib/davidium/ram-profile.sh
RUN chmod +x /usr/local/bin/davidium-entrypoint

# The browser sandbox needs user namespaces, which Docker's default seccomp profile blocks.
# Run this image with docker/runtime/seccomp.json (docker-compose.yml does): see the header of
# docker/runtime/entrypoint.sh. Without it the entrypoint stops, unless DAVIDIUM_SANDBOX=0.
USER davidium
VOLUME ["/data"]
# noVNC (browser view) and the MCP server.
EXPOSE 6080 9251
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/davidium-entrypoint"]
