# Support

davidium is a patch set and build tooling on top of ungoogled-chromium, with a bundled Tor. Support happens on the GitHub issue tracker of this repository: https://github.com/tuxpepe1893/davidium/issues

Do not report security problems there. See [SECURITY.md](SECURITY.md).

## Before you open an issue

* Read the [README](README.md) and the documents in [docs/](docs/).
* Search the [open and closed issues](https://github.com/tuxpepe1893/davidium/issues?q=is%3Aissue) for your problem.
* Check whether the problem also happens in plain Chromium. If it does, it is not a davidium problem. Report it to the [Chromium bug tracker](https://issues.chromium.org/).
* If the problem is in Tor itself (circuits, bootstrapping, relays, bridges and their transports), the [Tor Project](https://support.torproject.org/) is the place to ask. If it is in NoScript or uBlock Origin Lite, use their trackers: [NoScript](https://github.com/hackademix/noscript/issues), [uBlock Origin Lite](https://github.com/gorhill/uBlock/issues). If it is in ungoogled-chromium's own patches and not in anything davidium changed, use the [ungoogled-chromium tracker](https://github.com/ungoogled-software/ungoogled-chromium/issues). If you cannot tell where the problem is, open an issue here and say so.

## Questions and bug reports

Open an issue with one of the templates in [.github/ISSUE_TEMPLATE](.github/ISSUE_TEMPLATE):

* **Bug report** for something that is broken in building or running davidium.
* **Feature request** for an idea. A request that opens a path outside Tor cannot be accepted.

Questions that are not bugs also go in the issue tracker. Say that it is a question.

A bug report is easier to fix when it has:

* the davidium and Chromium version (open `chrome://version`), or the commit you built from;
* how you ran davidium: Flatpak, the Docker image, or your own build;
* the network mode (Tor, which is the default, or direct mode) and the security level, and whether a Tor connection setting (bridges, a proxy, a firewall) is on, without bridge lines or credentials that you want to keep private;
* your operating system and CPU;
* the steps to reproduce the problem, what you expected, and what happened;
* log output, with anything private removed, and whether a new, empty profile behaves the same.

Never post your IP address, MCP bearer tokens or anything else you do not want public.

## Out of scope

* macOS and Windows. davidium supports Linux only.
* Problems that belong to upstream projects (Chromium, Tor, NoScript, uBlock Origin Lite). Report them to those projects, as above.
* Sites that do not work over Tor or with the stricter security levels. This is expected. Try the Standard level, or ask the site to support Tor users.
* Pages that cannot reach `localhost`, links that do not open an external application (`mailto:` and others), TLS-intercepting proxies and locally installed certificate authorities that are not trusted, and sites that need Widevine or WebCodecs. These are blocked or not built on purpose, as in Tor Browser.
* Help with running davidium in direct (no-Tor) mode against a service you do not control, or with turning off protections on purpose.

Everyone who takes part follows the [Code of Conduct](CODE_OF_CONDUCT.md). To contribute a fix, see [docs/contributing.md](docs/contributing.md).
