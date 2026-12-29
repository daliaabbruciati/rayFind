<img width="2688" height="1512" alt="Gemini_Generated_Image_6ee407cdf16f899d" src="https://github.com/user-attachments/assets/580e18e1-865f-4615-96a6-85dbafb3e587" />

<div align="center">


<h3 align="center">An offline file launcher for macOS that actually finds files on exFAT USB drives and SD cards.</h3>
<p align="center">Spotlight often skips, stalls on, or never finishes indexing exFAT/FAT32 volumes — the format used by most USB sticks and camera SD cards. RayFind keeps its own SQLite index of file names, scans external drives the moment you plug them in, and needs zero network access.</p>

[![CI](https://github.com/daliaabbruciati/rayFind/actions/workflows/ci.yml/badge.svg)](https://github.com/daliaabbruciati/rayFind/actions/workflows/ci.yml)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)](#requirements)
</div>

RayFind is a 2.6 MB native Swift app with no third-party dependencies. On the author's Mac (v0.1.1) the index holds **24,751 file names** across Desktop, Downloads and the Applications folders — and it indexes any exFAT USB drive or SD card the moment you plug it in.

<a href="https://www.producthunt.com/products/rayfind?embed=true&amp;utm_source=badge-featured&amp;utm_medium=badge&amp;utm_campaign=badge-rayfind" target="_blank" rel="noopener noreferrer"><img alt="RayFind - Find any Mac file or app at light speed even on USB drives | Product Hunt" width="250" height="54" src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1378565&amp;theme=light&amp;t=1798115544353"></a>



## Install

### Homebrew

```bash
brew trust --cask daliaabbruciati/tap/rayfind   # Homebrew 7+: allow this third-party cask
brew install --cask daliaabbruciati/tap/rayfind
```

The cask installs `RayFind.app` and clears the quarantine flag for you. The binary is **ad-hoc signed, not notarized by Apple**, so the first launch may still need *right-click → Open*. On Homebrew versions without `brew trust`, skip the first line.

### Manual
Prefer a manual install? Download `RayFind-<version>-macOS-universal.zip` (Intel + Apple Silicon, macOS 14+) from the [Releases page](https://github.com/daliaabbruciati/rayFind/releases/latest), unzip it and move `RayFind.app` to `/Applications`. To clear Gatekeeper in one command:

```bash
xattr -dr com.apple.quarantine /Applications/RayFind.app
```

Only run that on the official release from this repository, or build from source (no Gatekeeper warning):

```bash
git clone https://github.com/daliaabbruciati/rayFind.git
cd rayFind
./scripts/build.sh --install   # builds, copies to /Applications and opens it
```

### First run: Full Disk Access (once)

macOS blocks access to Desktop, Documents, Downloads and external drives until you allow it. Without Full Disk Access the panel only shows the onboarding screen.

1. Click **Open System Settings** in the panel.
2. Go to **Privacy & Security › Full Disk Access** and enable **RayFind**.
3. Click **Check Again** in the panel.

Install to `/Applications` *before* granting access: ad-hoc signatures change on every rebuild, so a different copy or a recompiled app will need the permission again (your index is kept).

## Usage

| Shortcut | Action |
|---|---|
| `⌥⌘Space` | Open / close the RayFind panel (global) |
| Type | Search file and folder names |
| `↑` / `↓` | Move through results |
| `⏎` | Open the selected file or folder |
| `⌘⏎` | Reveal in Finder |
| `⌘Y` | Quick Look preview |
| `esc` | Hide the panel (query is kept) |

RayFind hides when you switch to another app but stays in the Dock, `⌘Tab` and Mission Control — come back and your query and results are still there. Drag the top grabber (or any empty area) to move the window; the position is remembered. The menu bar icon opens the panel, reindexes, opens settings and quits.

## Features

- **Tiered ranking**: exact name → prefix → word start → substring → multi-token phrase → fuzzy subsequence (`rnte` → `RayNote.md`). Fuzzy matches never outrank a real match.
- **External volumes by default**: USB sticks, SD cards and external disks are indexed on mount. Turn it off in Settings if you don't want them.
- **Apps are first-class results**: each application bundle is one entry you can launch with `⏎`; its internals are never indexed.
- **Stays usable while indexing**: full rebuilds write to a staging SQLite file and swap in atomically, so search keeps working on the previous index.
- **Live updates**: FSEvents keeps APFS/HFS+ volumes in sync; exFAT/FAT32 drives are rescanned on mount. The persisted index is reused on launch.

## How it works

```
Downloads, Documents, Desktop, Applications + mounted external volumes
        │
        ▼
Indexer (parallel opendir/lstat scan, 2,500-row SQLite batches)
        │
        ▼
SQLite index  ──►  Search (indexed prefix/substring pass, timed fuzzy pass)
        ▲                 │
 FSEvents watcher         ▼
 (rescan on mount   Floating NSPanel (SwiftUI)
  for exFAT/FAT32)
```

- **Why not `FileManager.enumerator`?** Each worker walks directories with POSIX `opendir`/`lstat`, which avoids the overhead and eager loading of Foundation enumerators and gives predictable memory use on large external volumes.
- **Shadow rebuilds**: a full rebuild drops lookup indexes during insertion (`beginBulk()`/`endBulk()`) in `index.sqlite3.building` and atomically replaces the live index when done. Incremental updates write to the live index directly.
- **Why exFAT is rescanned on mount**: exFAT/FAT32 volumes don't deliver reliable FSEvents, so trusting them would leave stale results. Scanning the volume fresh on mount is the reliable option.
- **Two-pass search**: the fast pass runs on every keystroke — prefix matches via an index range scan on `name_lower`, substring matches with `LIMIT` and no global sort. Keystrokes coalesce and stale searches are discarded. The fuzzy pass runs only after a typing pause, on a separate read-only SQLite connection, and appends results at the bottom without moving the selection.
- **Scope**: `~/Downloads`, `~/Documents`, `~/Desktop`, the Applications folders (`/Applications`, `/System/Applications`, `~/Applications`) and mounted local external volumes (`/Volumes/*`, enabled by default). Network and system volumes are skipped. Hidden entries (`.`) and the contents of `.app`/`.framework`/`.bundle`-style packages are never walked.

## Privacy

- **Only the folders above are scanned — nothing in `~/Library`.** WhatsApp media, Chrome databases, caches and package manager stores never appear in results.
- **Names only.** File contents are never read or indexed.
- **Fully offline.** No network access, no telemetry, no accounts. The index lives at `~/Library/Application Support/RayFind/index.sqlite3`, settings in `UserDefaults`.

Report vulnerabilities privately following [SECURITY.md](SECURITY.md) — please don't open a public issue or attach your index or personal paths.

## Settings

- **Indexed folders** — the roots listed above (fixed).
- **Index external volumes** — on by default.
- **Excluded folder names** — comma-separated names skipped anywhere in the tree (default: `.git, node_modules, .Trash, Caches, DerivedData, .Spotlight-V100, .fseventsd, .TemporaryItems, .DocumentRevisions-V100`). Matching is case-sensitive, like the macOS filesystem.
- **Always excluded** — hidden entries and package contents.
- **Reindex everything** — needed after changing exclusions. After an update that changes the built-in scope, RayFind rebuilds once in the background automatically.

## Limitations

- File **names only** — contents are not searched.
- Only the default roots and external volumes are indexed; projects or folders elsewhere in your home folder are not (unless they live inside a configured root or on an external drive).
- Network volumes are not indexed.
- Local builds are ad-hoc signed and not notarized.

## Troubleshooting

<details>
<summary>Gatekeeper says RayFind is damaged or cannot be verified</summary>

Expected for an ad-hoc signed, non-notarized release. Make sure you downloaded the zip from the [Releases page](https://github.com/daliaabbruciati/rayFind/releases/latest) or installed via Homebrew, then either *right-click → Open*, *System Settings → Privacy & Security → Open Anyway*, or:

```bash
xattr -dr com.apple.quarantine /Applications/RayFind.app
```
</details>

<details>
<summary>The panel only shows the Full Disk Access screen</summary>

Enable RayFind in *System Settings → Privacy & Security → Full Disk Access* and press **Check Again**. If you moved or rebuilt the app in between, re-enable access for the new copy. Your existing index is kept.
</details>

<details>
<summary>An external drive does not appear in results</summary>

Check that **Index external volumes** is enabled in Settings and that the disk is mounted in Finder. Newly mounted volumes scan automatically; if the drive was plugged in before you enabled the option, use **Reindex everything**. exFAT/FAT32 drives rescan on every mount, so give the scan a moment.
</details>

<details>
<summary>macOS asks for Full Disk Access again after an update or rebuild</summary>

Ad-hoc signatures change on rebuild, so macOS treats the app as new. Enable the toggle again and press **Check Again** — the index is reused, or rebuilt once in the background if the indexing scope changed.
</details>

## Development

```bash
RAYFIND_ASSUME_FDA=1 RAYFIND_DATA_DIR=/tmp/rayfind-dev \
  build/RayFind.app/Contents/MacOS/RayFind
```

- `RAYFIND_ASSUME_FDA=1` — skip the Full Disk Access check
- `RAYFIND_DATA_DIR=...` — use a custom folder for `index.sqlite3`
- `RAYFIND_ALLOW_MULTIPLE=1` — bypass the single-instance guard

RayFind runs one instance at a time: launching it again focuses the running copy's panel instead of creating a second icon. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and guidelines.

## Contributing

Bug reports, ideas, code, docs, tests and translations are welcome. For larger features, open an issue first so we can agree on scope and UX. CI builds the app on every PR, and the [Code of Conduct](CODE_OF_CONDUCT.md) applies.

Areas where help is especially appreciated: automated tests (ranking, indexing/exclusions, SQLite queries), UI localization, accessibility, refinements to Quick Look and Finder integration, and documentation with screenshots.

## Requirements

macOS 14 Sonoma or later. To build: Xcode or the Command Line Tools (`xcode-select --install`), Swift 5.9+.

## License

[Apache License 2.0](LICENSE) · Copyright 2026 Dalia Abbruciati · see [NOTICE](NOTICE).

---

## If RayFind saves you time

<a href="https://buymeacoffee.com/daliaabbr" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" height="29"></a> [![PayPal](https://img.shields.io/badge/Donate-PayPal-003087?style=for-the-badge&logo=paypal&logoColor=white)](https://paypal.me/daliaabbruciati)
