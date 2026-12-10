# Building davidium

davidium is built on Linux, in Docker. The build runs in Docker. On the host you need Docker, plus `python3` if you build the Flatpak and Flatpak to install it. This repository holds patches and build tooling, not the Chromium source: the build downloads Chromium, patches it and compiles it.

macOS and Windows are not supported.

## What you need

* A `linux/amd64` host with Docker and Docker Compose. The build image and the runtime image are amd64.
* About 60 GB of free disk space for the work directory (`build/work`), which holds the source tree, the toolchains, the compiler output and the ccache.
* Time. A full build takes hours (`docker-compose.yml` and `Dockerfile` both say so). Later builds are incremental, see below.
* Network access. The build downloads Chromium and its toolchains.

## Build the browser

```sh
mkdir -p build/work
docker compose --profile build run --rm build
```

The first command makes sure `build/work` belongs to you. If Docker creates it, it belongs to root and the build user cannot write to it. The second command builds the `build-env` image (see `Dockerfile`) and runs `docker/build/build.sh` in it, with this repository mounted read-only at `/davidium` and `./build/work` mounted at `/work`.

The build user in the image has user ID 1000 by default. If your user ID is different, set `BUILD_UID` and build the image again so the files in `build/work` are yours:

```sh
export BUILD_UID=$(id -u)
docker compose --profile build build build
```

The output is `build/work/dist/davidium`.

### What `build.sh` does

`build.sh` runs these steps in order. Each step leaves a stamp in `build/work/stamps`, so a build that was stopped (for example a machine that was shut down) continues where it stopped.

| Step | What it does |
|------|--------------|
| `download` | Downloads the Chromium source archive named in `downloads.ini`, checks its hash, and unpacks it (`utils/downloads.py`). |
| `prune` | Removes binaries listed in `pruning.list` (`utils/prune_binaries.py`). |
| `patch` | Applies the patches in `patches/series` (`utils/patches.py`), then copies the app icons from `resources/branding` over Chromium's (`docker/build/apply_branding.py`). |
| `toolchain` | Downloads Chromium's clang and Rust toolchains and the Debian sysroot, and sets up Node.js, Python and esbuild. This has to run before domain substitution, which rewrites the download host. |
| `prebuilts` | Fetches the TypeScript compiler and libclang at pinned versions (SHA-256 checked) and links Go, clang-format and gperf from the container. |
| `domsub` | Applies domain substitution (`utils/domain_substitution.py`, `domain_regex.list`, `domain_substitution.list`). |
| `gn` | Builds GN, writes `args.gn` from `flags.gn` plus the arguments `build.sh` sets, and runs `gn gen`. |
| `compile` | Runs `ninja` for `chrome`, `chrome_sandbox` and `chrome_crashpad_handler`. |
| `package` | Copies the result to the output directory, with the MCP launcher, the bundled extensions, `LICENSE`, `NOTICE`, `LICENSES/` and the icons. |

Only one build can run in a work directory at a time.

davidium's own patches declare one new GN argument, `davidium_moat_meek` (`chrome/browser/davidium/BUILD.gn`), and it is not in `flags.gn`. It is off by default. Off, "Request bridges" asks the Tor Project's bridge service only through Tor and Connection Assist is not offered. On, the build also has Tor Browser's meek route outside Tor, which AGENTS.md does not allow unless the owner changes the rule (issue #42). Do not set it in a build that you give to others.

### Environment variables

Set them in front of the command, for example `NINJA_JOBS=8 docker compose --profile build run --rm build`. The ones in the first group are passed through by `docker-compose.yml`.

