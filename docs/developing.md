# Developing davidium

This document is for people who change davidium's patches or tooling. Read [building.md](building.md) first, and [design.md](design.md) for how the pieces fit together. Pull request rules are in [contributing.md](contributing.md).

This repository is a patch set, not a Chromium checkout. A change to browser behaviour is a patch under `patches/`, and the patches are applied, in the order of `patches/series`, to the Chromium source that the build downloads.

Contents:

* [The development container](#the-development-container)
* [Layout of the patches](#layout-of-the-patches)
* [A pristine source tree](#a-pristine-source-tree)
* [Changing patches](#changing-patches)
* [Checks](#checks)
* [Adding a command-line switch or `chrome://flags` entry](#adding-a-command-line-switch-or-chromeflags-entry)
* [Updating to a new Chromium version](#updating-to-a-new-chromium-version)
* [Fixing patches after a failed build](#fixing-patches-after-a-failed-build)

## The development container

```sh
mkdir -p build/work
docker compose --profile dev run --rm dev
```

This opens a shell in the build environment (the `build-env` target of the `Dockerfile`). The repository is mounted read-write at `/davidium`, which is the working directory, and `./build/work` is mounted at `/work`. The image has Python 3, GNU `patch`, `git`, `curl`, `xz`, `ninja`, clang-format and the other build tools. It does not have `quilt`, `yapf`, `pylint` or `pytest`. Everything below that needs `quilt` says so.

To install `quilt` for one session, start the container as root. The container is thrown away when you leave it, and the files you edit in `/davidium` are on your disk:

```sh
docker compose --profile dev run --rm --user root dev
apt-get update && apt-get install -y quilt
```

Files you create as root are owned by root on the host. Edit patches as root only when you need to, or fix the owner afterwards.

## Layout of the patches

All patches are in `patches/`, which is a GNU Quilt directory: `patches/series` lists them in the order they are applied.

* Lines that start with `#` are ignored.
* After a patch path, a space followed by `#` starts a comment.

The series is grouped by where a patch comes from:

| Directory | Contents |
|-----------|----------|
| `patches/upstream-fixes/` | Small fixes that the pinned Chromium version needs to build. |
| `patches/core/` | ungoogled-chromium's changes to background requests, Google web services and pre-built binaries. They are kept up to date with every Chromium version. Subdirectories `ungoogled-chromium/`, `inox-patchset/`, `iridium-browser/` and `bromite/` say where each patch came from. The series and the files are ungoogled-chromium's, exactly as released (checked against its tag `159.0.8154.58-1`: the same 106 patches in the same order, byte for byte), even where a patch does nothing on Linux. One of them, `extra/iridium-browser/updater-disable-auto-update.patch`, changes only a macOS file (`chrome/browser/app_controller_mac.mm`). It stays so that each update from ungoogled-chromium is a plain copy of `patches/core`, `patches/extra` and their lines of `patches/series`. |
| `patches/extra/` | ungoogled-chromium's features for control and transparency, most of them behind a command-line flag. Same subdirectories, plus `debian/`. Kept as released too, see `patches/core`. |
| `patches/davidium/` | davidium's own patches: Tor, security levels, fingerprinting, defaults, settings, New Identity and so on. |

Rules for every patch:

* The file name ends in `.patch`, the content is UTF-8 and in [unified format](https://en.wikipedia.org/wiki/Diff_utility#Unified_format), and the paths begin after the first slash (`-p1`). Use the `a/` and `b/` prefixes and three lines of context, as `git diff` does.
* It applies cleanly with no fuzz.
* A davidium patch starts with one line, beginning with `# `, that says what it does. Keep it up to date when you change the patch.
* Put new browser code in new files, and keep the edits to upstream files small (hooks). The next Chromium update then costs less.
* A patch that is added, removed or moved is added to, removed from or moved in `patches/series`.

Later patches may change files that earlier patches create. For example `patches/davidium/startup-cleanup.patch` edits files that `tor-core.patch` adds. Never edit a patch that is earlier in the series to change what a later patch does without checking the whole series.

## A pristine source tree

`devutils/validate_patches.py` and `devutils/update_lists.py` need a Chromium source tree that no patch or domain substitution has touched. The tree of a build (`/work/src`) is patched, so it does not count. In the development container, unpack another one, using the download cache that the build uses:

```sh
python3 utils/downloads.py retrieve -i downloads.ini -c /work/cache
python3 utils/downloads.py unpack -i downloads.ini -c /work/cache /work/pristine
```

Do not apply binary pruning, patches or domain substitution to `/work/pristine`. To work on a patch, make a copy and apply patches there (see the next section).

## Changing patches

### With quilt

`devutils/set_quilt_vars.sh` (or `set_quilt_vars.fish` for the fish shell) points quilt at `patches/` and sets the options the patches are written with. Run it with `source`, from the repository root:

```sh
cp -a /work/pristine /work/edit          # a tree to edit; this is a full copy of the source
source devutils/set_quilt_vars.sh
cd /work/edit
quilt push -a                            # apply every patch
```

To change an existing patch, push up to it with `quilt push <name>`, then:

```sh
quilt edit path/to/file                  # adds the file to the top patch and opens your editor
quilt refresh
```

To add a new patch at the end of the series:

```sh
quilt push -a
quilt new davidium/my-change.patch
quilt add path/to/file
# edit the file
quilt refresh
```

Then add a first line that starts with `# ` to the patch, make sure `patches/series` has the patch where you want it, and run `quilt pop -a`. `quilt refresh` writes the patch into `/davidium/patches`, so the change is in your repository.

When you remove code, remove each line instead of hiding it with language features. This keeps the patch from breaking when `quilt refresh` recomputes the line numbers.

### Without quilt

A patch is a plain diff, so you can also change the tree and write the diff yourself. `utils/patches.py apply` applies every patch of a series to a tree with GNU `patch`:

```sh
python3 utils/patches.py apply /work/edit patches
```

The tree must be pristine, so use a fresh copy. The result of your own `diff -u` has to satisfy the rules above, and the order in `patches/series` matters.

## Checks

Run these before you open a pull request. The first two work in the development container.

```sh
./devutils/validate_config.py                       # patches exist, are in series once, flags.gn sorted, downloads.ini valid
./devutils/validate_patches.py -l /work/pristine    # every patch applies, in order, to a pristine tree
```

`validate_patches.py -r` fetches the files the patches touch from Google's servers instead of using a tree. It needs the Python module `requests`.

`./devutils/check_patch_files.py` checks that `patches/series` and the files in `patches/` match. `validate_config.py` runs it.

More checks, which CI also runs (see `.github/workflows/ci.yml`):

```sh
./devutils/check_files_exist.py /work/pristine pruning.list domain_substitution.list
./devutils/check_build_pins.py --tree /work/pristine
python3 -m unittest docker/mcp/test_davidium_mcp.py
python3 docker/build/test_source_state.py
bash docker/build/test-build-targets.sh
bash docker/build/test-incremental.sh
python3 docker/components/check_updates.py --help
```

* CI runs the MCP tests with `python -m pytest docker/mcp -q`. The plain `unittest` command above runs the same tests without pytest.
* `check_build_pins.py` compares the pinned Node.js, Go, TypeScript, libclang and esbuild versions in `Dockerfile` and `docker/build/build.sh` with what the Chromium source expects.
* `docker/build/test-*.sh` and `test_source_state.py` test the build script's decisions, without Docker and without Chromium, on a small fake tree. `docker/build/test-ccache.sh` tests the ccache settings and needs the build image (its header says how to run it).
* `docker/runtime/smoke-test.sh` checks a running davidium container end to end through its MCP server: Tor routing, that the first tab is the local home page (`chrome://davidium-home/`), the bundled extensions, HTTPS-Only mode, the settings controls, the browser sandbox, and that the browser makes no direct connections. It needs a built image, and `docker`, `curl` and `python3` on the host. Use `--direct` after starting the container with `DAVIDIUM_TOR=0` to check the direct mode.

For Python code in `utils/` and `devutils/`, CI also runs yapf, pylint and pytest:

```sh
python -m yapf --style .style.yapf -e '*/third_party/*' -rpd utils devutils   # must print nothing
./devutils/run_utils_pylint.py --hide-fixme
./devutils/run_devutils_pylint.py --hide-fixme
./devutils/run_utils_tests.sh
./devutils/run_devutils_tests.sh
```

CI uses Python 3.10 (`.python-version`) and the packages pinned in `.requirements.txt`. The development container has none of them, so install them in a virtual environment if you want to run these checks yourself.

No workflow compiles Chromium. The C++ unit tests run only in a full source tree. There are four targets, and the comment in each `BUILD.gn` gives the command:

* `davidium_unittests` (`chrome/browser/davidium`): the exit-country code, the Tor connection settings and the transport config, the start-up switches of the Tor and direct modes (Tor mode drops `--user-agent`, direct mode keeps it), the fingerprinting switches (`fingerprinting_unittest.cc`, 7 tests, syntax-checked only: the browser gets `--davidium-no-origin-trials`, upstream-test mode does not add it, and a renderer copies it from the browser), the control-port parser (also Tor's bootstrap status events and the log fallback), the circuit table (also the previous circuit that stays after "New Tor circuit for this site" until the new one has data, and the retired credentials, `tor_circuit_table_unittest.cc`, 13 tests), the rule of the onion site identity of the location bar and the page info bubble (which pages get it and which get its warning mark) and the shortening of a long onion address in the page info bubble's title (`onion_identity_rules_unittest.cc`, 14 tests; its wiring in `chrome/browser/ui/davidium/onion_identity.cc` has `onion_identity_unittest.cc` in `unit_tests` and `LocationBarModelImplOnionTest` in `components_unittests`, both syntax-checked only; the in-place update of the Tor circuit bubble, `DavidiumTorCircuitContentView`, needs a window and is not unit tested), the Moat request bodies and answers and the transport handshake and meek credentials parsers, Connection Assist (its stage rules, the walk through the list of bridges and its location list), the Onion-Location parser, the onion alias rules (the signature and filter checks), the alias table and the request-watch decisions, the crypto address matcher, the store of temporary onion keys, the fail-safe rule of the start-up security level, the New Identity confirmation rule (when it asks and what the dialog's answer stores), the Connect stage (when Tor's network is on, the quickstart preferences, which loads go to the home page and the address that comes back, the decisions of the enable-network and disable-network steps and their retries, the rule that turns Tor's network off after a failed attempt (not after Tor has connected, and not for the Docker image's switch), the rule of the "Not connected" status of the location bar and the new-attempt reset of the bootstrap tracker, and the harness switch that keeps the redirect and the chip off in upstream browser tests, `tor_connect_unittest.cc` and `tor_control_parse_unittest.cc`; the wiring in `TorService` around them, with the control socket, the timer and the launch ordering, `ConnectRedirectThrottle` itself and the location bar's status view (`davidium_tor_connect_view.cc`), need a running Tor or browser and are not unit tested), the Tor log (its format, its limit and the text that Copy puts on the clipboard, `tor_log_unittest.cc`) and the record of the browser's own clipboard writes that the exit step uses, Tor Browser's list of search engines (their names, search addresses, keywords (`@` and the first alias of Tor Browser's list), order, default and ids, that no id collides with Chromium's, that they have no suggestions or icon address, and when the list is on; `search_engine_list_unittest.cc`) and the rules for keeping the user's default search engine and added engines in Local State (what is accepted back, what is saved and what is left alone; `search_engine_persistence_unittest.cc`), and the Incognito rules (when the Incognito menu entries are hidden, that a value from any store counts as "set", the error text a DevTools client gets when its browser context is refused; `incognito_rules_unittest.cc`, 5 tests). The code that reads and changes the `TemplateURLService` has `DavidiumSearchEnginesServiceTest` in `unit_tests` (`chrome/browser/search_engines/davidium_search_engines_service_unittest.cc`), which was syntax-checked only, and `regional_capabilities_utils_unittest.cc` in `components_unittests` has `DavidiumTorBrowserEngineList` for the switch of the regional lists, also only syntax-checked. The rules of what survives a restart (`persistent_data_unittest.cc`: where the bookmark files go, for which profile, the start-up that makes the directory and the opt-out of the browser-test harness, and that the settings are kept even if the bookmarks directory cannot be made; `persistent_settings_unittest.cc`: the allowlist of kept settings, with checks that it holds nothing per site and none of davidium's privacy settings and that the settings left out on purpose (the Linux system theme, what opens a download by itself, the caption styles) are not on it, the check of each kind of value (theme, pinned actions and extension ids included), the restore into a new profile, the copy to Local State with a policy value, a default and an extra zoom key, and a restart of the pair; `bookmark_favicon_store_unittest.cc`: the favicon store of bookmarked pages, its address and PNG rules, its limits, the pruning to the bookmarked pages, the merge, the JSON file with garbage, limits and a temporary directory, a store filled to every limit written and read back, and `BookmarkFaviconKeeper`, the rules of when the service restores, writes and prunes). The wiring in `ProfileImpl` and in the bookmark factories needs a browser and is not unit tested. `DavidiumBookmarkFaviconServiceTest` (`chrome/browser/bookmarks/davidium_bookmark_favicon_service_unittest.cc`, in `unit_tests`: a real bookmark model and a mock favicon service, the restore, the capture with its size fallback, the removal and the write at shutdown) was syntax-checked only; the decisions it exercises are in `BookmarkFaviconKeeper` and run in `davidium_unittests`. 541 tests, all passing on the Chromium 159 tree before `fingerprinting_unittest.cc` was added (35 of them are the search engine tests, 45 the tests of what is kept across a restart, 29 those of the favicon store and its keeper and 28 those of the current-bridges rules). The current-bridges rules (`bridge_list_unittest.cc`) are the Internet status from the link state, which bridge a circuit's first relay is, which bridge line or built-in type a row is and which is marked connected (by fingerprint, or by address for a line without one), the rows for built-in, custom and requested bridges, what removing one line or all of them stores (and that it still passes `NormalizeConnectionSettings()`), and what Copy and Show QR code may handle. `ninja -C out/Default davidium_unittests && out/Default/davidium_unittests`. The policy of origin trials has three davidium cases in `components/embedder_support/origin_trials/origin_trial_policy_impl_unittest.cc` (`components_unittests`: supported by default, off with `--davidium-no-origin-trials`, not off for the upstream switches), also not built or run.
* `davidium_clean_link_unittests` (`chrome/browser/davidium/clean_link`): Copy Clean Link. It needs only `//base` and `//url`. 16 tests at the same base. `ninja -C out/Default davidium_clean_link_unittests && out/Default/davidium_clean_link_unittests`.
* `davidium_letterbox_unittests` (`chrome/browser/ui/views/frame`): the letterboxing geometry (the 200x100 steps, the stepped size of the page area, when the size status is shown, whether a point is in the margin, the window size after a shrink and when a window has to shrink). It needs only `//base` and `//ui/gfx/geometry`. 8 tests at the same base. `ninja -C out/Default davidium_letterbox_unittests && out/Default/davidium_letterbox_unittests`.
* `davidium_home_unittests` (`chrome/browser/ui/webui/davidium_home`): the home page (its assets, its Tor status text including the Connection Assist states and the bootstrap phase words, that the page links to Connection Assist and the Connection settings and sends only the four messages of the status and the Connect view, with none that starts an assist, that it has the Connect view, and that every `$i18n{}` key in the page is defined, and the Connect view's states, including the progress that shows after "Try Again", and the "Tor network" row of the Connection settings that reads the same status). 38 tests at the same base (passing on the 159 tree). `ninja -C out/Default davidium_home_unittests && out/Default/davidium_home_unittests`. The list of defined keys in that test is a copy of the strings in `davidium_home_ui.cc`, and has to be kept in step by hand.

Some upstream tests check behaviour that davidium changes, and most of them cannot be built in the pruned tree, so they were not updated or run. Expect at least these to fail when you build the whole test set (the list is not complete; every browser test that loads an `.sxg` file or a `Use-As-Dictionary` response is affected, for example `lookalike_url_navigation_throttle_browsertest.cc`, `signed_exchange_page_load_metrics_browsertest.cc`, `signed_exchange_policy_browsertest.cc`, `chrome_shared_dictionary_browsertest.cc` and `browsing_data_remover_browsertest.cc`): `chrome_accept_header_browsertest.cc` and `accept_header_browsertest.cc` (Signed HTTP Exchanges are off, so the `Accept` header has no signed-exchange entry), `shared_dictionary_policy_browsertest.cc` (Compression Dictionary Transport is off by default), and `installable_manager_browsertest.cc` and `app_banner_manager_browsertest.cc` (the banner manager now ignores `g_disable_banner_triggering_for_testing`, because its triggering is always off). `link_loader_test.cc` in Blink (link prefetch) was edited for the prefetch and dictionary changes but not compiled, because it needs the full Blink unit test target (`blink_unittests` is about 19,000 steps). `gn check //content/browser:browser` fails on an upstream include that no patch of the series touches: `content/browser/download/save_file_manager.h:65` includes `components/services/quarantine/quarantine.h`, which `//content/browser:browser` reaches only through a private dependency of `//components/download/public/common:public`. It was run on the Chromium 159 tree (`gn check out/Default //content/browser:browser`, about 3 seconds) and reports only that error. `save_file_manager.h` is the same as in the unpatched Chromium 159 source. The test for the fixed SOCKS credentials of the Moat transport is in `net/socket/davidium_socks_auth_unittest.cc` (`net_unittests`); it was compiled and not run. The two onion alias tests of the SOCKS5 client (`SOCKS5ClientSocketTest.TorOnionAlias` and `.TorOnionAliasLengthCheckUsesSentName` in `net/socket/socks5_client_socket_unittest.cc`, also `net_unittests`) were compiled and not run, and no test covers the request watch in `services/network/network_service_network_delegate.cc` and `url_loader.cc` beyond the rules in `davidium_unittests`. The clipboard tests in `ui/base/clipboard/clipboard_ozone_unittest.cc` (`ui_base_unittests`, which needs the test fonts that the release tarball lacks) were compiled and not run; two upstream tests there that expected no password-manager hint on public text were renamed and inverted. The upstream tests that assume several profiles (the profile submenu, the avatar button, Guest mode, Add profile, the profile picker at start-up) were not edited one by one. `InProcessBrowserTest::SetUpLocalStatePrefService()` (`chrome/test/base/in_process_browser_test.cc`) and the constructor of `TestingBrowserProcess` (`chrome/test/base/testing_browser_process.cc`) set the registered defaults of `kBrowserGuestModeEnabled`, `kBrowserAddPersonEnabled` and `kBrowserProfilePickerAvailabilityOnStartup` back to the upstream values before anything reads them, so those tests (for example `browser_command_controller_browsertest.cc`, `app_menu_model_browsertest.cc`, `avatar_toolbar_button_browsertest.cc`, `profile_menu_view_browsertest.cc`, the profile picker tests and `action_app_menu_manager_unittest.cc`) still test upstream behaviour, and the policy pref-mapping test still sees the upstream defaults. A browser test that wants davidium's own defaults overrides `ShouldRestoreUpstreamProfilePrefDefaults()` to return false; `BrowserCommandControllerSingleProfileBrowserTest` and `AppMenuModelSingleProfileTest` do that, and `profiles_state_unittest.cc` and `profile_picker_unittest.cc` check the registered defaults and the start-up mode. Incognito windows are off by default as well (`incognito.mode_availability` is registered as `kDisabled` in `chrome/browser/prefs/incognito_mode_prefs.cc`), and a large part of the upstream tests open them (`CreateIncognitoBrowser()` and others), so the harness gives their profiles the upstream default: the `TestingBrowserProcess` constructor keeps an `IncognitoModePrefs::ScopedUseUpstreamDefaultForTesting` alive for the unit tests (every `TestingProfile` registers its prefs while it exists), and `InProcessBrowserTest::SetUp()` creates one before the browser makes its first profile. A browser test of davidium's own default overrides `ShouldRestoreUpstreamIncognitoDefault()` to return false (`BrowserCommandControllerNoIncognitoBrowserTest`, `AppMenuModelNoIncognitoTest`, `DevToolsProtocolNoIncognitoTest`), and a unit test creates a scope with `false` (`incognito_mode_prefs_unittest.cc`). The Incognito menu entries are hidden only while the preference has its registered default, so the upstream tests that set "disabled" themselves (`render_view_context_menu_unittest.cc`) still see the greyed-out entries, and the upstream DevTools tests (`devtools_protocol_browsertest.cc`) still create browser contexts because their profiles have the upstream default; `app_menu_model_browsertest.cc`, `devtools_protocol_browsertest.cc` and `incognito_mode_prefs_unittest.cc` were syntax-checked, not run. Tor Browser's list of search engines, which replaces Chromium's regional lists, is switched on by `davidium::OnBrowserStartup()`, so `components_unittests` and `unit_tests` (which do not run it) keep testing the upstream lists, and `InProcessBrowserTest::SetUp()` keeps a `regional_capabilities::davidium::ScopedUseUpstreamEngineListForTesting` alive for the whole browser test; a browser test of davidium's own list overrides `ShouldRestoreUpstreamSearchEngineList()` to return false. The Connect stage is kept off in the same way: `InProcessBrowserTest::SetUp()` keeps a `davidium::ScopedDisableConnectStageForTesting` alive (`chrome/browser/davidium/tor_connect.h`), so the redirect of http and https loads to the Connect page and the "Not connected" chip of the location bar do not act in upstream browser tests, and a test of davidium's own Connect stage overrides `ShouldDisableUpstreamConnectStage()` to return false (`in_process_browser_test.cc` was syntax-checked, not run). The two start-up switches that hide features are undone the same way: `--disable-blink-features` (the list in `kDisabledBlinkFeatures`, `chrome/browser/davidium/fingerprinting.cc`: the file pickers, WebUSB, the built-in AI APIs, `<fencedframe>`, `navigator.managed`, `window.launchQueue` and the rest) is not added while `InProcessBrowserTest::SetUp()` keeps a `davidium::ScopedUseUpstreamBlinkFeaturesForTesting` alive, and neither is `--davidium-no-origin-trials` (its renderers copy the switch from the browser, so they do not have it either). Such a test keeps upstream's Blink features and origin trials (for example `chrome_origin_trials_browsertest.cc`), so the browser tests that call those APIs (for example `file_system_access_browsertest.cc`, `chrome_file_system_access_permission_context_browsertest.cc`, `file_system_observer_browsertest.cc` and the `isolated_web_app_*` and `web_app_scope_extensions_browsertest.cc` tests) see upstream's renderers, and a test of davidium's own list overrides `ShouldRestoreUpstreamBlinkFeatures()` to return false; the constructor of `InProcessBrowserTest` enables `kBtm` and `kBtmTtl` again, because `--disable-features=DIPS,DIPSTtl` (Bounce Tracking Mitigations) is added in `ChromeMainDelegate::BasicStartupComplete()` for browser tests too, like `EncryptBookmarks` (`btm_devtools_browsertest.cc` and the others that call `BtmService::Get()` keep working; a test that sets the features itself wins). `in_process_browser_test.cc` was syntax-checked, not run, and `fingerprinting.cc` was compiled. The same switch holder also adds `--enable-blink-features=DavidiumExposeVibration,DavidiumExposeReporting,DavidiumExposeClipboardChange` for those tests, because `navigator.vibrate()`, `ReportingObserver` (with the report bodies) and the `clipboardchange` event are hidden by Blink runtime features that are off by default (`client_side_detection_host_browsertest.cc` calls `navigator.vibrate()` and `ads_page_load_metrics_observer_browsertest.cc` creates a `ReportingObserver`); the other `DavidiumExpose*` features have no such harness, as before. `content_browsertests` have none either, so `vibration_browsertest.cc`, `back_forward_cache_features_browsertest.cc` (its vibrate helpers) `cross_origin_embedder_policy_reporting_browsertest.cc` (a `ReportingObserver`) and `clipboard_host_impl_browsertest.cc` (`ClipboardBrowserTest.ClipboardChangeEvent` and `.ClipboardChangeEventNoDuplicateEvents`, which listen for `clipboardchange`) are expected to fail there, and no Blink web test (the web test tree is pruned) was run for the three features. In Blink's own unit tests, `ClipboardChangeEventPrerenderTest` (`clipboard_change_event_controller_unittest.cc`) keeps a `ScopedDavidiumExposeClipboardChangeForTest` alive, because `Clipboard::AddedEventListener()` registers nothing while the feature is off; it was syntax-checked, not run, as `blink_unittests` was not built. The DevTools front end has no such harness: its own end-to-end test `test/e2e/recorder/export.test.ts` stubs `window.showSaveFilePicker` and reads what the stub wrote, but the Recorder export now goes through `InspectorFrontendHost.save()`, so it fails, and the "Save image as" action of the image preview (`ImageView.ts`) has no test; those DevTools tests were not run or edited. The two TypeScript files were type-checked on their own with `tsc` (only the generated `*.css.js` imports could not be resolved), not built with the DevTools build. `in_process_browser_test.cc` and `regional_capabilities_utils_unittest.cc` were syntax-checked with the same method as the files above. `TemplateURLPrepopulateDataTest.HttpsUrls` (`template_url_prepopulate_data_unittest.cc`, `components_unittests`) loops over every engine of `kAllEngines`, which now has davidium's six; Startpage's onion engine (id 122) has an `http` address, as in Tor Browser's data, so 122 is in that test's list of exceptions (syntax-checked). The other tests that loop over all engines (`ValidSearchURLs`, `GetEngineTypeForAllPrepopulatedEngines`, `PrepopulatedEnginesOptInLoaded`, `CheckSearchURLDetection`) were read against the six and should pass, but were not run. A test that sets the preference itself, such as the policy tests, is not affected. These changes were syntax-checked, not run, like the ones above. None of this was run: `unit_tests` and `browser_tests` cannot be built in the pruned tree (the release tarball has no test data, and a few upstream test includes were pruned). The six changed files (`in_process_browser_test.cc`, `testing_browser_process.cc`, `profiles_state_unittest.cc`, `profile_picker_unittest.cc`, `browser_command_controller_browsertest.cc`, `app_menu_model_browsertest.cc`) were only syntax-checked with `clang++ -fsyntax-only` and the flags of `out/Default`; the two unit-test files and `testing_browser_process.cc` needed stand-in headers for pruned files (the safe-browsing build flag, and `signin_pref_names.h` for `profile_picker_unittest.cc`) and still report one error in `testing_browser_process.h` (the `override` of `speech_recognition_small_expert_model_installer()`, which `BrowserProcess` no longer declares, because ungoogled-chromium's `disable-ai.patch` removes it from `browser_process.h` but not from the test header), which no davidium change touches. #54 has the list of tests.

## Adding a command-line switch or `chrome://flags` entry

For a Chromium feature flag or a `chrome://flags` entry, follow `docs/how_to_add_your_feature_flag.md` in the Chromium source tree. Updating `tools/metrics/histograms/enums.xml` is not required.

* Switches that ungoogled-chromium added are defined in `components/ungoogled/ungoogled_switches.cc`, which `patches/extra/ungoogled-chromium/add-components-ungoogled.patch` creates. Add a constant there, then use it.
* davidium's own switches and environment variables are defined in several places. `--davidium-no-tor`, `--davidium-tor-socks-port`, `DAVIDIUM_TOR` and `DAVIDIUM_ALLOW_HOSTS` are in `chrome/browser/davidium/davidium.h`, which `patches/davidium/tor-core.patch` creates (later patches change it). `--davidium-lock-proxy` and the name of the `OnionPotentiallyTrustworthy` feature are in `chrome/browser/davidium/tor_connection_config.h`, together with the logic that decides which switches each mode adds, removes or sets (`ApplyModeSwitches()`, `IsDirectModeRequested()`, `BuildDirectModeHostRules()`, `IsHostResolverRulesSetByDavidium()`, `IsCommaSeparatedSwitchSetByDavidium()`). That file has no dependencies and `davidium_unittests` tests it, so put new mode logic there and keep `davidium.cc` a thin wrapper. `--davidium-security-level` is in `chrome/browser/davidium/fingerprinting.cc`. If a switch is one that davidium sets on its own command line and Chromium's "unsupported command-line flag" infobar lists, teach `davidium::IsStartupSwitchSetByDavidium()` about it, or the infobar shows at every start.

A new feature should be off by default unless it is part of davidium's purpose (privacy, all traffic through Tor). A change must never make the direct (no-Tor) mode the default, turn it on from another setting, or make it easier to turn on by accident. Document a new switch in [flags.md](flags.md).

## Updating to a new Chromium version

Do this in the development container.

1. Put the new version in `chromium_version.txt`. `downloads.ini` builds the download URL and the hash URL from it, so it needs no other change.
2. Unpack the new pristine tree:

    ```sh
    rm -rf /work/pristine
    python3 utils/downloads.py retrieve -i downloads.ini -c /work/cache
    python3 utils/downloads.py unpack -i downloads.ini -c /work/cache /work/pristine
    ```

3. Update the lists of files to prune and to substitute (see below):

    ```sh
    ./devutils/update_lists.py -t /work/pristine
    ```

4. Check the pinned build tools and update `Dockerfile` and `docker/build/build.sh` where they differ:

    ```sh
    ./devutils/check_build_pins.py --tree /work/pristine
    ```

5. Refresh the patches with quilt (see [Changing patches](#changing-patches)): `quilt push -a --refresh`. When a patch fails, run `quilt push -f`, fix the files (`quilt edit`, `quilt add`, `quilt remove`), run `quilt refresh`, and push on. Remove a patch that Chromium made unnecessary, and remove it from `patches/series`. Finish with `quilt pop -a`.
6. Run `./devutils/validate_config.py` and `./devutils/validate_patches.py -l /work/pristine`, and fix what they report. Run `./devutils/check_files_exist.py /work/pristine pruning.list domain_substitution.list` too.
7. Build the browser (`docker compose --profile build run --rm build`) and run it. A new Chromium version is not done until it builds and starts.
8. Submit the result as a pull request.

The bundled components have their own pins. `docker/components/check_updates.py` (run weekly by `.github/workflows/component-updates.yml`) tells you when NoScript, uBlock Origin Lite, Tor, libevent, the Tor pluggable transports, the spell-check dictionary, ungoogled-chromium (`chromium_version.txt` and `revision.txt`), zypak, the Freedesktop runtime branch, the Chromium BaseApp branch or Go (the patch releases of the pinned line; a newer minor line is not reported until go.dev stops listing the pinned one) has a newer release. To update one, follow the header of that script and `docker/components.env`, and update `NOTICE`. Tor, libevent, the transports (the tor expert bundle, `TOR_EXPERT_BUNDLE_VERSION` and one SHA-256 per architecture) and the dictionary (the revision, the file name and the SHA-256) are pinned twice, in the Flatpak manifest and in the `Dockerfile` (stages `tor-build` and `dictionary`); change both together and keep the versions and checksums the same. The script stops with an error when they disagree. The fonts have one list, the `fonts` module of the Flatpak manifest, which `docker/runtime/fetch-fonts.py` reads for the Docker image.

### Domain substitution and the lists

`pruning.list` names the binaries that are removed from the source tree. `domain_substitution.list` names the files in which Google and other domain names are replaced, using the expressions in `domain_regex.list`. `devutils/update_lists.py` generates both lists from a pristine tree. It does not download anything: the tree has to exist. Its pruning and exclusion patterns are written in the script. Pass `-h` for the options, for example `--domain-exclude-prefix` to leave more files out and `--no-error-unused` to not treat unused patterns as an error.

The lists are generated from the unpatched tree, so files that davidium's patches create (such as `chrome/browser/davidium/`) are not in `domain_substitution.list`, and their URLs stay as written. Files that patches edit and that must not be substituted are listed in `DOMAIN_EXCLUDE_PREFIXES` in `update_lists.py`.

## Fixing patches after a failed build

If domain substitution has not been applied to the tree you are working in, the steps in [Changing patches](#changing-patches) work. A tree with domain substitution applied gives patches that depend on the substitution, which is wrong. The tree of a build (`/work/src`) has it applied.

To fix a patch in a tree with domain substitution applied, undo the substitution first, using the cache file the build wrote:

```sh
python3 utils/domain_substitution.py revert -c /work/domsubcache.tar.gz /work/src
```

Then change the patch as described above, and apply the substitution again:

```sh
python3 utils/domain_substitution.py apply -r domain_regex.list -f domain_substitution.list -c /work/domsubcache.tar.gz /work/src
```

You do not have to touch `/work/src` by hand to test a change. The build moves the tree to the new patches in place when only davidium's patches, the branding or the substitution lists changed (see [Incremental rebuilds](building.md#incremental-rebuilds)).
