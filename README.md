# davidium

davidium is a privacy browser built on [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium). It is not affiliated with that project, Google or the Tor Project (see [NOTICE](NOTICE)).

* **All traffic goes through Tor, by default.** A Tor client is bundled and started with the browser, and the browser is set to use it as its only proxy (SOCKS5, so names are resolved by Tor), with QUIC off and no non-proxied WebRTC UDP. In a test run the browser made no connections other than to Tor.
* **Tor exit in your country by default**, or a random exit if Tor has none there. Settings (`chrome://settings/system`) can pick another country and **change relays** (restarts Tor).
* **Security levels Safe, Safer and Safest**, like Tor Browser's Standard, Safer and Safest: JIT off from Safer, and the same [NoScript](https://noscript.net/) policy Tor Browser uses.
* **Bundled uBlock Origin Lite** with complete filtering, and **NoScript**.
* **HTTPS-Only Mode** on, Google as the home page and default search engine.
* **Built-in MCP server** so external agents can drive the browser. On by default; token protected and loopback only. Turn it off with `--davidium-no-mcp` or `DAVIDIUM_MCP=0`. See [docker/mcp/davidium_mcp.py](docker/mcp/davidium_mcp.py).
* **Direct (no-Tor) mode: explicit, opt-in, off by default.** Some automation targets block Tor exits. For those, and only if you ask for it, start davidium with `--davidium-no-tor` or `DAVIDIUM_TOR=0` (in Docker: `DAVIDIUM_TOR=0 docker compose up browser`). Only the exact value `0` turns it on; anything else, or nothing, keeps Tor. Then Tor is not started, the browser gets `--no-proxy-server`, no country lookup is made, and QUIC stays off. The browser logs one `DIRECT MODE` line at start-up, `davidium_status` reports `network: direct`, and the Tor tools (`davidium_new_identity`, `davidium_set_exit_country`) return an error. Everything else is unchanged. **Direct mode gives up Tor's privacy:** every site sees this machine's IP address and DNS lookups leave this machine. `docker/runtime/smoke-test.sh --direct` checks a container started this way.

## Run and build with Docker

Everything runs in containers. Building the browser needs about 60 GB of disk and a lot of CPU: on a 56 vCPU cloud VM the compile took about an hour (`docker/cloud/davidium-build-vm` sets one up on Google Cloud). The first run on a fresh data volume needs a couple of minutes for Tor to download its network consensus.

```sh
docker compose --profile build run --rm build   # build the browser into ./build/work
docker compose up --build browser               # run it: http://localhost:6080/vnc.html
docker compose --profile dev run --rm dev       # shell for working on patches
```

### Linux arm64 (cross-compiled)

The same build container cross-compiles the Linux **arm64** browser on an x86_64 machine. Set `TARGET_CPU=arm64`; the default stays `x64`. The arm64 Debian sysroot becomes the target and the host tools (clang, GN, Node, the V8 snapshot generator) stay x64. The source steps are shared with an x64 build in the same work directory. `gn`, `compile` and `package` have their own stamps and the output directory `out/arm64`, so the two targets do not redo each other.

```sh
TARGET_CPU=arm64 docker compose --profile build run --rm build   # a full Chromium compile, like x64
# -> build/work/dist/davidium-linux-arm64/
```

The result has the layout of the x64 `dist/davidium` (`chrome`, `chrome_sandbox`, `chrome_crashpad_handler`, the paks, `locales/`, `mcp/davidium_mcp.py`, `davidium-extensions/`, `LICENSE`, `NOTICE`) plus the icons in `share/icons/hicolor/` and `BUILD-INFO.json` (source commit, target cpu, Chromium version). **Tor is not built here**: it is built for arm64 by whatever packages the browser (Coreteks Linux builds Tor, libevent and the Flatpak around this directory). Pass `DAVIDIUM_SOURCE_COMMIT` when the checkout has no `.git`. `DAVIDIUM_SYSROOTS="amd64 arm64"` must be set from the first build on if one work directory is to hold both targets, because the sysroots are downloaded before domain substitution rewrites their host. `docker/build/test-build-targets.sh` checks the target handling without building. The runtime image (noVNC, Tor from Ubuntu) is still amd64 only. The arm64 target has not been compiled end to end yet: the first full run may still need GN argument fixes. A Flatpak of the result for Coreteks Linux (Jetson Orin Nano) is built in the `coreteks-linux` repository.