| Variable | Meaning |
|----------|---------|
| `NINJA_JOBS` | Parallel compile jobs. Default: the number of CPUs. Lower it if the build runs out of memory. |
| `DAVIDIUM_STEP` | Stop after this step (`download`, `prune`, `patch`, `toolchain`, `prebuilts`, `domsub`, `gn`, `compile` or `package`). |
| `DAVIDIUM_REBUILD` | Redo this step and every step after it. For a step before `gn`, the source tree is extracted again, because patching and substitution cannot run twice on one tree. |
| `TARGET_CPU` | `x64` (default) or `arm64`. See below. |
| `DAVIDIUM_SYSROOTS` | Debian sysroots to download in the `toolchain` step, separated by spaces. Default: `amd64` for `x64`, `amd64 arm64` for `arm64`. |
| `DAVIDIUM_SOURCE_COMMIT` | The commit of this repository, recorded in `BUILD-INFO.json`. Default: `git HEAD` of the repository, if it has a `.git` directory. |
| `DAVIDIUM_FRESH` | `1` extracts Chromium again whatever the state of the work directory is. |
| `DAVIDIUM_CCACHE` | `auto` (default), `1` or `0`. `auto` uses ccache for a new output directory and leaves an existing one as it is. `1` fails if ccache is missing. Changing it for an existing output directory makes ninja rebuild everything. |
| `CCACHE_MAXSIZE` | Size limit of the ccache (default `50G`). The cache is in `build/work/ccache`. |

`build.sh` also reads `WORK` (default `/work`), `REPO` (default `/davidium`), `CCACHE_DIR` and `DAVIDIUM_PLAN=1`, which prints the steps, stamps and directories for the chosen `TARGET_CPU` and exits without changing anything. `docker compose` does not pass these through, so use `docker compose --profile build run --rm -e DAVIDIUM_PLAN=1 build`.

### Incremental rebuilds

The source tree, its `out/` directory and the ccache stay in `build/work` between builds. At the start, `build.sh` compares the inputs of this checkout with the ones the tree was prepared from and chooses one of three ways to continue:

* `current`: nothing changed. Ninja continues and builds only what is missing.
* `incremental`: only davidium's patches, the branding or the domain-substitution lists changed. The tree is moved to the new state in place, and ninja rebuilds only what depends on a changed file.
* `fresh`: anything else, such as a new Chromium version, a changed download or pruning list, or `DAVIDIUM_FRESH=1`. Chromium is extracted again. `out/` is lost with the old tree, and ccache supplies most of the objects.

If an in-place update fails, the build extracts the tree again. The `package` step refuses to run unless `out/` was compiled from the tree and the GN arguments of this checkout, so `BUILD-INFO.json` never names a commit the binary was not built from.

### arm64

`TARGET_CPU=arm64` cross-compiles the Linux aarch64 browser on an x86_64 host, in the same container. It writes `build/work/dist/davidium-linux-arm64`. The arm64 sysroot has to be downloaded before domain substitution. In a work directory that was first used for an `x64` build it is missing, and `build.sh` stops with a message. Use a new work directory or set `DAVIDIUM_SYSROOTS='amd64 arm64'` for the first build. The Docker runtime image is amd64 only and does not take the arm64 output.

### Output

```
build/work/dist/davidium/                 x64 browser (davidium-linux-arm64 for arm64)
build/work/dist/davidium.report.json      how the tree was prepared, compile time, ccache statistics
```

