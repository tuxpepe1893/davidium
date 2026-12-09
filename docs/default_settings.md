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
Preload pages | Disabled | chrome://settings/performance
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
Security level | Standard | chrome://settings/system. Safer and Safest turn off more features. A change applies after a restart. See [design.md](design.md#security-levels).
Tor exit country | Random | chrome://settings/system. A country can be chosen. Choosing one restarts Tor.
Tor bridges, proxy and firewall | All off | chrome://settings/system, Connection. Bridges can be built-in (obfs4, meek, snowflake) or custom lines. The proxy can be SOCKS4, SOCKS5 or HTTP/HTTPS. The firewall setting limits Tor to the ports you enter (the field is empty and shows `80, 443` as an example). Saving a change restarts Tor. The settings are kept in Local State, in plain text, so they stay after the session reset. They are refused in direct mode. See [design.md](design.md#the-bundled-tor).
Onion site keys | None saved | chrome://settings/system. A key is saved only if you tick "Remember this key" when an onion site asks for it. See [design.md](design.md#onion-services).
Browsing history | Not recorded | Not in the settings (`davidium.history_recording_disabled`). The downloads list, "Reopen closed tab" and the Recent tabs menu still work during the session. See [design.md](design.md#session-reset).
Spell-check language | `en-US`, whatever the interface language is | The only dictionary is the bundled en-US one, and nothing is downloaded. Not in the settings: the Languages section is removed. See [design.md](design.md#spell-checking).
Proxy settings row | Removed from the settings | All traffic goes through Tor, so there is no proxy to set. See [design.md](design.md#all-traffic-goes-through-tor).
Gemini in Chrome and Google's AI mode eligibility request | Disabled | Not in the settings.
Pop-ups and new windows opened by pages | Open as tabs | Not in the settings.
Drags of links and images out of the window | Other applications get an opaque marker, not the URL | Not in the settings. Drags inside the browser, selected text and files are not affected. See [design.md](design.md#links-and-drags).
Copy Clean Link | Entry in the link and location bar context menus | Copies a URL without known tracking parameters. Not in the settings. See [design.md](design.md#links-and-drags).
Canvas image data (reading pixels back from a canvas) | Ask: web pages get placeholder data until you allow the site | Not in `chrome://settings`. A canvas icon in the location bar opens the choice to allow a site or keep blocking it. The setting is per top-level site. See [design.md](design.md#fingerprinting).
Proxy | Fixed to Tor, including `localhost` and other loopback addresses | `--proxy-bypass-list=<-loopback>`, and a policy, an extension or a setting cannot change the proxy (`--davidium-lock-proxy`). Tor mode only. See [flags.md](flags.md#switches-that-davidium-sets-itself).
TLS session resumption | Off while Tor carries the connection | Not in the settings. New Identity also clears the session cache.
Certificate trust | Chrome Root Store only; static key pins enforced for every chain | The NSS user database and the system NSS trust settings are ignored, so a locally installed CA does not validate. Tor mode and direct mode.
Storage quota | `navigator.storage.estimate()` reports usage plus 10 GiB | The pool is 50 GiB, capped at half of the volume that holds the profile. A site may use a fifth of the pool, at most 10 GiB. Not in the settings.
Service workers | Refused for web content (`navigator.serviceWorker` throws a `SecurityError`) | Extensions and browser pages keep them. Not in the settings.
External applications (`mailto:`, `tel:` and every other scheme) | Never launched | No "Open app?" prompt. Typing such a scheme in the address bar searches for it. Direct mode too.
Cast (Media Router) | Removed | No toolbar button, menu entry or local-network discovery. Policies and flags cannot turn it on.
Protected content (EME, Widevine) | Off | Widevine is not built. `navigator.requestMediaKeySystemAccess` exists and accepts only Clear Key.
PDF scripting and XFA | Never run | PDF viewing is unchanged.
Warning "Be careful opening downloads" | Shown until you press "Got it" | In the download bubble and on `chrome://downloads`. Not shown in direct mode. The choice is kept in Local State (`davidium.download_tor_warning_dismissed`).
Crash dumps | Uploads off; dumps are deleted at start and exit | Crashpad writes to `$XDG_RUNTIME_DIR/davidium/Crash Reports`, or to a `davidium/Crash Reports` folder in the default user data directory. Tor's `notice.log` is deleted when Tor stops.
XSLT, WebCodecs, `performance.memory` and `console.memory` | Not exposed | See [design.md](design.md#fingerprinting).
`.onion` sites | `http://` is treated as potentially trustworthy, no HTTPS upgrade, no Referer sent to other hosts, `Origin: null` for cross-origin requests, onion-specific error pages | As in Tor Browser. Tor mode only for the trust and the upgrade exemption: direct mode treats `.onion` as an ordinary host. See [design.md](design.md#onion-services).
uBlock Origin Lite | Complete filtering on all sites, every ruleset enabled | In the extension's own settings.
NoScript | Policy of Tor Browser's current security level | In the extension's own settings.
