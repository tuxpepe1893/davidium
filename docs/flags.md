# List of flags and switches

This is a list of the command-line switches, environment variables and `chrome://flags` entries that davidium adds or changes. Most of them come from [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium) and its sources (Bromite, Iridium and others). davidium's own switches come first. Every entry below was checked against the patches in `patches/series`.

If a switch requires a value, you must specify it with an `=` sign. For example, the switch `--foo` with the value `bar` is written `--foo=bar`.

The ungoogled-chromium switches have a `chrome://flags` entry, which can be found by searching for `ungoogled-chromium`.

> **NOTE**: If you add a command-line argument that is also in `chrome://flags`, the flag's state will not be indicated in `chrome://flags`. There is no universal way to ensure command-line flags are taking effect, but you can find if they're being seen by checking `chrome://version`.

## davidium switches and environment variables

`--davidium-no-tor`, `--davidium-tor-socks-port`, `DAVIDIUM_TOR` and `DAVIDIUM_ALLOW_HOSTS` are defined in `chrome/browser/davidium/davidium.h` (created by `patches/davidium/tor-core.patch`). `--davidium-lock-proxy` is defined in `chrome/browser/davidium/tor_connection_config.h` (`patches/davidium/tor-network-leaks.patch` added it, `tor-browser-parity-7-startup-switches.patch` moved it there) and is mirrored by name in `components/proxy_config/pref_proxy_config_tracker_impl.cc`. `--davidium-security-level` is defined in `chrome/browser/davidium/fingerprinting.cc`.

| Name | Description |
|------|-------------|
| `--davidium-no-tor` or `DAVIDIUM_TOR=0` | Turns on the explicit **direct (no-Tor) mode**. Off by default. Tor is not started and the browser gets `--no-proxy-server`. QUIC, DNS over HTTPS, prefetching, update checks and the other protections stay as they are. **Every site then sees this computer's IP address, and DNS lookups leave this computer.** Only the switch, or the value exactly `0`, turns it on. Any other value, or none, keeps Tor. The browser logs a `DIRECT MODE` line at start-up. |
| `DAVIDIUM_ALLOW_HOSTS` | Direct mode only. A comma-separated list of host names (no wildcards, no IP addresses) that the browser may reach. Every other name, and every IP address literal, fails to resolve. Empty or unset means no limit. A value with no valid host name blocks everything. It does not turn direct mode on and has no effect in Tor mode. In direct mode the browser logs a line that it is limited only when the variable limits something (an empty value, as `docker-compose.yml` sets by default, logs nothing). In Tor mode a value that is not blank logs a warning that it is ignored. |
| `--davidium-connect-automatically` | Tor mode only. Starts Tor with its network enabled, as if "Always connect automatically" were on and the last bootstrap had succeeded (apart from the failure rule below), so that nothing waits for a click on Connect. It also keeps Tor's own retrying after a failed attempt (nobody is there to click "Try Again"): Tor's network is not turned off again, which the quickstart's failed attempt does. Without it (and without that preference) Tor starts with `DisableNetwork 1` and waits for the click, as Tor Browser's does. Davidium's own: Tor Browser has no such switch. The Docker image passes it unless `DAVIDIUM_CONNECT_AUTOMATICALLY` is not `1`; the Flatpak does not. It changes no preference, and has no effect in direct mode. |
| `--davidium-tor-socks-port=PORT` | The port of Tor's SOCKS listener on `127.0.0.1`. Default `9250`. A value that is not a port number is ignored. |
| `--davidium-lock-proxy` | Internal. In Tor mode the browser adds it to its own command line. It makes the proxy on the command line the only one: a managed policy, an extension (`chrome.proxy`), the user's own proxy setting and the proxy override rules cannot change it. If that proxy could not be used, every connection is refused instead of going direct. Giving it by hand has no effect in Tor mode (it is set anyway), and in direct mode the browser removes it. It is not a way to turn Tor off. |
| `--davidium-security-level=N` | Internal. The browser sets it on every renderer process (`0` Standard, `1` Safer, `2` Safest) from the security level in Settings. It is not a way to change the level. |
| `--davidium-no-origin-trials` | Internal. The browser adds it to its own command line at start-up and to every renderer process. It turns origin trials off: no origin trial token is accepted. It is not a setting, and the switch is not added in upstream browser tests. |