`build/work/dist/davidium` holds `chrome`, `chrome_sandbox`, `chrome_crashpad_handler`, the resource files and `locales/`, `mcp/davidium_mcp.py`, `davidium-extensions/` (NoScript and uBlock Origin Lite), `LICENSE`, `NOTICE`, `LICENSES/`, `share/icons/` and `BUILD-INFO.json` (source commit, target CPU, Chromium version). It does not hold Tor, the pluggable transports, fonts or the spell-check dictionary, so a browser started from it has no Tor, no bridges and no spell checking. The Docker runtime image and the Flatpak both build Tor from source and add the transports (from Tor Browser's tor expert bundle), the Tor Browser font set and the en-US dictionary (`Dictionaries/` next to the browser). A browser started straight from this directory, outside the Flatpak and Docker, uses the fonts of the system it runs on and has no tmpfs for its profile.

NoScript and uBlock Origin Lite are downloaded in the `package` step at the versions pinned in `docker/components.env`, checked against their SHA-256 hashes, and patched by the files in `docker/components/patches`.

## Run the browser in Docker

The `runtime` image copies `build/work/dist/davidium` into an Ubuntu image with Tor, Xvfb and noVNC. Tor 0.4.9.18 and libevent 2.1.13 are built from source in a `tor-build` stage (the versions, checksums and configure options of the Flatpak manifest, except that Docker links libevent statically; keep them in step), and the fonts are downloaded in a `fonts` stage by `docker/runtime/fetch-fonts.py`, which reads the list and the SHA-256 values from the Flatpak manifest. The same `tor-build` stage takes the pluggable transports (`lyrebird`, `conjure-client` and `pt_config.json`) from the tor expert bundle of Tor Browser 16.0.4, checked against a SHA-256 per architecture (`TOR_EXPERT_BUNDLE_*` in the `Dockerfile`, which must match the Flatpak manifest), and a `dictionary` stage downloads the en-US spell-check dictionary at a pinned revision and checks its SHA-256. All these stages need network access during `docker compose build`. The image uses no Ubuntu `tor` package and installs no `fonts-*` package itself. Ubuntu's dependencies pull in a few font packages (`fonts-dejavu-core`, `fonts-dejavu-mono`, `fonts-urw-base35`; a package-resolution check, the image was not inspected), but the browser sees only the Tor Browser set, see [design.md](design.md#packaging).

```sh
docker compose up --build browser
```

Then open http://localhost:6080/vnc.html. `docker-compose.yml` mounts a 2 GiB tmpfs at `/ram` and the browser keeps its profile there, so it is gone when the container stops. Without a tmpfs (a plain `docker run`), start the container with `--tmpfs /ram:uid=1000,gid=1000,mode=700,size=2g`, or the entrypoint prints a warning and writes the profile to the volume. The README lists the variables the container reads, and `docker/runtime/entrypoint.sh --help` prints them. The container needs the seccomp profile `docker/runtime/seccomp.json`, which `docker-compose.yml` already uses, so that Chromium's sandbox can start.

## Build the Flatpak

The Flatpak is built by `flatpak/build-flatpak.sh`, inside a Docker container. It does not compile the browser. It packages the output of the browser build and builds Tor (from source), libevent, zypak and the font package around it, and adds the pluggable transports (from the tor expert bundle) and the en-US spell-check dictionary.

```sh
docker compose --profile build run --rm build   # the browser, if you have not built it yet
flatpak/build-flatpak.sh
flatpak install --user build/flatpak/davidium-[0-9]*-x86_64.flatpak
flatpak run io.github.tuxpepe1893.Davidium
```

Building needs `docker`. The script also runs `python3` on the host to read `BUILD-INFO.json`. `flatpak` is needed to install and run the bundle. The bundle names the Flathub runtime repository, so the runtime and `org.chromium.Chromium.BaseApp` 26.08 are installed from Flathub when you install it.

Options:

| Option | Meaning |
|--------|---------|
| `--dist DIR` | The browser build output. Default: `build/work/dist/davidium` (x86_64) or `build/work/dist/davidium-linux-arm64` (aarch64). |
| `--stand-in` | Build with a stand-in browser instead: a directory with the right files and a `chrome` that only prints a message. It checks that Tor, libevent, zypak, the fonts and the metadata build, without a Chromium build. The bundle is not a browser. It is named `davidium-STANDIN-...flatpak` and its `BUILD-INFO.json` says `stand_in` is true. |
| `--arch ARCH` | `x86_64` (default) or `aarch64`. A foreign architecture needs qemu binfmt on the Docker host and an arm64 dist. Only x86_64 has been tried. |
| `--out DIR` | Output directory. Default: `build/flatpak`. |
| `--image IMAGE` | Build image. Default: `ghcr.io/flathub-infra/flatpak-github-actions:freedesktop-26.08`. |
| `--narrow` | Run the container with `SYS_ADMIN` and unconfined seccomp and AppArmor instead of `--privileged`. Less access, but not every host allows it. |

Environment: `DAVIDIUM_FLATPAK_IMAGE` (same as `--image`), `DAVIDIUM_FLATPAK_VOLUME` (the Docker volume that holds the container's Flatpak installation, default `davidium-flatpak-system`; remove it with `docker volume rm` to start over) and `DAVIDIUM_FLATPAK_DOCKER_ARGS` (extra arguments for `docker run`, for example a proxy or a CA certificate).

The container is started with `--privileged` because `flatpak-builder` builds every module inside bubblewrap, which Docker's default seccomp and AppArmor profiles forbid. `flatpak/build-flatpak.sh --help` explains this and every permission of the Flatpak in full.

Output, in `build/flatpak`:

```
davidium-<chromium version>-x86_64.flatpak      the bundle
davidium-<chromium version>-x86_64.flatpak.sha256
repo/                                           the OSTree repository
state/                                          flatpak-builder's cache, which makes the next build faster
```

The workflow `.github/workflows/flatpak.yml` builds a stand-in bundle on pushes and pull requests that touch `flatpak/`. No workflow compiles the browser: a Chromium build needs hours and about 60 GB, which is more than a GitHub-hosted runner has.

### Publish the Flatpak

A release is made by the maintainer on a local machine, because no GitHub runner can build the browser. Pushing a tag named like the Chromium version, with an optional revision (`159.0.8154.58` or `159.0.8154.58-1`), runs `.github/workflows/release-on-tag.yml`. It checks the name and opens a **draft** release with notes that say what to attach. A draft is not public, so no empty release is ever visible. A tag with another name opens nothing. Then, from the checkout of the tagged commit:

```sh
docker compose --profile build run --rm build          # the browser, build/work/dist/davidium
flatpak/build-flatpak.sh                               # build/flatpak/davidium-<chromium version>-x86_64.flatpak
cd build/flatpak
sha256sum -c davidium-[0-9]*-x86_64.flatpak.sha256     # every line must say OK
gh release upload <tag> davidium-[0-9]*-x86_64.flatpak davidium-[0-9]*-x86_64.flatpak.sha256
gh release edit <tag> --notes-file <your notes> --draft=false    # publish
```

Do not upload a `davidium-STANDIN-*` bundle (`--stand-in`): it is a test bundle and not a browser. The `.sha256` file holds the bundle's file name, so `sha256sum -c` works in the directory that holds both files. Users check the download the same way, install it with `flatpak install --user`, and run it as described above. Nothing in this repository is uploaded to Flathub.

Say in the notes of every release that users must download and install it by hand. A bundle that is installed from a file has no remote for davidium itself, so `flatpak update` never offers a new davidium: `build-flatpak.sh` passes only `--runtime-repo` to `flatpak build-bundle`, which makes `flatpak update` fetch the runtime and `org.chromium.Chromium.BaseApp` from Flathub, and nothing else. The browser has no update check by design. Users replace the version: they download the new bundle from the [releases page](https://github.com/tuxpepe1893/davidium/releases) (there is no release yet), check its SHA-256 sum, run `flatpak uninstall --user io.github.tuxpepe1893.Davidium` (the app data, with bookmarks and settings, stays unless `--delete-data` is given) and `flatpak install --user` the new file.

`flatpak update` for davidium would need a repository that the owner hosts over HTTPS and signs: `flatpak build-bundle --repo-url=<URL> --gpg-keys=<public key file>` on a repository whose commits are signed (`flatpak-builder --gpg-sign=<key id>`, then `flatpak build-update-repo --gpg-sign=<key id> build/flatpak/repo`), and the contents of `build/flatpak/repo` published at that URL. That is left to the owner and `build-flatpak.sh` does not offer it: it needs a hosting place and a signing key whose custody is the owner's decision, and the container run could not be tried here. Until then, releases are the files on the releases page.

## Build problems

* **The build runs out of memory.** Lower `NINJA_JOBS`.
* **`another build is running in /work`.** Only one build can use a work directory. Stop the other one, or use another `build/work`.
* **Permission denied in `build/work`.** The directory belongs to another user. Create it yourself before the first build and set `BUILD_UID`, as above.
* **A step failed and you changed the patches.** Run the build again. The plan step decides whether the tree can be updated in place or has to be extracted again. To redo one step by hand, use `DAVIDIUM_REBUILD`.

If you find a problem that is not in this list, [open an issue](https://github.com/tuxpepe1893/davidium/issues).
