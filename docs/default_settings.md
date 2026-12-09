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
Home page and new tab page | The local new tab page (`chrome://newtab/`) | With DuckDuckGo as the search engine this is Chromium's local third-party new tab page, which makes no network requests. `--custom-ntp` still works.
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
Proxy settings row | Removed from the settings | All traffic goes through Tor, so there is no proxy to set. See [design.md](design.md#all-traffic-goes-through-tor).
Gemini in Chrome and Google's AI mode eligibility request | Disabled | Not in the settings.
Pop-ups and new windows opened by pages | Open as tabs | Not in the settings.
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
XSLT, WebCodecs and `performance.memory` | Not exposed | See [design.md](design.md#fingerprinting).
`.onion` sites | `http://` is treated as potentially trustworthy, no HTTPS upgrade, no Referer sent to other hosts | As in Tor Browser. See [design.md](design.md#onion-services).
uBlock Origin Lite | Complete filtering on all sites, every ruleset enabled | In the extension's own settings.
NoScript | Policy of Tor Browser's current security level | In the extension's own settings.
