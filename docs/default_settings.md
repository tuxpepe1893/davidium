# Default settings

Vanilla Chromium settings are not often changed by ungoogled-chromium, and davidium changes more of them where Tor Browser has an equivalent. Below is the list of documented changes to Chromium's default settings, as the patches in `patches/series` leave them. A user can still change most of these in `chrome://settings`.

## From ungoogled-chromium

Setting | New state | Location
-- | -- | --
Allow sites to check if you have payment methods saved | Disabled | chrome://settings/payments
Ask where to save each file before downloading | Enabled | chrome://settings/downloads
Auto sign-in | Disabled | chrome://settings/passwords
Block third-party cookies | Enabled | chrome://settings/cookies
Continue running background apps when Chromium is closed | Disabled | chrome://settings/system
Home button | Enabled | chrome://settings/appearance
Hyperlink auditing (`<a ping>`) | Disabled | Not in the settings
Link Doctor (alternate error pages) | Disabled | Not in the settings
Offer to save passwords | Disabled | chrome://settings/passwords
Payment autofill | Disabled | chrome://settings/payments
Address autofill | Disabled | chrome://settings/addresses
Search suggestions | Disabled | chrome://settings/syncSetup
Show bookmark bar | Enabled | chrome://settings/appearance
Third-party sign-in (FedCM) | Disabled | `--enable-features=FedCm`
WebRTC IP handling policy | Disable non-proxied UDP | `--webrtc-ip-handling-policy`

## Changed by davidium

