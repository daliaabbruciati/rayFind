# RayFind 🔍

## Every file, at light speed.

<img width="2688" height="1512" alt="Gemini_Generated_Image_6ee407cdf16f899d" src="https://github.com/user-attachments/assets/580e18e1-865f-4615-96a6-85dbafb3e587" />

[![CI](https://github.com/daliaabbruciati/rayFind/actions/workflows/ci.yml/badge.svg)](https://github.com/daliaabbruciati/rayFind/actions/workflows/ci.yml)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)](#requirements)
<a href="https://buymeacoffee.com/daliaabbr" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" height="29"></a> [![PayPal](https://img.shields.io/badge/Donate-PayPal-003087?style=for-the-badge&logo=paypal&logoColor=white)](https://paypal.me/daliaabbruciati)

RayFind is a minimal, Spotlight-style launcher for macOS that finds files and apps by name in **Downloads, Documents, Desktop and Applications**, plus **external drives** (USB sticks, SD cards, external SSDs). It keeps its own SQLite index, so it does not depend on Spotlight — which often fails or is slow on external volumes, especially exFAT/FAT32 drives.

<a href="https://www.producthunt.com/products/rayfind?embed=true&amp;utm_source=badge-featured&amp;utm_medium=badge&amp;utm_campaign=badge-rayfind" target="_blank" rel="noopener noreferrer"><img alt="RayFind - Find any Mac file or app at light speed even on USB drives | Product Hunt" width="250" height="54" src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1378565&amp;theme=light&amp;t=1798115544353"></a>

## Features

- **Instant search** over file and folder names, with tiered ranking: exact name → prefix → word start → substring → fuzzy fallback always last (e.g. `rnte` → `RayNote.md`). Closest matches can never be pushed down by loose fuzzy matches
- **Only your folders, never app internals**: indexes `~/Downloads`, `~/Documents`, `~/Desktop` and the Applications folders (`/Applications`, `/System/Applications`, `~/Applications`). Everything else in `~/Library` is skipped, along with hidden items and the contents of `.app`/bundle packages. WhatsApp media, Chrome databases, caches and pnpm/npm stores never appear in results
- **Apps are first-class results**: each application bundle in the Applications folders is indexed as one entry, so you can type an app name and press `⏎` — its internal files are never indexed
- **External volumes included**: USB sticks, SD cards and external disks are indexed automatically on mount (on by default; can be turned off in Settings)
- **Fast parallel scanning**: several workers walk directories with POSIX `opendir`/`lstat` and flush batches to SQLite; full rebuilds happen in a staging file and are swapped in atomically, so search stays usable during indexing
- **Live updates**: FSEvents keeps the index in sync on APFS/HFS+ volumes; the persisted index is reused on launch
- **Hides when you leave, easy to come back**: clicking another app hides the panel, but RayFind stays among your open apps (Dock, `⌘Tab`, Mission Control / App Exposé). Return via those gestures or `⌥⌘Space` and the previous query and results are still there
- **Movable like a real window**: drag the grabber at the top (or any empty area) with the mouse; the position is remembered
- **Native and tiny**: Swift + SwiftUI/AppKit, no third-party dependencies (SQLite is built into macOS)
- **Menu bar icon included**: quick access to open, reindex, settings and quit

## Requirements

- macOS 14 Sonoma or later
- Xcode or the Xcode Command Line Tools (`xcode-select --install`)
- Swift 5.9+ (bundled with the toolchain above)

## Download & install

Grab the latest prebuilt app from the [Releases page](https://github.com/daliaabbruciati/rayFind/releases/latest):

1. Download the latest `RayFind-<version>-macOS-universal.zip` (Intel + Apple Silicon, macOS 14+)
2. Unzip it and move `RayFind.app` to `/Applications`
3. Launch RayFind. If macOS blocks the first launch, see **Gatekeeper** below.
4. Grant **Full Disk Access** when the panel asks for it (see [First run: Full Disk Access](#first-run-full-disk-access)).

> **⚠️ Before the first launch — two things to know**
>
> - **Gatekeeper / "damaged" warning**: release builds are **ad-hoc signed and not notarized by Apple**. On the first launch macOS may say it cannot verify the app or that it is damaged. Open it with **right-click → Open** (or *System Settings → Privacy & Security → Open Anyway*), or remove the quarantine flag in Terminal:
>   ```bash
>   xattr -dr com.apple.quarantine /Applications/RayFind.app
>   ```
>   Only do this for the official release downloaded from this repository. Alternatively build from source below — no Gatekeeper warning.
> - **Full Disk Access**: RayFind needs it to read `Desktop`, `Documents`, `Downloads` and external drives. Enable RayFind in *System Settings → Privacy & Security → Full Disk Access*, then click **Check Again** in the panel. Without it the panel shows the onboarding screen and cannot search.

## Build & run

```bash
git clone https://github.com/daliaabbruciati/rayFind.git
cd rayFind
./scripts/build.sh            # builds build/RayFind.app and opens it
./scripts/build.sh --universal --no-open  # universal binary without launching
```

Recommended (keeps the Full Disk Access permission across rebuilds):

```bash
./scripts/build.sh --install  # builds, copies to /Applications and opens it
```

The app is built locally and ad-hoc signed — no Apple Developer account required.

## First run: Full Disk Access

macOS protects folders like Desktop, Documents, Downloads and Library behind **Full Disk Access**. Without it RayFind cannot read all the files in your indexed folders without extra prompts. On first launch the panel will guide you:

1. Click **Open System Settings**
2. Go to **Privacy & Security › Full Disk Access**
3. Enable **RayFind**
4. Click **Check Again** in the panel

RayFind starts indexing your Downloads, Documents, Desktop and Applications folders, plus any external volume already mounted (and any drive plugged in later). You can type while the first scan is running: the panel shows the indexing progress and automatically refreshes the results as soon as the scan finishes. On later launches the existing index is reused immediately — opening RayFind never wipes it — and only missing roots are scanned. A full rebuild is built in the background and swapped in, so the previous index remains searchable until the new one is ready.

> Tip: install to `/Applications` before granting the permission. If you rebuild the app in a different location, macOS may ask for access again.

## Troubleshooting

### macOS says RayFind is damaged, cannot be opened, or cannot verify the developer

This is expected for local releases: the app is **ad-hoc signed and not notarized by Apple** (there is no paid Apple Developer certificate yet). Make sure you downloaded the zip from this repository's [Releases page](https://github.com/daliaabbruciati/rayFind/releases/latest), move `RayFind.app` to `/Applications`, then either:

- right-click `RayFind.app` → **Open**, then confirm **Open** in the dialog; or
- go to *System Settings → Privacy & Security* and click **Open Anyway**; or
- remove the quarantine flag in Terminal:
  ```bash
  xattr -dr com.apple.quarantine /Applications/RayFind.app
  ```

If you prefer to avoid Gatekeeper entirely, build locally from source with `./scripts/build.sh --install`.

### The RayFind panel only shows the Full Disk Access screen

RayFind cannot see your files until it has Full Disk Access. Open *System Settings → Privacy & Security → Full Disk Access*, enable the toggle next to **RayFind**, then press **Check Again** in the panel. Do not drag `RayFind.app` elsewhere or rebuild it between enabling the toggle and clicking **Check Again**; if you do, re-enable access for the new copy. Your existing index is preserved.

### After an update or rebuild, macOS asks for Full Disk Access again

Ad-hoc signatures change whenever the app is rebuilt, so macOS treats it as a new app and asks for permission again. Enable RayFind again in *Full Disk Access* and click **Check Again**: the existing index is reused (or rebuilt once in the background if the indexing scope changed), it is not lost.

### An external drive does not appear in results

Check that **Index external volumes (USB sticks, external disks)** is enabled in RayFind Settings and that the disk is mounted in Finder. Newly mounted volumes are scanned automatically; you can also reopen Settings and choose **Reindex everything** if the drive was plugged in before enabling the option.

## Usage

| Shortcut | Action |
|---|---|
| `⌥⌘Space` | Open / close the RayFind panel (global) |
| Type | Search file and folder names |
| `↑` / `↓` | Move through results |
| `⏎` | Open the selected file or folder |
| `⌘⏎` | Reveal it in Finder |
| `⌘Y` | Quick Look preview |
| `esc` | Hide the panel (the query is kept for next time) |

The panel behaves like a normal app window that gets out of the way: as soon as you switch to another app it hides, while RayFind stays open in the Dock, `⌘Tab` and Mission Control/App Exposé. Pick it again with those gestures, the Dock icon, or `⌥⌘Space` and you land on the same query and results (text selected so typing starts a new search). To move the window, drag the small grabber at the top centre or any empty area with the mouse; RayFind remembers the position.

Click the magnifying-glass icon in the menu bar to open the panel, reindex everything, open settings, or quit.

## Settings

- **Indexed folders** — always `~/Downloads`, `~/Documents`, `~/Desktop`, `/Applications`, `/System/Applications` and `~/Applications` (when present)
- **Index external volumes** — on by default; USB sticks, SD cards and external disks are indexed on mount. Turn off if you want only the standard folders
- **Excluded folder names** — comma-separated names skipped anywhere in the tree (default: `.git, node_modules, .Trash, Caches, DerivedData, .Spotlight-V100, .fseventsd, .TemporaryItems, .DocumentRevisions-V100`)
- **Always excluded** — internal app/system data can never be searched: hidden files/folders (names starting with `.`) and the contents of `.app`/bundle packages (the bundle itself stays visible as one entry, so apps are searchable). Inside `~/Library` only iCloud Drive (`Mobile Documents`) and cloud-sync folders (`CloudStorage`) would be traversed, but those folders are outside the default scope anyway
- **Reindex everything** — needed after changing exclusions; after an app update that changes the built-in scope or exclusion rules, RayFind rebuilds the index automatically once in the background
- **Index location** — `~/Library/Application Support/RayFind/index.sqlite3`

## How it works

```
Downloads, Documents, Desktop, Applications + external volumes (/Volumes/*)
        │
        ▼
Indexer (recursive scan, batched inserts)
        │
        ▼
SQLite index  ──►  Search engine (prefix/substring + fuzzy ranking, off the main thread)
        ▲                 │
 FSEvents watcher         ▼
 (live changes;      Floating NSPanel
  rescan on mount     (SwiftUI)
  for exFAT)
```

- **Indexed roots**: `~/Downloads`, `~/Documents`, `~/Desktop` (three separate store entries), `/Applications`, `/System/Applications`, `~/Applications` when present, plus mounted external local volumes (`/Volumes/*`) detected via `mountedVolumeURLs` and indexed on mount (enabled by default). System and network volumes are skipped. Containers, app data and the rest of the home folder are never walked.
- **Exclusions and app bundles**: hidden entries (anything starting with `.`) are ignored everywhere; app packages (`.app`, `.framework`, `.bundle`, `.plugin`, `.xpc`, …) are indexed only as a single entry and never entered — a new app in `/Applications` is added to the index, but changing files inside it is ignored. Inside `~/Library` only `Mobile Documents` (iCloud Drive) and `CloudStorage` (Dropbox/Google Drive/OneDrive sync folders) would be traversed; none of Library is under the default roots. Changing the built-in scope bumps `Settings.exclusionPolicyVersion`, which triggers one background rebuild and clears old rows.
- Each scan runs on several worker threads using POSIX `opendir`/`lstat` instead of `FileManager.enumerator`, and batches rows into SQLite (2.500 per transaction). A full rebuild writes into a staging SQLite file (`index.sqlite3.building`) with lookup indexes dropped during insertion (`beginBulk()`/`endBulk()`) and atomically replaces the live index at the end; searches keep using the complete previous index in the meantime. Incremental FSEvents updates and mounted-volume scans write to the live index directly, without dropping its indexes.
- **Launching** reuses the persisted index when all current roots are already present; a full rebuild happens on first run, after a scope/exclusion change, or when choosing *Reindex everything*. Missing roots (or a newly enabled external volume) are scanned on their own. Whenever indexing finishes or updates the index, the visible search is automatically refreshed, so results never stay stuck on an older query.
- **FSEvents** reports changed paths with a short debounce; the indexer rescans only the affected files/folders.
- **exFAT/FAT32** drives do not deliver reliable FSEvents, so they are rescanned from scratch each time they are mounted.
- Search never touches the filesystem: it queries SQLite by name (case-insensitive, all tokens must match) and ranks candidates in Swift in strict quality tiers: exact match → prefix → word start → substring → multi-token phrase → fuzzy subsequence. A fuzzy pass (density-limited, so loose letter soup is rejected) kicks in only when substring results are scarce and can never outrank a real match.
- The search is split in two passes. The fast pass runs on every keystroke: prefix matches come from an index range scan on `name_lower`, while substring matches are fetched with `LIMIT` and no global sort, so even a broad query like `k` returns in a few milliseconds instead of sorting every match. Rapid keystrokes coalesce — stale queued searches are skipped so results never lag behind the text. The slow fuzzy scan runs only after a short typing pause, on a separate read-only SQLite connection and queue, and its results are appended at the bottom while preserving the current selection. A generation counter discards any completion for an older query.

## Development hooks

Handy when working on the UI without granting permissions or touching your real index:

```bash
RAYFIND_ASSUME_FDA=1 RAYFIND_DATA_DIR=/tmp/rayfind-dev \
  build/RayFind.app/Contents/MacOS/RayFind
```

- `RAYFIND_ASSUME_FDA=1` — skip the Full Disk Access check
- `RAYFIND_DATA_DIR=...` — use a custom folder for `index.sqlite3`
- `RAYFIND_ALLOW_MULTIPLE=1` — bypass the single-instance guard

## Window behaviour

RayFind runs as a regular app with a single search window (`hidesOnDeactivate = true`) plus a menu bar icon. This combination gives the best of both worlds: the window disappears when another app takes focus, yet RayFind remains a first-class app in the Dock, `⌘Tab`, Mission Control and App Exposé, so macOS gestures can bring the search back. The window is restorable and draggable; its position is kept across openings.

## Single instance

RayFind lives in the menu bar, so only one copy may run at a time. Launching the app again (from `/Applications`, from `build/`, or by double-clicking) does not create a second icon: the new process exits immediately and asks the running instance to show its panel. This prevents the classic "installed + local build" double-icon situation.

## Contributing

Contributions are welcome — bug reports, feature ideas, code, docs, tests and translations!

- Read [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, guidelines and how to verify changes.
- Open bugs and feature requests with the GitHub issue templates; for larger features, please open an issue first so we can agree on scope and UX.
- Fork the repository, create a branch from `main`, make a focused change and open a pull request using the template. CI builds the app on macOS for every PR.
- Please follow the [Code of Conduct](CODE_OF_CONDUCT.md).

Useful areas where help is appreciated: automated tests (ranking, indexing/exclusions, SQLite queries), UI localization, accessibility, refinements to QuickLook/Finder integration, and documentation with screenshots.

## Security & privacy

RayFind works completely offline: it does not use the network, has no telemetry and stores the index and preferences locally (`~/Library/Application Support/RayFind/index.sqlite3` and `UserDefaults`). File contents are never read or indexed — only names of files and folders in the configured locations.

If you find a vulnerability or privacy issue, **do not open a public issue** and never attach your index or personal paths. Follow [SECURITY.md](SECURITY.md) to report it privately.

## License

RayFind is released under the [Apache License 2.0](LICENSE).
Copyright 2026 Dalia Abbruciati — see [NOTICE](NOTICE).

## Limitations

- File **names only**: file contents are not indexed.
- Default scope is limited to Downloads, Documents, Desktop, the Applications folders and mounted external volumes; other folders (including iCloud Drive, CloudStorage, projects elsewhere in the home folder) are not indexed unless they live inside those folders or on an external drive.
- Network volumes are not indexed.
- Excluded folder names are case-sensitive, like the macOS filesystem.
- Rebuilding to a different path may require granting Full Disk Access again.
- Local builds are ad-hoc signed and not notarized by Apple.


## ☕️ Thank U
<a href="https://buymeacoffee.com/daliaabbr" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" height="29"></a> [![PayPal](https://img.shields.io/badge/Donate-PayPal-003087?style=for-the-badge&logo=paypal&logoColor=white)](https://paypal.me/daliaabbruciati)
