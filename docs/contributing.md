# Contributing

This document says how to contribute to davidium and what a change has to satisfy before it is merged. Read [developing.md](developing.md) for how to work on patches and [design.md](design.md) for how the browser is put together.

List of contents:

* [Pull requests only](#pull-requests-only)
* [Checks that run on a pull request](#checks-that-run-on-a-pull-request)
* [The privacy rule](#the-privacy-rule)
* [License rules](#license-rules)
* [AI agents](#ai-agents)
* [New features](#new-features)
* [Reporting problems](#reporting-problems)

## Pull requests only

Only the repository owner (`@tuxpepe1893`) pushes or commits directly to this repository. Everyone else forks it, pushes to their fork and opens a pull request. The owner reviews and merges every pull request (`CODEOWNERS`).

By taking part you agree to follow the [Code of Conduct](../CODE_OF_CONDUCT.md). By submitting a change you agree that it is licensed under the repository's [BSD-3-Clause license](../LICENSE). Do not submit code you do not have the right to license that way. If a change includes or is derived from someone else's work, say so in the pull request and record it in [NOTICE](../NOTICE) (see [License rules](#license-rules)).

Small changes (bug fixes, documentation fixes, tweaks) are welcome as they are. For a large change, or when you are unsure it will be accepted, open an issue first. If your change has an issue, say in the issue that you are working on it.

The pull request template (`.github/PULL_REQUEST_TEMPLATE.md`) has a checklist. Fill it in honestly. Say what you built, ran and tested, and what you did not. A Chromium build takes hours, so a change that was only checked with `devutils/validate_patches.py` is fine, as long as the pull request says so.

## Checks that run on a pull request

Run them yourself first, as described in [developing.md](developing.md#checks).

`.github/workflows/ci.yml` ("Code Validation") runs on every pull request and every push:

| Job | What it checks |
|-----|----------------|
| `code-check` | Python in `utils/` and `devutils/`: yapf formatting (`.style.yapf`, must produce no diff), pylint (`devutils/run_utils_pylint.py`, `devutils/run_devutils_pylint.py`) and the tests in `utils/tests` and `devutils/tests`. |
| `validate-config` | `devutils/validate_config.py`: every patch exists and is in `patches/series` exactly once, `flags.gn` is sorted without duplicates, and `downloads.ini` has the right format. |
| `docker-tests` | The tests of the MCP launcher (`docker/mcp`), the source-state decisions of the build (`docker/build/test_source_state.py`), the build targets (`test-build-targets.sh`), the incremental build on a fake source tree (`test-incremental.sh`), and that `docker/components/check_updates.py` runs. |
| `validate-with-source` | Downloads the Chromium source at `chromium_version.txt` and runs `devutils/validate_patches.py` (every patch applies, in order), `devutils/check_files_exist.py` (every file in `pruning.list` and `domain_substitution.list` exists) and `devutils/check_build_pins.py` (the pinned build tools match Chromium). |

`.github/workflows/flatpak.yml` runs when `flatpak/`, its workflow or `docker/mcp/davidium_mcp.py` changes. It checks the shell scripts (shellcheck), the desktop file, the AppStream metadata, the fontconfig file and the manifest, then builds a bundle with a stand-in browser (see [building.md](building.md#build-the-flatpak)).

`.github/workflows/component-updates.yml` runs weekly and fails when a bundled component (NoScript, uBlock Origin Lite, Tor, libevent, the Tor pluggable transports, the spell-check dictionary) or a build input (ungoogled-chromium, zypak, the Flatpak runtime and BaseApp branches, Go) is older than its latest release. It is a reminder to update a pin, not a check on your change.

No workflow compiles Chromium. Whether the browser builds and starts is checked by the people who run the build.

## The privacy rule

All traffic of the browser goes through the bundled Tor. Anything that can reach the network outside Tor (DNS, WebRTC, QUIC and other UDP, DNS over HTTPS, prefetching, update checks, captive-portal checks, and so on) must be disabled or sent through Tor. A change that opens a direct path is a bug, and it will not be merged. If you find an existing one, open an issue.

There are two exceptions. The first is the explicit direct (no-Tor) mode. It is opt-in and off by default. Only `--davidium-no-tor` or `DAVIDIUM_TOR=0` (exactly `0`) turn it on (`patches/davidium/no-tor-mode.patch`). A change must never make this mode the default, turn it on from another setting, or make it easier to turn on by accident. The mode only removes the Tor proxy. QUIC, DNS over HTTPS, prefetching, update checks and the other protections stay as they are. The second is the meek request that asks the Tor Project for bridges (see The bundled Tor in `docs/design.md`). "Request bridges" and the "Try a Bridge" button of Connection Assist both send it, by the same path under the same rules: it starts only from a click in the settings page after the same visible notice (for Connection Assist, a click on "Try a Bridge" or "Try Again" and then OK on the notice), never at start-up, in the background, on a timer, as an automatic retry or in direct mode, and it goes through Tor once Tor is at 100 %. The home page links to Connection Assist and never starts it. A change must not widen it, add a second trigger or make it start by itself. Any other direct path is still a bug.

Do not weaken a privacy default (for example a Tor Browser default that davidium follows) without discussing it in an issue first.

## License rules

davidium's own files are BSD-3-Clause. The repository carries work by other people, and the rules below keep that work credited and correctly licensed.

* **Keep headers.** Every file you touch keeps its copyright and license header. Never remove an upstream notice. New files you write get the header the other davidium files have: `Copyright (c) 2026 The davidium Authors. All rights reserved.` and the BSD-style notice (see any file in `utils/` or `docker/`; C++ files in patches use `Copyright 2026 The davidium Authors`).
* **Record third-party code in `NOTICE`.** When you add or adapt third-party code, patches, data or a bundled component, add its name, version, license and source address to the right section of `NOTICE` (section 4 for code and data in this repository, section 6 for components bundled into builds, section 7 for packages in the container image).
* **New license texts go in `LICENSES/`.** Add the text of a license that is not there yet to `LICENSES/`, and add an entry to `NOTICE` section 8 with the address you took it from and its SHA-256, as the existing entries have. Do not write a license text from memory.
* **Patches that cite or copy Tor Browser or Firefox material go in `NOTICE` section 5.** davidium re-implements Tor Browser's behaviour and takes its values. A patch whose code comments cite a Tor Browser or Firefox file that section 5 does not list yet must add that file to the list. davidium's behaviour code is its own re-implementation. A few files and parts carry Tor Browser data, code or text (section 5 lists them: key tables, a strip-on-share list, address patterns, interface strings and the Bech32 checksum), and they are MPL-2.0, except the Bech32 checksum, which is MIT. If your patch copies a string, a table or a list from Tor Browser, or adapts a file of it, add an entry to the list of copied parts (the file, the branch or commit, the license and where it is in davidium) and give the new file or string block a header that names the source and says MPL-2.0 (keep it in its own file where you can).
* **No GPL code in BSD-licensed files.** Do not add GPL code to BSD-licensed files. If a change needs GPL code, say so in the pull request, so the owner can decide. NOTICE section 2 says which license applies to what.
* **Keep the trademark lines.** Do not change the trademark and non-affiliation lines in `README.md` and `NOTICE`.

## AI agents

AI coding agents (Claude Code, Codex and others) follow the rules in [AGENTS.md](../AGENTS.md). In short:

* **Co-author every commit.** A commit an agent creates ends with a `Co-Authored-By` trailer that names the model that did the work, with the address the agent's GitHub account maps to. For a Claude model that is `Co-Authored-By: <Model name and version> <noreply@anthropic.com>`. Never leave the trailer out and never name a model that was not used. Pull request descriptions end with the attribution line the agent harness provides.
* **File an issue when a problem comes up.** A bug, a build or test failure the agent cannot fix in scope, an upstream break, a security concern, or a follow-up that will not be done in the same change is filed with `gh issue create` before the agent moves on. Search the open issues first to avoid a duplicate. The issue says what happened, how to reproduce it, and what was already tried.
* **No documentation without approval.** An agent does not create new `.md` files or files under `docs/` unless the owner asks for that document. It updates existing documentation only where a change makes it wrong.

## New features

1. A new feature should serve davidium's purpose: privacy, with all traffic through Tor, and the behaviour of Tor Browser where Chromium has an equivalent. It should not detract from the default Chromium experience beyond that.
2. For a larger feature, propose it in an issue first.
3. A feature that is not part of that purpose lives behind a setting that is off by default. Settings are usually a command-line switch and a `chrome://flags` entry (see [developing.md](developing.md#adding-a-command-line-switch-or-chromeflags-entry)). Adding a setting to `chrome://settings` costs more to maintain, so do it only when the benefit is clear.
4. Keep browser code in new-file patches where possible, with small hook edits to upstream files, so that Chromium updates stay cheap.
5. Update `patches/series` when you add, remove or move a patch, and document a new switch in [flags.md](flags.md) and a changed default in [default_settings.md](default_settings.md).

## Reporting problems

Use the [issue tracker](https://github.com/tuxpepe1893/davidium/issues) and see [SUPPORT.md](../SUPPORT.md). Report security problems as [SECURITY.md](../SECURITY.md) says, not in a public issue.
