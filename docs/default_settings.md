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
Profile | Always ephemeral | The profile is deleted when the browser exits. Policies cannot turn this off. The HTTP cache is in memory.
Security level | Standard | chrome://settings/system. Safer and Safest turn off more features. A change applies after a restart. See [design.md](design.md#security-levels).
Tor exit country | Random | chrome://settings/system. A country can be chosen. Choosing one restarts Tor.
Proxy settings row | Removed from the settings | All traffic goes through Tor, so there is no proxy to set. See [design.md](design.md#all-traffic-goes-through-tor).
Gemini in Chrome and Google's AI mode eligibility request | Disabled | Not in the settings.
Pop-ups and new windows opened by pages | Open as tabs | Not in the settings.
uBlock Origin Lite | Complete filtering on all sites, every ruleset enabled | In the extension's own settings.
NoScript | Policy of Tor Browser's current security level | In the extension's own settings.