Setting | New state | Notes
-- | -- | --
Default search engine | DuckDuckGo | As in Tor Browser. ungoogled-chromium replaces Google with "No Search".
Home page and new tab page | davidium's local page, `chrome://davidium-home/` | The counterpart of Tor Browser's `about:tor`. It makes no network request by itself, shows the Tor state, and has a DuckDuckGo search form. Incognito and Guest windows keep Chromium's own new tab page. `--custom-ntp` still works. See [design.md](design.md#home-page-and-new-tab-page).
HTTPS-Only Mode | Enabled | chrome://settings/security
Geolocation | Blocked for all sites | Tor Browser turns geolocation off. The site permission prompt never appears. You can still allow a site in the settings.
DNS over HTTPS (Secure DNS) | Always off | The preference and policies are ignored, and the settings row is removed. Names are resolved by Tor.
Captive portal detection and the error-page DNS probe | Never run | The preferences and policies are ignored.
Accept-Language | `en-US,en`, whatever the interface language is | So that the header is the same for everyone. The Languages section of the settings is removed.
Autofill AI, payment card CVC storage and card benefits | Disabled | Tor Browser turns off form autofill and its AI features.
Password leak detection | Disabled | It would send hashed credentials to a Google service.
Profile | Always ephemeral | The profile is deleted when the browser exits. Policies cannot turn this off. The HTTP cache is in memory. The Docker image and the Flatpak also keep the whole profile in memory (a tmpfs). A plain run of the build output has no tmpfs, so its profile is on disk until the browser exits. See [design.md](design.md#session-reset).
Security level | Standard | chrome://settings/system. Safer and Safest turn off more features, among them WebAssembly (off for all sites, which is stricter than Tor Browser). A change applies after a restart. A toolbar button after the location bar shows the level and opens a panel with a link to the setting. See [design.md](design.md#security-levels).
Tor exit country | Random | chrome://settings/system. A country can be chosen. Choosing one restarts Tor.
Tor bridges, proxy and firewall | All off | chrome://settings/system, Connection. Bridges can be built-in (obfs4, meek, snowflake), custom lines, or "Requested from Tor" (bridges that the "Request bridges…" dialog or Connection Assist got from the Tor Project; Connection Assist turns bridges on when it keeps the ones that worked). The proxy can be SOCKS4, SOCKS5 or HTTP/HTTPS. The firewall setting limits Tor to the ports you enter (the field is empty and shows `80, 443` as an example). Saving a change restarts Tor. The settings are kept in Local State, in plain text, so they stay after the session reset. They are refused in direct mode. See [design.md](design.md#the-bundled-tor).
Request bridges (Moat) | Only on a click in the dialog. Through Tor while Tor is connected. If Tor is not connected, outside Tor through the bundled meek transport, after a notice and an OK. Never in direct mode | chrome://settings/system, Connection, "Request bridges…". The meek request that asks the Tor Project for bridges is the one request that davidium sends outside Tor, apart from direct mode; the Connection Assist row below sends it by the same path under the same rules. Not at start-up, not in the background, no automatic retry. The meek route needs the Tor transports (Flatpak and Docker image). See [design.md](design.md#the-bundled-tor).
Connection Assist | Off until you click "Try a Bridge" or "Try Again" and then OK on the same notice. Nothing starts it by itself. Never in direct mode | chrome://settings/system, Connection. A banner and a dialog appear when Tor could not connect; the home page links to them. "Try a Bridge" asks the Tor Project for bridges by the same meek request as "Request bridges…" (through Tor if Tor is at 100 %), tries them one by one, restarting Tor with each, and keeps the one that worked. No Lox. See [design.md](design.md#the-bundled-tor).
Onion site keys | None saved | chrome://settings/system. A key is saved only if you tick "Remember this key" when an onion site asks for it. Other keys are kept in memory until the browser exits or New Identity, and are added to Tor again when davidium restarts it. See [design.md](design.md#onion-services).
Preloading, prefetch, prerender and preconnect | Always off, not configurable | The "Preload pages" row is removed from `chrome://settings/performance`. Whatever the stored preference or a policy says, the browser does not preload. Early Hints never preconnect; their preload hints still go through Tor. `<link rel=prefetch>` and `Link: rel=prefetch` make no request. Not in the settings. See [design.md](design.md#all-traffic-goes-through-tor).
Referrer of a cross-origin request | The origin of the page only, whatever the page's referrer policy says | As in Tor Browser (`network.http.referer.XOriginTrimmingPolicy` 2). Also `document.referrer` after a redirect. Same-origin requests keep the full URL, `no-referrer` sends nothing. Not in the settings. See [design.md](design.md#referrers-and-requests-that-pages-cause).
Signed HTTP Exchanges | Off | The `Accept` header has no signed-exchange entry and `.sxg` files are not opened as signed pages. The enterprise policy `SignedHTTPExchangeEnabled` can turn it on. Not in the settings.
Compression dictionaries (Compression Dictionary Transport) | Off | No `dcb` or `dcz` encoding, no `Use-As-Dictionary`, no `rel=compression-dictionary` request. As in Tor Browser's release builds. Not in the settings.
Web app manifest and icons | Not downloaded when a page loads | No install prompt that depends on them appears by itself. "Install page as app" is not changed. Not in the settings.
Search engines offered by pages (OpenSearch) | Never downloaded, no offer to add one, no keyword made from a visit | `--disable-search-engine-collection` is always set, in Tor mode and in direct mode. Not in the settings.
Google API keys from the environment (`GOOGLE_API_KEY`, `GOOGLE_DEFAULT_CLIENT_ID`, `GOOGLE_DEFAULT_CLIENT_SECRET` and the others) | Ignored | The keys compiled in are empty or the placeholder `dummytoken`. Not in the settings.
Browsing history | Not recorded | Not in the settings (`davidium.history_recording_disabled`). The downloads list, "Reopen closed tab" and the Recent tabs menu still work during the session. See [design.md](design.md#session-reset).
Spell-check language | `en-US`, whatever the interface language is | The only dictionary is the bundled en-US one, and nothing is downloaded. Not in the settings: the Languages section is removed. See [design.md](design.md#spell-checking).
Proxy settings row | Removed from the settings | All traffic goes through Tor, so there is no proxy to set. See [design.md](design.md#all-traffic-goes-through-tor).
Gemini in Chrome and Google's AI mode eligibility request | Disabled | Not in the settings.
Pop-ups and new windows opened by pages | Open as tabs | Not in the settings.
Moving and resizing a window from a page (`window.moveTo()`, `moveBy()`, `resizeTo()`, `resizeBy()`) | Ignored | As in Tor Browser (`dom.disable_window_move_resize` is true). The browser drops the request, so it holds for tabs, pop-ups and any other window. `chrome:` pages are exempt. Not in the settings. See [design.md](design.md#fingerprinting).
Drags of links and images out of the window | Other applications get an opaque marker, not the URL | Not in the settings. Drags inside the browser, selected text and files are not affected. See [design.md](design.md#links-and-drags).
Copy Clean Link | Entry in the link and location bar context menus | Copies a URL without known tracking parameters. Not in the settings. See [design.md](design.md#links-and-drags).
Canvas image data (reading pixels back from a canvas) | Ask: web pages get placeholder data until you allow the site | Not in `chrome://settings`. A canvas icon in the location bar opens the choice to allow a site or keep blocking it. The setting is per top-level site. See [design.md](design.md#fingerprinting).
Proxy | Fixed to Tor, including `localhost` and other loopback addresses | `--proxy-bypass-list=<-loopback>`, and a policy, an extension or a setting cannot change the proxy (`--davidium-lock-proxy`). Tor mode only. See [flags.md](flags.md#switches-that-davidium-sets-itself).
TLS session resumption | Off while Tor carries the connection | Not in the settings. New Identity also clears the session cache.
Certificate trust | Chrome Root Store only; static key pins enforced for every chain | The NSS user database and the system NSS trust settings are ignored, so a locally installed CA does not validate. Tor mode and direct mode.
Storage quota | `navigator.storage.estimate()` reports usage plus 10 GiB | The pool is 50 GiB, capped at half of the volume that holds the profile. A site may use a fifth of the pool, at most 10 GiB. Not in the settings.
Service workers | Hidden and refused: `navigator.serviceWorker` and the service worker interfaces are undefined in windows and in dedicated and shared workers, and the browser refuses every web scope | Extension background service workers keep working. Extension and browser pages lose `navigator.serviceWorker` too, as in Tor Browser. Not in the settings. See [design.md](design.md#fingerprinting).
External applications (`mailto:`, `tel:` and every other scheme) | Never launched | No "Open app?" prompt. Typing such a scheme in the address bar searches for it. Direct mode too.
Cast (Media Router) | Removed | No toolbar button, menu entry or local-network discovery. Policies and flags cannot turn it on.
Protected content (EME, Widevine) | Off | Widevine is not built. `navigator.requestMediaKeySystemAccess` exists and accepts only Clear Key.
PDF scripting and XFA | Never run | PDF viewing is unchanged.
Warning "Be careful opening downloads" | Shown until you press "Got it" | In the download bubble and on `chrome://downloads`. Not shown in direct mode. The choice is kept in Local State (`davidium.download_tor_warning_dismissed`).
Crash dumps | Uploads off; dumps are deleted at start and exit | Crashpad writes to `$XDG_RUNTIME_DIR/davidium/Crash Reports`, or to a `davidium/Crash Reports` folder in the default user data directory. Tor's `notice.log` is deleted when Tor stops.
XSLT, WebCodecs, `performance.memory` and `console.memory` | Not exposed | See [design.md](design.md#fingerprinting).
Web Audio values (`AudioContext`) | `sampleRate` 44100 when the page gives none, `outputLatency` 0.025, `baseLatency` 0, `maxChannelCount` 2 | Tor Browser's values with resist-fingerprinting on (`RFPTarget::AudioSampleRate` and `AudioContext`). Not for the browser's own WebUI pages. Not in the settings. See [design.md](design.md#fingerprinting).
WebAuthn and the other Credential Management interfaces (`navigator.credentials`, `PublicKeyCredential`, the `AuthenticatorResponse` interfaces, `PasswordCredential`, `FederatedCredential`, `IdentityCredential`, `IdentityProvider`, `IdentityCredentialError`) | Hidden and refused | As in Tor Browser (`security.webauth.webauthn` is false, which removes `navigator.credentials` itself, and `dom.security.credentialmanagement.identity.enabled` is false, which removes `IdentityCredential` and `IdentityProvider`; Firefox has no `PasswordCredential`, `FederatedCredential` or `IdentityCredentialError`). `Credential`, `CredentialsContainer`, `navigator.login` and `NavigatorLogin.setStatus()` stay, as in Tor Browser (`setStatus()` only records a signed-in or signed-out flag for the origin, makes no request, and is deleted with the profile; Tor Browser rejects a frame that is not same-origin with its ancestors, davidium ignores one that is not same-site). Blink also rejects a `publicKey` request, and the browser drops the `blink.mojom.Authenticator` and `blink.mojom.DigitalIdentityRequest` bindings of every frame, so no page, and no compromised renderer, reaches a security key or the hybrid transport through them. The payment and autofill paths that build an internal authenticator are off on Linux. Read from the code, not run in a browser ([issue 50](https://github.com/tuxpepe1893/davidium/issues/50)). Not in the settings. Patch: `tor-browser-parity-11-credentials.patch`. See [design.md](design.md#fingerprinting).
HEVC (H.265) | Reported as unsupported | As in Tor Browser (`media.hevc.enabled` is false). `flags.gn` turns the HEVC parser and hardware decoder off, and the media code answers "not supported" in every build. Not in the settings. See [design.md](design.md#fingerprinting).
WebGL limits | Tor Browser's common limits, enforced | Texture units, vertex attributes, uniform and varying vectors and `gl_PointSize` are limited in ANGLE for every WebGL context. Not in the settings. See [design.md](design.md#fingerprinting).
Onion-Location | A ".onion available" button appears in the location bar when an `https` page names its onion service; nothing redirects by itself | The first time, a "Try Onion Services" bubble opens under the button (Local State `davidium.onion_location.notification_shown`). Not in the settings. Tor mode only. See [design.md](design.md#onion-services).
Crypto address warning | A dialog when a plain `http` page copies something that looks like a Bitcoin, Ethereum, Zcash t-address or Monero address | Offers "Reload Tab with a New Circuit". The copy is never blocked. Not in the settings. Tor mode only. See [design.md](design.md#links-and-drags).
`.onion` sites | `http://` is treated as potentially trustworthy, no HTTPS upgrade, no Referer sent to other hosts, `Origin: null` for cross-origin requests, onion-specific error pages | As in Tor Browser. Tor mode only for the trust and the upgrade exemption: direct mode treats `.onion` as an ordinary host. See [design.md](design.md#onion-services).
uBlock Origin Lite | Complete filtering on all sites, every ruleset enabled | In the extension's own settings.
NoScript | Policy of Tor Browser's current security level | In the extension's own settings.
