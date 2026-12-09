*(Please read CODE_OF_CONDUCT.md before submitting. Only the repository owner pushes to this repository, so open pull requests from a fork.)*

## What and why

<!-- What does this change, and why? Link the issue it fixes. -->

## Checklist

- [ ] I opened this from a fork
- [ ] I have the right to license this change under BSD-3-Clause, and I listed any third-party code and its license in the description. New third-party code, patches or bundled components are recorded in `NOTICE` and keep their original copyright headers
- [ ] Patches apply cleanly: `./devutils/validate_patches.py -l <chromium source tree>` passes
- [ ] `patches/series` is updated for added, removed or reordered patches, and `./devutils/check_patch_files.py` passes
- [ ] `./devutils/validate_config.py` passes
- [ ] Python changes in `utils/` or `devutils/` pass yapf (`.style.yapf`) and pylint (`./devutils/run_utils_pylint.py`, `./devutils/run_devutils_pylint.py`) and their tests
- [ ] No privacy regression: nothing reaches the network outside Tor (DNS, WebRTC, QUIC/UDP, DoH, prefetch, update checks), and the direct (no-Tor) mode is still opt-in and off by default
- [ ] I said honestly what I built, ran and tested, and what I did not