### Rebuilds: the kept tree and ccache

The work directory keeps the source tree, `out/` and a compiler cache (`ccache`, `build/work/ccache`, 50 GB, compressed), so a second build is not a second 65-minute compile. At the start the build compares the inputs of the checkout with the ones the tree was prepared from (`build/work/state/keys.json`) and does one of these:

| What changed | What happens |
|---|---|
| Nothing | `current`: ninja continues; only missing or changed output is built. |
| davidium's patches, `resources/branding`, `domain_substitution.list` or `domain_regex.list` | `incremental`: the tree is updated in place (domain substitution undone, the pristine copies of the patched files put back, patches and branding applied again, substitution applied again). Files whose content did not change keep their timestamps, so ninja recompiles only what depends on a changed file, and relinks. Measured on the real Chromium 157 tree (no compile): the update took 51 s, 18,513 of the 18,514 files it touches kept their timestamps, and the result was identical to a fresh extraction with the same patches. The recompile and relink on top are an estimate: a few minutes for a patch to a few `.cc` files. |
| The Chromium version, `downloads.ini`, `pruning.list`, the toolchain or prebuilt steps of `build.sh`, a missing sysroot, a tree from an older `build.sh`, an interrupted update, or `DAVIDIUM_FRESH=1` | `fresh`: Chromium is extracted again and `out/` goes with the old tree. ccache supplies the objects whose inputs did not change. |
| `flags.gn` | `gn` and `compile` run again on the kept tree. |

If an in-place update fails, the build extracts the tree again by itself. `package` refuses to run unless `out/` was compiled from the tree and gn arguments of this checkout's inputs, so `BUILD-INFO.json` never names a commit the binary does not come from. How the tree was prepared, the compile time and the ccache statistics are written next to the dist as `davidium-linux-arm64.report.json` (not into the dist: its tree digest is pinned by the payload builder). ccache is on for a new `out/` when it is installed; `DAVIDIUM_CCACHE=0` turns it off and `CCACHE_MAXSIZE` sets the limit. Turning ccache on or off for an existing `out/` makes ninja rebuild everything, so an existing `out/` keeps its setting. `docker/build/test_source_state.py`, `docker/build/test-incremental.sh` (fake tree, real patch and substitution tools) and `docker/build/test-ccache.sh` (inside the build image) check this without a Chromium compile.

### macOS (Apple Silicon)

A macOS build cannot be made in Docker, so it runs on a Mac with Xcode, ninja, node, gperf and clang-format (Homebrew) and about 70 GB free:

```sh
./macos/build-tor.sh   # Tor with libevent and OpenSSL, for macOS 13 and later
./macos/build.sh       # the browser (several hours)
./macos/package.sh     # bundle Tor and the MCP server, sign, make a zip
```

`package.sh` signs with the `SIGN_IDENTITY` certificate (the Findeat Ltd Developer ID by default) and notarizes if `NOTARY_PROFILE` names a `notarytool` keychain profile. Without notarization macOS warns when the app is downloaded; open it once with right-click > Open. The MCP server and the country lookup use `python3` and `curl` from macOS.

The browser container opens ports only on `127.0.0.1`. The MCP endpoint is `http://localhost:9251/mcp`; its bearer token is in the container at `/data/profile/davidium/mcp/token`.

Privacy note: to choose the default exit country, the container makes **one connection outside Tor** at start-up, to Cloudflare's trace endpoint, to learn this computer's country (cached for a day). Set `DAVIDIUM_HOST_COUNTRY=XX` to skip it, or `DAVIDIUM_GEOLOOKUP=0` to use a random exit instead. In direct mode (`DAVIDIUM_TOR=0`) the lookup is not made.

---

# ungoogled-chromium

*A lightweight approach to removing Google web service dependency*