The Tor exit country (`random`, the default, or a country), the security level (Standard, Safer, Safest) and the Tor connection settings (bridges, an upstream proxy and a firewall) are set in `chrome://settings/system`. A change of the security level applies after a restart. A change of the exit country or of a connection setting restarts Tor. None of these settings has a switch. Connection Assist, which finds bridges when Tor cannot connect, is not in the default build (see [design.md](design.md#the-bundled-tor)), and no switch turns it on.

The container image and the MCP launcher read more variables (`DAVIDIUM_MCP`, `DAVIDIUM_SANDBOX`, `DAVIDIUM_URL`, `DAVIDIUM_RESOLUTION`, `DAVIDIUM_VNC_PASSWORD`, and `DAVIDIUM_CONNECT_AUTOMATICALLY`, which is `1` in the image and becomes `--davidium-connect-automatically`). They belong to `docker/runtime/entrypoint.sh`, not to the browser. `docker/runtime/entrypoint.sh --help` lists them. The MCP server is not part of the browser process: `docker/mcp/davidium_mcp.py` starts the browser, and `--help` of that script lists its options.

### Switches that davidium sets itself

At start-up the browser changes its own command line (`davidium::ApplyEarlyStartupSwitches`). In Tor mode it:

* removes `--no-proxy-server`, `--proxy-auto-detect`, `--proxy-pac-url` and `--proxy-bypass-list`,
* sets `--proxy-server=socks5://127.0.0.1:<port>`, `--proxy-bypass-list=<-loopback>` and `--host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE 127.0.0.1 , EXCLUDE localhost"`,
* adds `--davidium-lock-proxy` (see above),
* adds `--disable-quic`, `--disable-gpu-shader-disk-cache` and `--disable-search-engine-collection` (see below),
* adds the `--disable-blink-features` and `--enable-features=RemoveClientHints` values that hide web APIs (see [design.md](design.md#fingerprinting)), `--disable-features=CompressionDictionaryTransport` (see [design.md](design.md#referrers-and-requests-that-pages-cause)), `--disable-features=DIPS,DIPSTtl` (Bounce Tracking Mitigations, see [design.md](design.md#fingerprinting)) and `--davidium-no-origin-trials` (origin trials off, see [design.md](design.md#fingerprinting)), and drops `--user-agent` in Tor mode.

The bypass list `<-loopback>` removes Chromium's implicit rules that send `localhost`, `*.localhost`, `127.0.0.0/8`, `::1`, `169.254.0.0/16` and `fe80::/10` direct. In Tor mode those addresses go through Tor like any other, so local services are not reachable from web pages, as in Tor Browser. So `--proxy-server` and `--proxy-bypass-list` have no effect in Tor mode. In direct mode the browser adds `--no-proxy-server`, removes `--davidium-lock-proxy` and leaves the other proxy switches as given, and loopback is reachable as usual. `--disable-quic`, `--disable-gpu-shader-disk-cache`, `--disable-search-engine-collection`, the fingerprinting values (including `CompressionDictionaryTransport` in `--disable-features`) and `--davidium-no-origin-trials` are added in direct mode too. In direct mode it also adds `OnionPotentiallyTrustworthy` to `--disable-features` (see below).

The ungoogled-chromium default for `--webrtc-ip-handling-policy` is `disable_non_proxied_udp`.

Chromium shows the infobar "You are using an unsupported command-line flag" for some switches. Two of them, `--host-resolver-rules` and `--disable-blink-features`, are set by davidium itself, so the infobar is not shown when their value is the one davidium set: the rules of Tor mode or the allow-list of direct mode, and the fingerprinting list of `--disable-blink-features` (it may be repeated after a relaunch, and may have the token `AutomationControlled` that the MCP launcher puts first). The comparison is by whole tokens. A different value, or an extra token that the user passed, still shows the infobar (`patches/davidium/tor-browser-parity-7-startup-switches.patch`). A value made of davidium's list plus `AutomationControlled` shows none, whoever passed the token. This was not seen in a running browser.

### Features that davidium adds

None of these has a `chrome://flags` entry: no patch in `patches/davidium` touches `about_flags.cc` or `flag_descriptions`.

| Feature | Default | Description |
|---------|---------|-------------|
| `DavidiumExposeWebCodecs`, `DavidiumExposePerformanceMemory` | Off | Blink runtime features (`runtime_enabled_features.json5`). Off means the API is hidden from script: WebCodecs and `MediaStreamTrackProcessor`/`MediaStreamTrackGenerator`, and `performance.memory` and `console.memory`. `--enable-blink-features=<name>` is Chromium's way to turn one on. This was not tried in a running browser. |
| `DavidiumExposeDeviceMemory`, `DavidiumExposeWebGPU` and the other `DavidiumExpose*` features | Off | The same kind of feature for `navigator.deviceMemory`, WebGPU, WebGL2, geolocation and the other APIs that davidium hides (see [design.md](design.md#fingerprinting)). |
| `DavidiumExposeServiceWorker` | Off | Blink runtime feature. Off means `navigator.serviceWorker` and the interfaces `ServiceWorker`, `ServiceWorkerContainer`, `ServiceWorkerRegistration` and `NavigationPreloadManager` are undefined in windows and in dedicated and shared workers (the `ServiceWorker` global of an extension's background is not affected). `--enable-blink-features=DavidiumExposeServiceWorker` brings the API surface back. The browser still refuses every web scope, so service workers stay off for web pages. This was not tried in a running browser. |
| `DavidiumWebGLProtection`, `DavidiumCanvasExtractionProtection` | On | Blink runtime features that report and enforce Tor Browser's WebGL strings and limits in Blink, and return placeholder data for canvas read-backs unless the site is allowed (see [design.md](design.md#fingerprinting)). The shader limits that ANGLE enforces in the GPU process are not behind a feature. |
| `net::kOnionPotentiallyTrustworthy` (`net/base/is_potentially_trustworthy.cc`) | On | Makes `http://` and `ws://` origins on `.onion` hosts potentially trustworthy and exempts `.onion` hosts from HTTPS upgrades. `--disable-features=OnionPotentiallyTrustworthy` turns it off (the name is the constant without its leading `k`). Direct mode turns it off: `davidium::ApplyEarlyStartupSwitches` adds it to `--disable-features`, so a `.onion` host is then an ordinary `http` host. See [design.md](design.md#onion-services). |

HEVC (H.265) has no switch or feature. It is off by the GN argument `enable_hevc_parser_and_hw_decoder=false` in `flags.gn` and by a constant in `media/base/supported_types.cc` (`tor-browser-parity-8-hevc.patch`). Preloading and the Early Hints preconnect have none either: they are always off (see [design.md](design.md#all-traffic-goes-through-tor)).

## ungoogled-chromium switches

### Available on all platforms

| Switch | Description |
|--------|-------------|
| `--disable-beforeunload` | Disables JavaScript dialog boxes triggered by `beforeunload`. |
| `--disable-grease-tls` | Disables GREASE for TLS. Together with `--http-accept-header` it makes the browser look more like Tor Browser. See [ungoogled-chromium issue 783](https://github.com/ungoogled-software/ungoogled-chromium/issues/783). |
| `--disable-search-engine-collection` | Disables automatic search engine scraping from web pages. davidium adds it to its own command line at every start, in Tor mode and in direct mode (`tor-browser-parity-9-opensearch.patch`): the page's OpenSearch description is then never downloaded, no add-search-engine offer appears and no keyword is made from a visit. |
| `--extension-mime-request-handling` | Changes how extension MIME types (CRX and user scripts) are handled. Acceptable values are `download-as-regular-file` and `always-prompt-for-install`. Leave unset for the normal behavior. |
| `--fingerprinting-canvas-image-data-noise` | (Bromite feature, flag added by ungoogled-chromium.) Fingerprinting deception for canvas image data read through JavaScript: at most 10 pixels are slightly changed. |
| `--fingerprinting-canvas-measuretext-noise` | (Same.) Scales the output of `Canvas::measureText()` with a random factor in the range -0.0003% to 0.0003%, recomputed on every document initialization. |
| `--fingerprinting-client-rects-noise` | (Same.) Scales the output of `getClientRects()` and `getBoundingClientRect()` with a random factor in the range -0.0003% to 0.0003%, recomputed for every document instantiation. |
| `--force-punycode-hostnames` | Converts all internationalized domain names to punycode (their ASCII form). See [ungoogled-chromium issue 370](https://github.com/ungoogled-software/ungoogled-chromium/issues/370). |
| `--hide-crashed-bubble` | Hides the bubble "Restore Pages? Chromium didn't shut down correctly." that shows at start-up after an unclean exit. |
| `--http-accept-header` | Changes the default value of the `Accept` HTTP header. See `--disable-grease-tls`. |
| `--keep-old-history` | Disables the deletion of local browsing history after 90 days. |
| `--max-connections-per-host` | (From Bromite.) The maximum number of connections per host. Valid values are `6` and `15`. |
| `--omnibox-autocomplete-filtering` | Limits omnibox autocomplete results to a combination of search suggestions (if enabled), bookmarks and internal chrome pages. Accepts `search`, `search-bookmarks`, `search-chrome` and `search-bookmarks-chrome`. |
| `--popups-to-tabs` | Makes pop-ups open in new tabs. davidium already does this for `window.open()` pop-ups and new windows (see [design.md](design.md#fingerprinting)). |
| `--disabling-javascript-optimization-disables-jit` | Also disables the JIT when the "JavaScript optimization" setting is off. |

The three `--fingerprinting-*` switches add noise to a few values. davidium's own approach is different: it reports the same fixed values as Tor Browser (see [design.md](design.md#fingerprinting)). The switches are off by default.

### Available only on desktop

| Switch | Description |
|--------|-------------|
| `--bookmark-bar-ntp` | Sets the visibility of the bookmark bar on the new tab page. Only takes the value `never`. |
| `--close-confirmation` | Shows a warning when closing the browser window. Accepts `last` (when closing the last window with several tabs) and `multiple` (only if more than one window is open). |
| `--close-window-with-last-tab` | Decides whether a window closes with its last tab. Only takes the value `never`. |
| `--custom-ntp` | Sets a custom URL for the new tab page. The value can be internal (`about:blank`, `chrome://new-tab-page`), external (`example.com`) or local (`file:///tmp/startpage.html`). It applies to incognito windows too, unless it is a `chrome://` page. davidium does not set a default for it. |
| `--enable-incognito-themes` | Lets themes change the appearance of incognito windows. |
| `--hide-extensions-menu` | Hides the extensions container, including the puzzle-piece icon and pinned extensions. |
| `--hide-fullscreen-exit-ui` | Hides the "X" that appears when the pointer moves to the top of the window in fullscreen, and the "Press F11 to exit full screen" pop-up. |
| `--hide-tab-close-buttons` | Hides the close buttons on tabs. |
| `--hide-window-buttons` | Hides the close, minimize and maximize buttons on browser-drawn title bars and uses their space for tabs. |
| `--remove-grab-handle` | Removes the reserved empty space in the tab strip for moving the window. |
| `--scroll-tabs` | Decides whether scrolling over the tabs, or the empty space beside them, switches to a neighboring tab. Takes `always`, `never` or `incognito-and-guest`. Without it, the platform's behavior is used, which is on for desktop Linux only. |
| `--show-avatar-button` | Sets the visibility of the avatar button. Takes `always`, `incognito-and-guest` or `never`. |
| `--tab-hover-cards` | Removes the tab hover cards, or uses a tooltip instead. Takes `none` or `tooltip`. |

## Feature flags

Feature flags are passed as values of `--enable-features`. Several can be given at once, separated by commas, for example `--enable-features=flag1,flag2,flag3`. They are also on the `chrome://flags` page. davidium itself adds `RemoveClientHints` to `--enable-features` at start-up.

### Available on all platforms

| Feature | Description |
|---------|-------------|
| `MinimalReferrers` | Removes all cross-origin referrers and reduces same-origin referrers to the origin. Has lower precedence than `NoCrossOriginReferrers`. davidium does not turn it on, but it already trims every cross-origin referrer to the origin without it (see [design.md](design.md#referrers-and-requests-that-pages-cause)). |
| `NoCrossOriginReferrers` | Removes all cross-origin referrers. Has lower precedence than `NoReferrers`. |
| `NoReferrers` | Removes all referrers. |
| `ReducedSystemInfo` | Reduces the system information that headers and JavaScript give out, and makes `hardwareConcurrency` report two cores. |
| `RemoveClientHints` | Removes client hints (information about your system sent to servers, similar to the user agent). davidium turns this on. |
| `SetIpv6ProbeFalse` | Makes the result of the IPv6 connectivity test fail, so IPv4 addresses are preferred over IPv6. Without it, the test counts as successful and IPv6 is preferred when possible. |
| `SpoofWebGLInfo` | Returns generic values for `WebGLDebugRendererInfo`, to remove a data leak without breaking sites. |
| `IncreaseIncognitoStorageQuota` | Makes incognito and guest profiles compute the storage quota the way regular profiles do. This makes incognito mode harder to detect, but lets sites cause heavy memory use. |
| `CertificateTransparencyAskBeforeEnabling` | The flag "Enforce Certificate Transparency". ungoogled-chromium turns it on by default, in builds that are not Google Chrome. |

### Available only on desktop

| Feature | Description |
|---------|-------------|
| `ClearDataOnExit` | Clears all browsing data on exit. |
| `DisableLinkDrag` | Prevents dragging of links and selected text, allows selecting text from the middle of a link, and allows starting a selection without clearing the existing one. Like older versions of Opera. See [ungoogled-chromium pull request 2080](https://github.com/ungoogled-software/ungoogled-chromium/pull/2080) and [discussion 2055](https://github.com/ungoogled-software/ungoogled-chromium/discussions/2055). |
| `DisableQRGenerator` | Disables the QR code generator for sharing page links. |

## Flags for existing switches

Chromium has switches that have no entry in `chrome://flags`. ungoogled-chromium added entries for some of them.

### Available on all platforms

| Switch | Description |
|--------|-------------|
| `--disable-top-sites` | Disables the top sites and most visited entries on the new tab page. |
| `--disable-webgl` | Disables all versions of WebGL. |
| `--enable-low-end-device-mode` | Forces low-end device mode. |
| `--force-dark-mode` | Forces dark mode in the user interface on platforms that support it. |
| `--force-prefers-reduced-motion` / `--force-prefers-no-reduced-motion` | The flag "Force reduced motion" sets one of the two. It forces whether the user wants reduced motion, whatever the system setting is. |
| `--no-pings` | Does not send hyperlink auditing pings. |
| `--proxy-bypass-list` | Hosts that bypass the proxy given by `--proxy-server`. **No effect in davidium's Tor mode** (see above). |
| `--proxy-server` | A custom proxy configuration that overrides the system proxy settings. **No effect in davidium's Tor mode** (see above). See the [Chromium documentation](https://www.chromium.org/developers/design-documents/network-settings/#command-line-options-for-proxy-settings). |
| `--webrtc-ip-handling-policy` | Restricts which IP addresses and interfaces WebRTC uses. The default in davidium is `disable_non_proxied_udp`. |

### Available only on desktop

| Switch | Description |
|--------|-------------|
| `--incognito` | Starts in incognito mode. **No effect in davidium by default**: Incognito is off (see [design.md](design.md#defaults)), and the first window is a normal one. It works only when the enterprise policy `IncognitoModeAvailability` allows Incognito. |
| `--no-default-browser-check` | Disables the default browser check. |
| `--start-maximized` | Starts the browser maximized, whatever the earlier settings were. In davidium a maximized first window does not get Tor Browser's new-window size (content area up to 1400x900); letterboxing still applies. The Docker image does not pass it. |
