# davidium

davidium is a privacy browser. It is [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium) (Chromium 159) plus a set of patches that route all traffic through a bundled [Tor](https://www.torproject.org/) client and make Chromium behave like [Tor Browser](https://www.torproject.org/download/) where Chromium has an equivalent feature. This repository holds the patches and the build tooling. It does not hold the Chromium source, which is downloaded at build time.

Tor is a trademark of The Tor Project; all rights reserved. https://torproject.org. This product is not endorsed or sponsored by, or affiliated with, the Tor Project. Not affiliated with Google, Mozilla or the ungoogled-chromium project. See [NOTICE](NOTICE).

There are no releases yet. You build davidium yourself (see [Install and run](#install-and-run)). Linux on x86_64 is the target. macOS and Windows are not supported.

## What it does

* **All traffic goes through Tor by default.** The browser starts a bundled Tor and uses it as its only proxy (SOCKS5, so Tor resolves host names). QUIC is off, DNS over HTTPS is off, captive portal detection and the error-page DNS probe never run, and WebRTC interfaces are hidden from web pages. Nothing looks up your country: the exit is random unless you pick a country. `docker/runtime/smoke-test.sh` checks in a running container that the browser makes no direct connections.
* **No path around Tor.** In Tor mode, `localhost` and the other loopback addresses go through Tor too, so web pages cannot reach services on this computer. A policy, an extension or a setting cannot change the proxy (`--davidium-lock-proxy`, set by the browser); if the proxy cannot be used, requests fail. The one exception is the meek request of "Request bridges" (see below): it needs a click and an OK on a notice, and never happens in the background. No TLS session is resumed while Tor carries the connection. No URL is ever handed to an external application (`mailto:`, `tel:` and so on), Cast (Media Router) is removed, and PDF scripting never runs. Preloading, prefetch, prerender and preconnect are always off (the "Preload pages" setting is gone), and Early Hints never preconnect (their preload hints still go through Tor like any request), as with Tor Browser's SOCKS proxy. Only the Chrome Root Store validates certificates, with static key pins enforced even for locally installed roots, so a TLS-intercepting proxy does not work.
* **Fewer requests and less data sent to sites, as in Tor Browser.** A cross-origin request carries at most the origin of the page as `Referer` (and `document.referrer` shows the same, also after a redirect), whatever the page's referrer policy says, `unsafe-url` included; a same-origin request keeps the full URL and `no-referrer` still sends nothing. Pages cannot use `<link rel="prefetch">` or `Link: rel=prefetch`, HTTP compression dictionaries (no `dcb` or `dcz` encoding, no `Use-As-Dictionary`, no `rel=compression-dictionary` request) or Signed HTTP Exchanges (the `Accept` header has no signed-exchange entry and `.sxg` files are not opened as signed pages). The web app manifest and icons of a page are not downloaded when it loads, so no install prompt that depends on them appears by itself ("Install page as app" in the menu is not changed). The OpenSearch description of a page is never downloaded, no "add search engine" offer appears, and no search engine or keyword is added from the pages you visit. `GOOGLE_API_KEY`, `GOOGLE_DEFAULT_CLIENT_ID`, `GOOGLE_DEFAULT_CLIENT_SECRET` and the other Google key variables in the environment are ignored. Nothing of this was run in a browser.
* **Exit country and new circuits.** `chrome://settings/system` has a drop-down for the Tor exit country (the default is random) and a button for new circuits. Choosing a country restarts Tor.
* **Tor connection settings.** The Connection section of `chrome://settings/system` has the three groups of Tor Browser's Connection settings, all off by default: bridges (built-in obfs4, meek or snowflake, or your own bridge lines, which also take webtunnel and conjure, or bridges requested from the Tor Project, see the next item), an upstream proxy (SOCKS4, SOCKS5 or HTTP/HTTPS, with optional credentials) and a firewall that limits Tor to the ports you enter. The pluggable transports are those of Tor Browser 16.0.4's tor expert bundle. The Flatpak and the Docker image carry them, together with Tor. The plain build output has neither. Saving a change restarts Tor. If a setting cannot be used, Tor is not started and the browser never falls back to a direct connection. The settings are kept in `Local State`, bridge lines and the proxy password in plain text, so they stay after the session reset. The settings are refused in direct mode.
* **Request bridges.** In the bridge group, "Request bridges…" opens a dialog that asks the Tor Project's bridge service (Moat) for bridges, as Tor Browser does: it shows a CAPTCHA, and a correct answer stores the bridges it returns as "Requested from Tor", turns bridges on and restarts Tor with them. Saving them replaces the custom bridge lines that were stored. The same group links to the Telegram bot and the web page of the Tor Project and shows its e-mail address as text. While Tor is connected, the request goes through Tor. If Tor is not connected, it would have to leave Tor, so the dialog first says so ("This request goes outside Tor, through a content delivery network to the Tor Project, so both can see your IP address.") and sends it only after you click OK, through the bundled lyrebird (meek) transport. That is the one request that davidium sends outside Tor, apart from direct mode. It happens only after that click, never at start-up, in the background or as an automatic retry, and never in direct mode. The meek route needs the Tor transports, so the plain build output (which also has no Tor) cannot make it. Lox is not implemented. Nothing of this was run in a browser.
* **Security levels Standard, Safer and Safest**, as in Tor Browser. From Safer the JavaScript JIT is off, MathML is off and JavaScript is off on non-HTTPS sites. Safest also turns off SVG and runs JavaScript only when you allow it. The bundled NoScript gets the same policy Tor Browser sends it. A change of level applies after a restart. A shield button just after the location bar shows the level (one icon per level, "Security level: Safer" as its tooltip) and opens a panel with the level's description and a "Settings…" button that opens `chrome://settings/system`.
* **Fingerprinting protections that follow Tor Browser 16.0.** Letterboxing (the page area is a stepped size inside the window), pinned screen, window, time zone, locale and timer values, a placeholder for canvas reads by web pages (with a per-site prompt in the location bar to allow a site, as in Tor Browser), Tor Browser's WebGL strings and limits (the shader limits are enforced in ANGLE, not only reported), an en-US keyboard layout and fixed touch and pen values, `navigator.onLine` always true, a fixed storage quota and a 60 Hz frame clock on Linux, and many web APIs hidden (for example WebGPU, WebMIDI, Battery, Gamepad, sensors, media devices, WebCodecs, XSLT, `navigator.geolocation`, `SharedArrayBuffer`) and service workers hidden (`navigator.serviceWorker` is undefined everywhere, and the browser refuses every web scope; extension background workers still run). HEVC (H.265) is reported as unsupported. Widevine is not built, and of the EME key systems only Clear Key works, as in Tor Browser. The patches `fingerprinting-renderer*.patch`, `fingerprinting-web-apis*.patch`, `canvas-permission.patch`, `web-apis-tor-browser-2.patch` and `letterboxing.patch` in [patches/davidium](patches/davidium) say exactly what each one does. Fonts are the Tor Browser font set only in the Flatpak and in the Docker image. The plain build output uses the fonts of the system it runs on.
* **Onion services.** `http://` and `ws://` pages on `.onion` hosts count as potentially trustworthy (secure context), HTTPS-Only Mode and HTTPS upgrades skip `.onion` hosts, an `http://` onion page is a mixed-content parent like an `https://` page, no `Referer` is sent when leaving a `.onion` host for another host, and cross-origin requests from a `.onion` page carry `Origin: null`, as in Tor Browser. Failed onion connections show Tor Browser's onion error pages. A site that needs client authorization gets a key prompt, with an option to remember the key (kept in Tor's data directory, listed in `chrome://settings/system`). In direct mode `.onion` is an ordinary host.
* **Onion-Location.** When an `https` page names its onion service in an `Onion-Location` header or in `<meta http-equiv="onion-location">` (an absolute `http` or `https` address on a `.onion` host (a version 2 name is ignored)), a ".onion available" button appears in the location bar. Clicking it loads the onion address in the tab and replaces the history entry. There is no automatic redirect, as in Tor Browser 16.0. The first time a site offers an onion service, a "Try Onion Services" bubble opens under the button, with "Visit the .onion", "Not Now" and a "Learn more…" link to the Tor Project's support site. The button is not offered in direct mode.
* **Per-site Tor circuits.** Each first-party site gets its own circuit. "New Tor Circuit for this Site" is Ctrl+Shift+L. A "Tor Circuit" button at the start of the location bar, shown on `http(s)` pages once the circuit of the site is known, opens a bubble that lists the relays of the circuit (a country flag and name for each relay, a bridge by its type), the site, and a "New Tor circuit for this site" button. The circuit shown is the one for the exact credentials the browser uses for the site. It differs from Tor Browser in a few small ways (see [docs/design.md](docs/design.md#per-site-circuits-new-circuits-and-new-identity) and [issue 39](https://github.com/tuxpepe1893/davidium/issues/39)).
* **New Identity** (Ctrl+Shift+U): closes all windows, clears browsing data and permissions, drops open connections and the TLS session cache, reloads the extensions, forgets the onion site keys that were not saved and asks Tor for new circuits, then opens one fresh window. It asks before it runs.
* **Session reset on exit.** The profile is always ephemeral and is deleted when the browser exits. The HTTP cache stays in memory. The Flatpak and the Docker image keep the profile directory, `HOME` and the caches in a tmpfs, so the profile is not written to a disk, also after a crash (without a tmpfs they fall back to the disk with a warning). Crash reports are never uploaded, and the dumps that Crashpad still writes are deleted at start and exit. Tor's log file is deleted when Tor stops. The "Be careful opening downloads" warning, once dismissed, stays dismissed.
* **No browsing history.** No visits are recorded while the browser runs, as in Tor Browser: no visited links and no history suggestions. The downloads list, "Reopen closed tab" and the Recent tabs menu still work.
* **Links and drags.** "Copy clean link", in the link menu and in the location bar menu, copies a URL without known tracking parameters (`utm_*` and others). It uses only the MPL-2.0 part of Tor Browser's list, so it removes fewer parameters than Tor Browser. A link or image dragged out of the window hands the other application an opaque marker, not the URL, as in Tor Browser. Drags inside the browser are not affected.
* **Crypto address warning.** When a page that is not encrypted (plain `http`, not `.onion`) puts text on the clipboard that looks like a Bitcoin (legacy) or any Bech32 coin, Ethereum, Zcash t-address or Monero address, a dialog warns that the page could have changed the address and offers "Reload Tab with a New Circuit". The copy is never blocked. Not offered in direct mode.
* **Pop-ups and new windows opened by pages become tabs.**
* **Tor Browser defaults where Chromium has an equivalent.** DuckDuckGo is the default search engine, the home page and the new tab page are davidium's own local page (`chrome://davidium-home/`, like Tor Browser's `about:tor`: it makes no network request by itself, shows whether Tor is connected and has a DuckDuckGo search form), HTTPS-Only Mode is on, geolocation is blocked, `Accept-Language` is fixed to `en-US,en`, and the Google AI integrations are switched off.
* **Spell checking.** The only dictionary is en-US. It is bundled in the Flatpak and in the Docker image (in a `Dictionaries/` directory next to the browser), so nothing is downloaded, and en-US is the default whatever the system language is. The plain build output has no dictionary and so no spell checking.
* **Bundled extensions.** [uBlock Origin Lite](https://github.com/uBlockOrigin/uBOL-home) with complete filtering on all sites and every stock filter list enabled (the limit of enabled rulesets is raised so all 56 fit), and [NoScript](https://noscript.net/). Both are downloaded at build time at pinned versions and checked against SHA-256 hashes (`docker/components.env`). The versions are pinned: they change only with a new davidium build or release, and the extensions never update themselves. A weekly job (`.github/workflows/component-updates.yml`) flags new upstream versions, so that someone bumps the pin. It changes nothing by itself.
* **MCP server.** `docker/mcp/davidium_mcp.py` starts the browser and lets an agent drive it over the Model Context Protocol: tabs, navigation, page snapshots, clicks, typing, screenshots, and tools for new Tor circuits (`davidium_new_identity`, which does not clear browsing data, unlike Ctrl+Shift+U), the exit country and the security level. It talks to the browser over a private DevTools pipe, so no DevTools port exists. The HTTP transport listens on loopback and needs a bearer token. `--read-only` removes the tools that change anything. Only give the token to agents you trust: an agent can do whatever you can do in the browser. The Docker image runs it by default; the Flatpak runs it with `--mcp`.
* **Direct (no-Tor) mode: explicit, opt-in, off by default.** Some automation targets block Tor exits. Only `--davidium-no-tor` or `DAVIDIUM_TOR=0` (exactly `0`) turns it on. Any other value, or none, keeps Tor. The mode only removes the Tor proxy: QUIC, DoH, prefetch, update checks and the other protections stay as they are. **It gives up Tor's privacy:** every site sees this machine's IP address, and DNS lookups leave this machine. The browser logs a `DIRECT MODE` line at start-up, and the Tor tools of the MCP server (`davidium_new_identity`, `davidium_set_exit_country`) are not available. `DAVIDIUM_ALLOW_HOSTS` can limit which host names the browser may resolve in this mode.

## Install and run

There are no downloads. You build the browser, then run it as a Flatpak or in Docker. The build runs in Docker. On the host you need Docker, plus `python3` for `flatpak/build-flatpak.sh` and Flatpak to install the bundle. Building the browser takes hours and about 60 GB of disk.

Build the browser. The output is `build/work/dist/davidium`:

```sh
mkdir -p build/work
docker compose --profile build run --rm build
```

The first command makes `build/work` yours. If Docker creates it, it belongs to root and the build fails. The build user in the image has user ID 1000. If your user ID is different, run `export BUILD_UID=$(id -u)` and `docker compose --profile build build build` before the build. See [docs/building.md](docs/building.md#build-the-browser).

### Flatpak

Build the Flatpak bundle from the build output, install it and run it:

```sh
flatpak/build-flatpak.sh
flatpak install --user build/flatpak/davidium-*-x86_64.flatpak
flatpak run io.github.tuxpepe1893.Davidium
```

The Flatpak has no `--filesystem` permission. The browser asks where to save every download, and Chromium's sandbox runs through zypak. The profile is kept in `$XDG_RUNTIME_DIR` (a tmpfs on most systems). Run the MCP server with `flatpak run io.github.tuxpepe1893.Davidium --mcp --transport stdio`. `flatpak/build-flatpak.sh --help` lists all options and explains each permission.

### Docker

```sh
docker compose up --build browser
```

Open http://localhost:6080/vnc.html to see the browser. The container publishes its ports on `127.0.0.1` only: `6080` for the noVNC view and `9251` for the MCP server (`http://localhost:9251/mcp`). The MCP bearer token is in the container at `/data/profile/davidium/mcp/token`. The first start on a new data volume can take a few minutes while Tor fetches its network consensus. The runtime image is amd64 only. The image builds Tor and libevent from source, as the Flatpak does, and shows the browser only the Tor Browser font set. `docker-compose.yml` mounts a 2 GiB tmpfs at `/ram` and the browser keeps its profile there. Only Tor's data directory (it also holds the onion keys you chose to remember), the extension copies, the security level, the MCP token and the two files `Local State` (it also holds the Tor connection settings) and `First Run` stay on the `davidium-data` volume.

Useful variables for `docker compose up browser`: `DAVIDIUM_URL` (page to open), `DAVIDIUM_RESOLUTION`, `DAVIDIUM_VNC_PASSWORD`, `DAVIDIUM_MCP=0` (turn the MCP server off), `DAVIDIUM_SANDBOX=0` (turns Chromium's sandbox off; do not do this unless you know why) and `DAVIDIUM_TOR=0` (direct mode, see above). `docker/runtime/entrypoint.sh --help` lists them.

## Build from source

The build downloads Chromium at the version in `chromium_version.txt`, prunes binaries, applies the patches in `patches/series`, substitutes domains, and compiles. Rebuilds are incremental: the work directory keeps the source tree, `out/` and a ccache.

```sh
mkdir -p build/work                             # once, so the build user can write to it
docker compose --profile build run --rm build   # build the browser into ./build/work
docker compose --profile dev run --rm dev       # shell for working on patches and tooling
```

See [docs/building.md](docs/building.md) and [docs/developing.md](docs/developing.md).

## Documentation

* [docs/building.md](docs/building.md): building
* [docs/developing.md](docs/developing.md): working on patches and moving to a new Chromium version
* [docs/design.md](docs/design.md): how the patch set and tooling work
* [docs/flags.md](docs/flags.md): command-line switches and `chrome://flags` entries added by ungoogled-chromium and davidium
* [docs/default_settings.md](docs/default_settings.md): changed default settings
* [NOTICE](NOTICE): who wrote what, under which license, and where the source is

## Contributing

Only the repository owner pushes to this repository. Everyone else forks it and opens a pull request. Read [docs/contributing.md](docs/contributing.md) first, and follow the [Code of Conduct](CODE_OF_CONDUCT.md).

* Questions and bug reports: [SUPPORT.md](SUPPORT.md)
* Security problems: [SECURITY.md](SECURITY.md). Do not report them in a public issue.

## Credits

davidium is built on the work of many people and projects. [NOTICE](NOTICE) has the full list with versions, licenses and source addresses.

* [The Chromium Project](https://www.chromium.org/)
* [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium), the base of this patch set and its tooling
* [The Tor Project](https://www.torproject.org/): Tor, and Tor Browser, whose behaviour davidium follows. davidium's behaviour code is its own re-implementation. A few files carry Tor Browser data or code: the en-US key tables, the strip-on-share list and the address patterns of the crypto address warning (MPL-2.0), and the Bech32 checksum (MIT, see below). Interface strings such as the onion error pages, the security level descriptions and the circuit and onion authorization dialogs are copied under the MPL-2.0 as well (see [NOTICE](NOTICE), section 5, for each one and for the files that davidium's code cites)
* Pieter Wuille, whose Bech32 reference implementation (MIT), through Tor Browser's copy of it, is the base of the checksum code of the crypto address warning
* Yawning Angel and The Tor Project (lyrebird and obfs4, with meek), Serene Han, Arlo Breault and The Tor Project (Snowflake), The Tor Project (webtunnel) and [Refraction Networking](https://github.com/refraction-networking) (Conjure), whose pluggable transports the Flatpak and the Docker image bundle (see [NOTICE](NOTICE), section 6.5)
* [Inox patchset](https://github.com/gcarq/inox-patchset) (Michael Egger), [Iridium Browser](https://iridiumbrowser.de/), [Debian's Chromium package](https://tracker.debian.org/pkg/chromium) (Michael Gilbert and others) and [Bromite](https://github.com/bromite/bromite) (csagan5), whose patches ungoogled-chromium and davidium carry
* Gyuyoung Kim (Igalia) for the V8 fixes in `patches/upstream-fixes`
* [NoScript](https://noscript.net/) (Giorgio Maone) and [uBlock Origin Lite](https://github.com/uBlockOrigin/uBOL-home) (Raymond Hill), and the maintainers of the filter lists it ships (EasyList, uAssets, AdGuard and others)
* Mozilla, for the Firefox code Tor Browser is built on
* [python-unidiff](https://github.com/matiasb/python-unidiff) (Matias Bordese) and [schema](https://github.com/keleshev/schema) (Vladimir Keleshev), used by the tooling
* [libevent](https://libevent.org/), built into the Flatpak and the Docker image, and [zypak](https://github.com/refi64/zypak), built into the Flatpak
* The Noto Project, Arimo, Adobe (Noto Sans CJK), the STIX Fonts Project, Google (Cousine, Tinos, Noto Color Emoji) and the Pyidaungsu authors, whose fonts the Flatpak and the Docker image bundle
* Kevin Atkinson (SCOWL and VarCon), Alan Beale (12Dicts), Benjamin Titze, Geoff Kuenning (Ispell), Grady Ward (Moby word lists), Brian Kelk (UK English wordlist with frequency classification) and Princeton University (WordNet), whose word lists and data make up the en-US spell-check dictionary that Chromium builds from SCOWL and that the Flatpak and the Docker image bundle (its `README_en_US.txt` is installed with it)
* Docker and the Moby contributors, whose default seccomp profile `docker/runtime/seccomp.json` is based on
* The Contributor Covenant, which `CODE_OF_CONDUCT.md` is adapted from

## License

davidium's own files are BSD-3-Clause. See [LICENSE](LICENSE).

The browser binary built from `patches/series` is GPL-3.0-only as a whole, because the series includes four GPL-3.0-only patches from Bromite ([NOTICE](NOTICE), section 2). Chromium's source, the third-party code inside it and davidium's own files keep their own licenses. The bundled components keep theirs: NoScript is GPL-3.0-or-later, uBlock Origin Lite is GPL-3.0, and Tor is BSD-3-Clause (GPL where it is built with `--enable-gpl`, as in the Flatpak and in the Docker image). [NOTICE](NOTICE) says which license applies to what and where the complete source of a davidium binary is (section 3). The license texts are in [LICENSES/](LICENSES/).

Tor is a trademark of The Tor Project; all rights reserved. https://torproject.org. This product is not endorsed or sponsored by, or affiliated with, the Tor Project. davidium is an independent fork of ungoogled-chromium. It is not affiliated with, sponsored by or endorsed by Google LLC, the Chromium Project, the ungoogled-chromium project, Mozilla, or the authors of any component named in NOTICE.
