# Developer utilities for davidium

Scripts for developing davidium's patch set and build configuration. The descriptions at the top of each script say more. CI runs the checks below (see `.github/workflows/ci.yml`).

Everything here is meant to run in a development shell or container, from the repository root.

## Checks

* `validate_config.py`: sanity checks over the config files (patches exist and are in `patches/series` once, GN flags sorted, `downloads.ini` format). Calls `check_patch_files.py`, `check_gn_flags.py` and `check_downloads_ini.py`, which can also run alone.
* `validate_patches.py`: checks that every patch applies, in order, to a Chromium source tree (`-l <tree>`). Without a tree, `-r` fetches the files the patches touch from Google's servers (needs `requests`). `-c DIR` is a debugging option that stores those files in an empty directory.
* `check_files_exist.py`: checks that every file named in `pruning.list` and `domain_substitution.list` exists in a source tree.
* `check_build_pins.py`: checks the pinned build tools (Node.js, Go, TypeScript, libclang, esbuild) in `Dockerfile` and `docker/build/build.sh` against the Chromium source.

## Maintenance

* `update_lists.py`: updates `pruning.list` and `domain_substitution.list` from a pristine Chromium source tree (`-t <tree>`, which must already exist: the script downloads nothing) after a Chromium version change.
* `protect_master.sh`: sets branch protection through the GitHub API (owner only, needs `gh`).
* `set_quilt_vars.sh`, `set_quilt_vars.fish`: set the quilt variables for editing `patches/` (use `source`).

## Code checks

* `run_utils_pylint.py`, `run_devutils_pylint.py`, `run_other_pylint.py`: Pylint over `utils/` and `devutils/` (the other script is the shared runner). CI uses `--hide-fixme`.
* `run_utils_tests.sh`, `run_devutils_tests.sh`: pytest for `utils/tests` and `devutils/tests`.
* Formatting is yapf with the repository's `.style.yapf`: `python -m yapf --style .style.yapf -e '*/third_party/*' -rpd utils devutils` must print nothing.

`third_party/` holds vendored libraries (see its README).
