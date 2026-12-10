# Security policy

## Reporting a vulnerability

Report security problems privately. Do not open a public issue, pull request or discussion for them.

Use GitHub private vulnerability reporting for this repository: open the [Security tab](https://github.com/tuxpepe1893/davidium/security), choose "Report a vulnerability", and fill in the form (direct link: https://github.com/tuxpepe1893/davidium/security/advisories/new). Only the repository owner and the people you add can see the report.

Please include:

* what the problem is and what it lets an attacker do;
* the davidium version or commit, how you ran it (Flatpak, Docker, own build), the network mode and the security level;
* steps to reproduce it, or a proof of concept;
* what you already checked, for example whether plain Chromium or Tor Browser behaves the same.

davidium is maintained by one person in their own time. There is no guaranteed response time. You will get an answer in the report, and a fix will be made public with an advisory once it is ready. Please keep the report private until then.

## What is in scope

* Anything that lets traffic leave this machine outside Tor in the default mode: direct connections, DNS lookups, WebRTC or UDP, QUIC, DoH, prefetch, update checks, or a request made before Tor is ready.
* Anything that turns on direct (no-Tor) mode without `--davidium-no-tor` or `DAVIDIUM_TOR=0`, or makes it easier to turn on by accident.
* Deanonymisation: leaking your IP address, linking your activity across sites or across a New Identity, or keeping state after the session reset on exit (browsing data outside the in-memory profile, crash dumps, Tor's log file). Some state stays between runs on purpose, as in Tor Browser: the Tor connection settings in `Local State` (bridge lines and a proxy password are stored in plain text), the onion service keys that you chose to remember, in Tor's data directory, your bookmarks (plain JSON in `davidium/bookmarks`) and a short allowlist of the settings you changed in `chrome://settings` (fonts, the download folder, the home page and the like, in `Local State`; nothing per site).
* Fingerprinting regressions: a documented protection that does not work, for example letterboxing, the pinned screen, locale and time zone values, the canvas placeholder, or a web API that is meant to be hidden but is exposed. Differences from Tor Browser that are not documented are bugs, not vulnerabilities; open a normal issue for those.
* Sandbox escapes of the Flatpak or Docker setup: ways to get out of Chromium's sandbox because of how davidium starts it, or out of the Flatpak or container because of how davidium configures it (finish-args, the seccomp profile, the launch scripts).
* The MCP server (`docker/mcp/davidium_mcp.py`) and its bearer token: bypassing the token, reaching the server from a non-loopback origin, DNS rebinding, a DevTools port that is reachable, or reading the token file from outside.
* Flaws in the build tooling and the bundled components' pinning, for example a download that is not checked against its hash.

## Known limits

* davidium users look like each other, not like Tor Browser users. davidium is Chromium, and a site can tell it from Tor Browser by the engine (Blink and V8), the user agent string (Chromium's reduced `Chrome/159.0.0.0`, where Tor Browser reports one Firefox ESR string for its platform), the web APIs that only Chromium has, and the TLS and HTTP/2 fingerprint (BoringSSL and the header order). The protections make davidium users alike; they cannot make them look like Tor Browser's users, and a davidium user is not hidden among them. Reports that only say "a site can tell this is Chromium" are not vulnerabilities.
* Some Chromium-only web APIs stay exposed because no Blink runtime feature gates exactly that API (`navigator.setAppBadge()`, `navigator.ink`, `navigator.virtualKeyboard` and a few more), because they report the same for every davidium user and reach nothing outside the page, or because Tor Browser has them too (the Picture-in-Picture API, the Encrypted Media Extensions names). design.md ("Fingerprinting") lists what is hidden and what stays, with the reasons.
* The `--user-agent` switch is ignored in Tor mode (as Tor Browser ignores its user-agent override) and honoured in direct mode. The DevTools protocol can still set a user agent for a tab.

## What is upstream

Report problems that are not caused by davidium's patches or tooling to the project that owns the code:

* Chromium, V8 and Blink: https://issues.chromium.org/ (Chromium's [security reporting](https://www.chromium.org/Home/chromium-security/reporting-security-bugs/) has its own process).
* Tor: the [Tor Project](https://www.torproject.org/about/contact/).
* NoScript: https://github.com/hackademix/noscript
* uBlock Origin Lite: https://github.com/gorhill/uBlock (its source) and https://github.com/uBlockOrigin/uBOL-home (its releases)

If you are not sure, report it here and say so. If the problem turns out to be upstream, it will be passed on or fixed here with a patch.

Many Chromium fixes arrive only when davidium moves to a newer Chromium version. A browser that was built from an old Chromium version has known vulnerabilities. Rebuild from the latest commit, or, if you use a release, download and install the newest one from the [releases page](https://github.com/tuxpepe1893/davidium/releases) (there is no release yet): the browser has no update check by design, and a Flatpak installed from a bundle file is not updated by `flatpak update`, so you must replace it by hand with every release (see the README, "Flatpak"). The same holds for the bundled NoScript, uBlock Origin Lite, Tor and pluggable transports: they are pinned versions that change only with a new build, and they never update themselves. A weekly job flags new upstream versions.

## Supported versions

There are no releases yet. Only the latest commit of the default branch (`master`) is supported. Fixes are made there and not backported.

## No bug bounty

There is no bug bounty and no payment for reports. Reporters who want credit are named in the advisory.
