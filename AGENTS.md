# Agent instructions for davidium

These rules apply to every AI coding agent working in this repository (Claude Code, Codex, and others). `CLAUDE.md` imports this file, so there is one source of truth.

## Hard rules

1. **Co-author every commit.** Every commit an agent creates must end with a `Co-Authored-By` trailer naming the model that did the work, using the Anthropic noreply address that GitHub maps to the Claude account:

   ```
   Co-Authored-By: <Model name and version> <noreply@anthropic.com>
   ```

   Use the model that actually wrote the change (for example `Claude Sonnet 5.5`). Never omit the trailer and never name a model that was not used. For other agents, use that agent's own GitHub-linked identity. Pull request descriptions end with the attribution line the harness provides.
2. **File a GitHub issue when a problem arises.** If you hit a bug, a build or test failure you cannot fix in scope, an upstream break, a security concern, or any follow-up that will not be done in the current change, file it with `gh issue create` on this repository (`tuxpepe1893/davidium`) before moving on. Search first with `gh issue list --search` to avoid duplicates. Include what happened, how to reproduce it, and what you already tried. Do not leave problems only in chat or in code comments.
3. **Do not create documentation without explicit user approval.** No new `.md` files, no new files under `docs/`, no wikis, ADRs, changelogs or design notes unless the user asks for that specific document. This file and `CLAUDE.md` are the only exceptions. Update existing docs only where a change makes them wrong. Code comments and `--help` text are fine.

## Project in one paragraph

davidium is a privacy browser based on [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium). This repository is a **patch set and build tooling**, not a Chromium checkout. Chromium source is downloaded at build time, then patched, then built. Changes to browser behaviour are quilt-style unified diffs under `patches/`, listed in `patches/series`.

## Where things live

| Path | Purpose |
|------|---------|
| `patches/core`, `patches/extra` | Patches applied to Chromium, ordered by `patches/series` |
| `patches/davidium` | davidium's own patches (Tor, security levels, defaults) |
| `utils/` | Download, prune, patch and domain-substitution tooling (Python) |
| `devutils/` | Maintenance and validation scripts (run in CI) |
| `docker/` | Image definitions, entrypoints and bundled-component scripts |
| `Dockerfile`, `docker-compose.yml` | Run and develop davidium in containers |
| `flags.gn` | GN build arguments |
| `chromium_version.txt` | Pinned Chromium version |

## Working conventions

- **Everything runs in Docker.** Use `docker compose` for building, running and developing. Do not rely on host-installed toolchains.
- **Patch changes must apply cleanly.** After editing patches, run `./devutils/validate_patches.py` against a source tree (see `docs/developing.md`). Keep new browser code in new-file patches where possible, with small hook edits to upstream files, so Chromium version bumps stay cheap.
- **Update `patches/series`** whenever a patch is added, removed or reordered. Run `./devutils/check_patch_files.py` to confirm it matches the tree.
- **Python in `utils/` and `devutils/`** is formatted with yapf (`.style.yapf`) and linted with pylint; CI enforces both.
- **Do not weaken privacy defaults.** All traffic goes through the bundled Tor. Anything that can reach the network outside Tor (DNS, WebRTC, QUIC/UDP, DoH, prefetch, update checks) must be disabled or proxied. If a change opens a direct path, that is a bug: file an issue.
  - **One exception: the explicit direct (no-Tor) mode.** It is opt-in and off by default, and only `--davidium-no-tor` or `DAVIDIUM_TOR=0` (exactly `0`) turn it on (`patches/davidium/no-tor-mode.patch`). Tor stays the default, so a change must never make this mode the default, turn it on from any other setting, or make it easier to turn on by accident. The mode only removes the Tor proxy: QUIC, DoH, prefetch, update checks and the other protections stay as they are. Any other direct path is still a bug.
- **Honor upstream licenses.** When you add or adapt third-party code, patches or bundled components, record the source, version and license in `NOTICE` and keep the original copyright headers. Never remove an upstream notice. Do not add GPL code to BSD-licensed files without flagging it to the user.
- **Pull requests only.** The repository owner is the only person who pushes or commits directly. Contributors work from forks and open pull requests, and everyone follows `CODE_OF_CONDUCT.md`.
- **Never commit** build output, the Chromium source tree, downloaded archives, or secrets. `/build` is gitignored.
- **Report honestly.** If something was not built, run or tested, say so. Do not claim a Chromium build or container run succeeded unless it did.
- When using ultracode, run every orchestrated agent and subagent on Sonnet 5.5 (`claude-sonnet-5-5`) at high effort.
