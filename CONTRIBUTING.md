# Contributing to RayFind

Thanks for taking the time to improve RayFind! Bug reports, feature ideas,
documentation fixes, translations and code contributions are all welcome.

RayFind is a small native macOS app built with Swift, SwiftUI/AppKit and SQLite,
with no third-party dependencies. Keeping it tiny, fast and focused is part of
its design — please keep that in mind when proposing changes.

## Ways to contribute

- **Report a bug**: open an issue using the bug report template. Include your
  macOS version (`sw_vers`), the RayFind version/commit, steps to reproduce,
  what you expected and what happened instead.
- **Propose a feature**: open an issue using the feature request template before
  writing a large pull request, so we can agree on scope and UX first.
- **Send a pull request**: fixes, features, tests, README improvements,
  localization and refactors are welcome.
- **Improve docs or translations**: the code and README are in English, while
  the app UI is currently in Italian. Localization help is appreciated.

Please search existing issues and pull requests before opening a new one.

## Development setup

Requirements:

- macOS 14 Sonoma or later
- Xcode or the Xcode Command Line Tools (`xcode-select --install`)
- Swift 5.9+ (bundled with the toolchain above)

Clone and build:

```bash
git clone https://github.com/daliaabbruciati/rayFind.git
cd rayFind
swift build                      # debug build
./scripts/build.sh --no-open     # release build + build/RayFind.app bundle
./scripts/build.sh               # same, then launches the app
./scripts/build.sh --install     # installs to /Applications and launches
```

To test the full app with a fresh index (without touching your real data or
needing Full Disk Access in a terminal), use the development hooks:

```bash
RAYFIND_ASSUME_FDA=1 RAYFIND_SHOW_PANEL=1 RAYFIND_DATA_DIR=/tmp/rayfind-dev \
  build/RayFind.app/Contents/MacOS/RayFind
```

See the *Development hooks* section of the [README](README.md) for all
environment variables.

### Tests and checks

There is currently no automated unit-test suite in the repository. Before
opening a pull request:

- make sure `swift build -c release` succeeds without errors;
- manually verify the behaviour you changed, including at least one search
  flow (`⌥⌘Space`, type, arrow keys, `⏎`, `esc`);
- if you change search ranking, SQLite queries or indexing/exclusions, explain
  in the PR how you checked correctness and performance;
- if you change the UI, attach a screenshot or short screen recording.

Adding automated tests is very welcome: if you introduce a test target, make
sure it runs with `swift test` and mention it in the PR.

## Pull request guidelines

1. Fork the repository and create a branch from `main`:
   ```bash
   git checkout -b feature/short-description
   ```
2. Keep pull requests focused: one feature or bug fix per PR, with a clear
   description of the problem and solution.
3. Match the existing code style (Swift naming, small focused types, comments
   only where they clarify non-obvious behaviour). Do not add third-party
   dependencies without discussing it in an issue first.
4. Keep the app's core guarantees intact:
   - file/folder **names only**, never file contents;
   - search must stay fast and usable while indexing;
   - fuzzy matches must never outrank real matches;
   - internal app/system data, hidden entries and app bundle contents are not
     indexed;
   - no network access or telemetry: the index and preferences stay local.
5. If your change affects usage, settings, indexed folders or exclusions,
   update the README (and the settings copy if needed).
6. Rebuild and test locally (`./scripts/build.sh --no-open` and launch the app).
   Make sure the working tree contains only intended changes, and do not commit
   `.build/`, `build/` or your local `index.sqlite3`.
7. Open the pull request using the template and fill in the checklist.

By submitting a pull request you agree that your contribution is licensed under
the [Apache License 2.0](LICENSE), like the rest of the project. No separate CLA
is required.

## Reporting security or privacy issues

Please do **not** open a public issue for vulnerabilities or reports containing
personal file names/paths. Follow [SECURITY.md](SECURITY.md) instead.

## Code of Conduct

By participating in this project you agree to follow the
[Code of Conduct](CODE_OF_CONDUCT.md). Be kind, constructive and respectful.