**Help is welcome!** See the [docs/contributing.md](docs/contributing.md) document for more information.

## Objectives

In descending order of significance (i.e. most important objective first):

1. **ungoogled-chromium is Google Chromium, sans dependency on Google web services**.
2. **ungoogled-chromium retains the default Chromium experience as closely as possible**. Unlike other Chromium forks that have their own visions of a web browser, ungoogled-chromium is essentially a drop-in replacement for Chromium.
3. **ungoogled-chromium features tweaks to enhance privacy, control, and transparency**. However, almost all of these features must be manually activated or enabled. For more details, see [Feature Overview](#feature-overview).

In scenarios where the objectives conflict, the objective of higher significance should take precedence.

## Content Overview

* [Objectives](#objectives)
* [Motivation and Philosophy](#motivation-and-philosophy)
* [Feature Overview](#feature-overview)
* [**Downloads**](#downloads)
* [Source Code](#source-code)
* [**FAQ**](#faq)
* [Building Instructions](#building-instructions)
* [Design Documentation](#design-documentation)
* [**Contributing, Reporting, Contacting**](#contributing-reporting-contacting)
* [Credits](#credits)
* [Related Projects](#related-projects)
* [License](#license)

## Motivation and Philosophy

Without signing in to a Google Account, Chromium does pretty well in terms of security and privacy. However, Chromium still has some dependency on Google web services and binaries. In addition, Google designed Chromium to be easy and intuitive for users, which means they compromise on transparency and control of internal operations.

ungoogled-chromium addresses these issues in the following ways:

1. Remove all remaining background requests to any web services while building and running the browser
2. Remove all code specific to Google web services
3. Remove all uses of pre-made binaries from the source code, and replace them with user-provided alternatives when possible.
4. Disable features that inhibit control and transparency, and add or modify features that promote them (these changes will almost always require manual activation or enabling).

These features are implemented as configuration flags, patches, and custom scripts. For more details, consult the [Design Documentation](docs/design.md).

## Feature Overview

*This section overviews the features of ungoogled-chromium. For more detailed information, it is best to consult the source code.*

Contents of this section:

* [Key Features](#key-features)
* [Enhancing Features](#enhancing-features)
* [Borrowed Features](#borrowed-features)
* [Supported Platforms and Distributions](#supported-platforms-and-distributions)

### Key Features

*These are the core features introduced by ungoogled-chromium.*

* Disable functionality specific to Google domains (e.g. Google Host Detector, Google URL Tracker, Google Cloud Messaging, Google Hotwording, etc.)
    * This includes disabling [Safe Browsing](https://en.wikipedia.org/wiki/Google_Safe_Browsing). Consult [the FAQ for the rationale](https://ungoogled-software.github.io/ungoogled-chromium-wiki/faq#why-is-safe-browsing-disabled).
* Block internal requests to Google at runtime. This feature is a fail-safe measure for the above, in case Google changes or introduces new components that our patches do not disable. This feature is implemented by replacing many Google web domains in the source code with non-existent alternatives ending in `qjz9zk` (known as domain substitution; [see docs/design.md](docs/design.md#source-file-processors) for details), then [modifying Chromium to block its own requests with such domains](patches/core/ungoogled-chromium/block-trk-and-subdomains.patch). In other words, no connections are attempted to the `qjz9zk` domain.
* Strip binaries from the source code (known as binary pruning; [see docs/design.md](docs/design.md#source-file-processors) for details)

### Enhancing Features

*These are the non-essential features introduced by ungoogled-chromium.*

* Add many new command-line switches and `chrome://flags` entries to configure new features (which are disabled by default). See [docs/flags.md](docs/flags.md) for the exhaustive list.
* Add *Suggestions URL* text field in the search engine editor (`chrome://settings/searchEngines`) for customizing search engine suggestions.
* Add more URL schemes allowed to save page schemes.
* Add Omnibox search provider "No Search" to allow disabling of searching
* Add a custom cross-platform build configuration and packaging wrapper for Chromium. It currently supports many Linux distributions, macOS, and Windows. (See [docs/design.md](docs/design.md) for details on the system.)
* Force all pop-ups into tabs
* Disable automatic formatting of URLs in Omnibox (e.g. stripping `http://`, hiding certain parameters)
* Disable intranet redirect detector (extraneous DNS requests)
    * This breaks captive portal detection, but captive portals still work.
* (Iridium Browser feature change) Prevent URLs with the `trk:` scheme from connecting to the Internet
    * Also prevents any URLs with the top-level domain `qjz9zk` (as used in domain substitution) from attempting a connection.
* (Windows-specific) Do not set the Zone Identifier on downloaded files

### Borrowed Features

In addition to the features introduced by ungoogled-chromium, ungoogled-chromium selectively borrows many features from the following projects (in approximate order of significance):

* [Inox patchset](https://github.com/gcarq/inox-patchset)
* [Bromite](https://github.com/bromite/bromite)
* [Debian](https://tracker.debian.org/pkg/chromium)
* [Iridium Browser](https://iridiumbrowser.de/)

### Supported Platforms and Distributions

[See docs/platforms.md for a list of supported platforms](docs/platforms.md).

Other platforms are discussed and tracked in this repository's Issue Tracker. Learn more about using the Issue Tracker under the section [Contributing, Reporting, Contacting](#contributing-reporting-contacting).

## Downloads

### Automated or maintained builds

ungoogled-chromium is available in the following **software repositories**:

* Arch: Available in the AUR, [see instructions in ungoogled-chromium-archlinux](https://github.com/ungoogled-software/ungoogled-chromium-archlinux)
* Debian: Available in OBS, find your [distribution specific instructions](https://github.com/ungoogled-software/ungoogled-chromium-debian) in the Installing section
* Ubuntu: Available in the [XtraDeb PPA](https://xtradeb.net/) as [ungoogled-chromium](https://xtradeb.net/apps/ungoogled-chromium/).
* Fedora: Available in [COPR](https://copr.fedorainfracloud.org/coprs/) as [`wojnilowicz/ungoogled-chromium`](https://copr.fedorainfracloud.org/coprs/wojnilowicz/ungoogled-chromium/). Also available in [RPM Fusion](https://rpmfusion.org/Configuration) as `chromium-browser-privacy` (outdated).
* Gentoo: Available in [`::pf4public`](https://github.com/PF4Public/gentoo-overlay) overlay as [`ungoogled-chromium`](https://github.com/PF4Public/gentoo-overlay/tree/master/www-client/ungoogled-chromium) and [`ungoogled-chromium-bin`](https://github.com/PF4Public/gentoo-overlay/tree/master/www-client/ungoogled-chromium-bin) ebuilds
* [OpenMandriva](https://openmandriva.org/) includes ungoogled-chromium as its main browser. The `chromium` package includes all ungoogling patches.
* macOS: Available in [Homebrew](https://brew.sh/) as [`ungoogled-chromium`](https://formulae.brew.sh/cask/ungoogled-chromium). Just run `brew install --cask ungoogled-chromium`. Chromium will appear in your `/Applications` directory.
* FreeBSD: Available in pkg as [`www/ungoogled-chromium`](https://www.freshports.org/www/ungoogled-chromium/).
* OpenBSD: Available in ports as [`www/ungoogled-chromium`](https://github.com/openbsd/ports/tree/master/www/ungoogled-chromium).
* [openSUSE](https://www.opensuse.org/): Available as [`ungoogled-chromium`](https://software.opensuse.org//download.html?project=network%3Achromium&package=ungoogled-chromium). 

If your GNU/Linux distribution is not listed, there are distro-independent builds available via the following **package managers**:

* Flatpak: Available [in the Flathub repo](https://flathub.org/apps/details/io.github.ungoogled_software.ungoogled_chromium) as `io.github.ungoogled_software.ungoogled_chromium`
* GNU Guix: Available as `ungoogled-chromium`
* NixOS/nixpkgs: Available as `ungoogled-chromium`

### Third-party binaries

If your operating system is not listed above, you can also try to [**Download binaries from here**](https://ungoogled-software.github.io/ungoogled-chromium-binaries/)

*NOTE: These binaries are provided by anyone who are willing to build and submit them. Because these binaries are not necessarily [reproducible](https://reproducible-builds.org/), authenticity cannot be guaranteed; In other words, there is always a non-zero probability that these binaries may have been tampered with. In the unlikely event that this has happened to you, please [report it in a new issue](#contributing-reporting-contacting).*

These binaries are known as **contributor binaries**.

## Source Code

This repository only contains the common code for all platforms; it does not contain all the configuration and scripts necessary to build ungoogled-chromium. Most users will want to use platform-specific repos, where all the remaining configuration and scripts are provided for specific platforms:

[**Find the repo for a specific platform here**](docs/platforms.md).

If you wish to include ungoogled-chromium code in your own build process, consider using [the tags in this repo](https://github.com/ungoogled-software/ungoogled-chromium/tags). These tags follow the format `{chromium_version}-{revision}` where

* `chromium_version` is the version of Chromium used in `x.x.x.x` format, and
* `revision` is a number indicating the version of ungoogled-chromium for the corresponding Chromium version.

Additionally, most platform-specific repos extend their tag scheme upon this one.

**Building the source code**: [See docs/building.md](docs/building.md)

### Mirrors

List of mirrors:

* [Codeberg](https://codeberg.org): [main repo](https://codeberg.org/ungoogled-software/ungoogled-chromium) and [ungoogled-software](https://codeberg.org/ungoogled-software)

## FAQ

[See the frequently-asked questions (FAQ) on the Wiki](https://ungoogled-software.github.io/ungoogled-chromium-wiki/faq)

## Building Instructions

[See docs/building.md](docs/building.md)

## Design Documentation

[See docs/design.md](docs/design.md)

## Contributing, Reporting, Contacting

* For reporting and contacting, see [SUPPORT.md](SUPPORT.md)
* If you're willing to help, check out the [Issue Tracker](https://github.com/ungoogled-software/ungoogled-chromium/issues) and especially issues, which [need help](https://github.com/ungoogled-software/ungoogled-chromium/issues?q=is%3Aopen+is%3Aissue+label%3A%22help+wanted%22)
* For contributing (e.g. how to help, submitting changes, criteria for new features), see [docs/contributing.md](docs/contributing.md)
* If you have some small contributions that don't fit our criteria, consider adding them to [ungoogled-software/contrib](https://github.com/ungoogled-software/contrib) or [our Wiki](https://github.com/ungoogled-software/ungoogled-chromium-wiki) instead.

## Credits

* [The Chromium Project](https://www.chromium.org/)
* [Inox patchset](https://github.com/gcarq/inox-patchset)
* [Debian](https://tracker.debian.org/pkg/chromium-browser)
* [Bromite](https://github.com/bromite/bromite)
* [Iridium Browser](https://iridiumbrowser.de/)
* The users for testing and debugging, [contributing code](https://github.com/ungoogled-software/ungoogled-chromium/graphs/contributors), providing feedback, or simply using ungoogled-chromium in some capacity.

## Related Projects

List of known projects that fork or use changes from ungoogled-chromium:

* [Bromite](https://github.com/bromite/bromite) (Borrows some patches. Features builds for Android)
* [ppc64le fork](https://github.com/leo-lb/ungoogled-chromium) (Fork with changes to build for ppc64le CPUs)

## Contributing

Only the repository owner can push to this repository. Everyone else contributes by forking it and opening a pull request. All participants must follow the [Code of Conduct](CODE_OF_CONDUCT.md) (Contributor Covenant 2.1). See [docs/contributing.md](docs/contributing.md).

## License

davidium is BSD-3-Clause. See [LICENSE](LICENSE). It builds on ungoogled-chromium, Chromium, the Inox patchset, Iridium Browser, Debian's Chromium patches and Bromite (GPL-3.0), and bundles Tor, NoScript (GPL-3.0) and uBlock Origin Lite (GPL-3.0). Each keeps its own license; see [NOTICE](NOTICE) for the full list and what applies where.

davidium is an independent fork. It is not affiliated with or endorsed by the ungoogled-chromium project, Google, the Chromium Project or the Tor Project.
