# Contributing to Weaver PDF

Start with a small, reproducible change. For an issue, include the macOS version, Apple Silicon model, steps, expected result and what happened. Use a generated document that demonstrates the problem. Keep personal documents, signatures, credentials and local paths out of issues and pull requests.

## Development

1. Install Xcode Command Line Tools on an Apple Silicon Mac running macOS 15 or later.
2. Run `./bootstrap.sh` once to download and verify the pinned Blood toolchain.
3. Run `make test` from the project root. AppKit checks require a logged-in graphical session.
4. Use `make run` to try the change. If you change packaging, also run `make dmg`.

Write logic in Blood, under `core/`, and keep Swift for views and calls to Apple frameworks. Swift calls Blood through functions exported as `weaver_*`. Pass whole pages or lists in one call, check `blood_last_trap_code()` after it, and free any bytes it returns. An export that can return no bytes must return `Option<MutPtr<u8>>`, because a null `MutPtr` traps in the app but not in `blood test`. Use the shared page plan and output validation for the GUI and automation. Add a regression test for a bug. Test PDF changes with generated inputs, reopen the result and confirm source files stay unchanged.

For interface changes, check the smallest window and a wide window in both appearances. Try keyboard focus, Escape, disabled actions and the overflow menu. Include screenshots with synthetic content when useful.

## Pull requests

Use [Conventional Commits](https://www.conventionalcommits.org/) and keep each commit focused. Examples include `feat: add page extraction`, `fix: keep page selection after undo`, `test: cover rotated pages` and `docs: explain export options`.

Explain the user-visible change, list checks you ran and call out anything untested. Keep generated files and toolchains out of Git. Include attribution and license terms for any new dependencies. Contributions are under the project's [MIT license](LICENSE).
