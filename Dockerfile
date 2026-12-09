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
      bison build-essential ca-certificates ccache clang-format curl flex git gperf lsb-release \
      ninja-build patch perl pkg-config python3 python3-httplib2 python3-pip \
      python3-requests python3-setuptools python3-six python3-venv sudo \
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
FROM ${UBUNTU} AS runtime

ENV DEBIAN_FRONTEND=noninteractive
# tor-geoipdb provides /usr/share/tor/geoip and geoip6. The libraries are what
# a Chromium build links against dynamically.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl dbus-x11 fonts-liberation fonts-noto-color-emoji \
      libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libatspi2.0-0t64 \
      libcairo2 libcups2t64 libdbus-1-3 libdrm2 libexpat1 libgbm1 libglib2.0-0t64 \
      libgtk-3-0t64 libnspr4 libnss3 libpango-1.0-0 libpulse0 libudev1 \
      libx11-6 libx11-xcb1 libxcb1 libxcomposite1 libxdamage1 libxext6 \
      libxfixes3 libxkbcommon0 libxrandr2 libxshmfence1 libxss1 libxtst6 \
      novnc openbox python3 tini tor tor-geoipdb websockify x11vnc xvfb \
 && rm -rf /var/lib/apt/lists/*

RUN userdel -r ubuntu 2>/dev/null || true \
 && useradd --create-home --uid 1000 --shell /bin/bash davidium \
 && mkdir -p /opt/davidium /data /tmp/.X11-unix \
 && chmod 1777 /tmp/.X11-unix \
 && chown davidium:davidium /data

# The browser looks for tor/, mcp/ and davidium-extensions/ next to its binary.
COPY build/work/dist/davidium/ /opt/davidium/
RUN mkdir -p /opt/davidium/tor \
 && ln -s "$(command -v tor)" /opt/davidium/tor/tor \
 && ln -s /usr/share/tor/geoip /opt/davidium/tor/geoip \
 && ln -s /usr/share/tor/geoip6 /opt/davidium/tor/geoip6 \
 && chmod 4755 /opt/davidium/chrome_sandbox 2>/dev/null || true
COPY docker/runtime/entrypoint.sh /usr/local/bin/davidium-entrypoint
RUN chmod +x /usr/local/bin/davidium-entrypoint

# The browser sandbox needs user namespaces, which Docker's default seccomp profile blocks.
# Run this image with docker/runtime/seccomp.json (docker-compose.yml does): see the header of
# docker/runtime/entrypoint.sh. Without it the entrypoint stops, unless DAVIDIUM_SANDBOX=0.
USER davidium
VOLUME ["/data"]
# noVNC (browser view) and the MCP server.
EXPOSE 6080 9251
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/davidium-entrypoint"]
