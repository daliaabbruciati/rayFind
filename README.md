# RayFind

**Every file, at light speed.**

RayFind is a minimal, Spotlight-style launcher for macOS that finds files by name across your Mac **and external drives** (USB sticks, SD cards, external SSDs). It keeps its own SQLite index, so it does not depend on Spotlight — which often fails or is slow on external volumes, especially exFAT/FAT32 drives.

```
⌥⌘Space  →  type  →  ⏎
```

## Features

- **Instant search** over file and folder names, with tiered ranking: exact name → prefix → word start → substring → fuzzy fallback always last (e.g. `rnte` → `RayNote.md`). Closest matches can never be pushed down by loose fuzzy matches
- **Only your files, never app internals**: everything in `~/Library` except iCloud Drive and cloud-sync folders is skipped, along with hidden items and the contents of `.app`/bundle packages. WhatsApp media, Chrome databases, caches and pnpm/npm stores never appear in results
- **External volumes included**: USB sticks, SD cards and external disks are indexed automatically on mount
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

## Build & run

```bash
git clone https://github.com/daliaabbruciati/rayFind.git
cd rayFind
./scripts/build.sh            # builds build/RayFind.app and opens it
```

Recommended (keeps the Full Disk Access permission across rebuilds):

```bash
./scripts/build.sh --install  # builds, copies to /Applications and opens it
```

The app is built locally and ad-hoc signed — no Apple Developer account required.

## First run: Full Disk Access

macOS protects folders like `~/Library`, Mail and Safari behind **Full Disk Access**. Without it RayFind cannot see most of your files. On first launch the panel will guide you:

1. Click **Apri Impostazioni di Sistema**
2. Go to **Privacy & Security › Full Disk Access**
3. Enable **RayFind**
4. Click **Ricontrolla** in the panel

RayFind starts indexing your home folder and all mounted external volumes. You can type while the first scan is running: the panel shows the indexing progress and automatically refreshes the results as soon as the scan finishes. On later launches the existing index is reused immediately — opening RayFind never wipes it — and only missing volumes are scanned. A full rebuild is built in the background and swapped in, so the previous index remains searchable until the new one is ready.

> Tip: install to `/Applications` before granting the permission. If you rebuild the app in a different location, macOS may ask for access again.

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

- **Index external volumes** — on by default; turn off to index only your home folder
- **Excluded folder names** — comma-separated names skipped anywhere in the tree (default: `.git, node_modules, .Trash, Caches, DerivedData, .Spotlight-V100, .fseventsd, .TemporaryItems, .DocumentRevisions-V100`)
- **Always excluded** — internal app/system data cannot be searched: all of `~/Library` except iCloud Drive (`Mobile Documents`) and cloud-sync folders (`CloudStorage`), hidden files/folders (names starting with `.`), and the contents of `.app`/bundle packages (the bundle itself stays visible as a folder). This keeps WhatsApp, Chrome, Mail, caches and package-manager stores out of the results
- **Reindex everything** — needed after changing exclusions; after an app update that changes the built-in exclusion rules, RayFind rebuilds the index automatically once in the background
- **Index location** — `~/Library/Application Support/RayFind/index.sqlite3`

## How it works

```
Home folder + external volumes (/Volumes/*)
        │
        ▼
Indexer (recursive scan, batched inserts)
        │
        ▼
SQLite index  ──►  Search engine (substring + fuzzy ranking, off the main thread)
        ▲                 │
 FSEvents watcher         ▼
 (live changes;       Floating NSPanel
  rescan on mount     (SwiftUI)
  for exFAT)
```

- The **home folder** is indexed from `~`; **external local volumes** are detected via `mountedVolumeURLs` and indexed on mount. System and network volumes are skipped.
- **Exclusions**: hidden entries (anything starting with `.`) are ignored; app packages (`.app`, `.framework`, `.bundle`, `.plugin`, `.xpc`, …) are indexed only as a single folder and never entered; inside `~/Library` only `Mobile Documents` (iCloud Drive) and `CloudStorage` (Dropbox/Google Drive/OneDrive sync folders) are traversed. Everything else in Library — `Group Containers` (WhatsApp), `Containers`, `Application Support` (Chrome, Slack), caches, Mail, Messages, Safari, package-manager stores — is skipped both during scans and for FSEvents updates. Exclusions are also enforced again after every policy change via `Settings.exclusionPolicyVersion`.
- Each scan runs on several worker threads using POSIX `opendir`/`lstat` instead of `FileManager.enumerator`, and batches rows into SQLite (2.500 per transaction). A full rebuild writes into a staging SQLite file (`index.sqlite3.building`) with lookup indexes dropped during insertion (`beginBulk()`/`endBulk()`) and atomically replaces the live index at the end; searches keep using the complete previous index in the meantime. Incremental FSEvents updates and mounted-volume scans write to the live index directly, without dropping its indexes.
- **Launching** reuses the persisted index when the home volume is already populated; a full rebuild happens on first run or when choosing *Reindex everything*. Whenever indexing finishes or updates the index, the visible search is automatically refreshed, so results never stay stuck on an older query.
- **FSEvents** reports changed paths with a short debounce; the indexer rescans only the affected files/folders.
- **exFAT/FAT32** drives do not deliver reliable FSEvents, so they are rescanned from scratch each time they are mounted.
- Search never touches the filesystem: it queries SQLite by name (case-insensitive, all tokens must match) and ranks candidates in Swift in strict quality tiers: exact match → prefix → word start → substring → multi-token phrase → fuzzy subsequence. A fuzzy pass (density-limited, so loose letter soup is rejected) kicks in only when substring results are scarce and can never outrank a real match.
- The search is split in two passes. The fast pass runs on every keystroke: prefix matches come from an index range scan on `name_lower`, while substring matches are fetched with `LIMIT` and no global sort, so even a broad query like `k` returns in a few milliseconds instead of sorting every match. Rapid keystrokes coalesce — stale queued searches are skipped so results never lag behind the text. The slow fuzzy scan runs only after a short typing pause, on a separate read-only SQLite connection and queue, and its results are appended at the bottom while preserving the current selection. A generation counter discards any completion for an older query.

## Project layout

```
Package.swift
Resources/Info.plist
Resources/AppIcon.icns
scripts/build.sh
scripts/make_icon.swift    # regenerates the app icon
Sources/RayFind/
├── main.swift            # NSApplication entry point
├── AppDelegate.swift     # menu bar item, global hotkey, volume observers, wiring
├── AppState.swift        # observable UI state
├── PanelController.swift # floating panel, event monitors, QuickLook
├── PanelView.swift       # SwiftUI panel UI and search field
├── Settings.swift        # preferences & exclusions
├── SettingsView.swift    # settings window
├── Permissions.swift     # Full Disk Access check & deep link
├── Database.swift        # SQLite schema, batch inserts, queries
├── Indexer.swift         # volume discovery and scanning
├── FSEventsWatcher.swift # live filesystem events
├── GlobalHotKey.swift    # Carbon global hotkey (⌥⌘Space)
└── Search.swift          # search engine & ranking
```

## Development hooks

Handy when working on the UI without granting permissions or touching your real index:

```bash
RAYFIND_ASSUME_FDA=1 RAYFIND_SHOW_PANEL=1 RAYFIND_DATA_DIR=/tmp/rayfind-dev \
  build/RayFind.app/Contents/MacOS/RayFind
```

- `RAYFIND_ASSUME_FDA=1` — skip the Full Disk Access check
- `RAYFIND_SHOW_PANEL=1` — open the panel at launch
- `RAYFIND_DATA_DIR=...` — use a custom folder for `index.sqlite3`
- `RAYFIND_ALLOW_MULTIPLE=1` — bypass the single-instance guard

## Window behaviour

RayFind runs as a regular app with a single search window (`hidesOnDeactivate = true`) plus a menu bar icon. This combination gives the best of both worlds: the window disappears when another app takes focus, yet RayFind remains a first-class app in the Dock, `⌘Tab`, Mission Control and App Exposé, so macOS gestures can bring the search back. The window is restorable and draggable; its position is kept across openings.

## Single instance

RayFind lives in the menu bar, so only one copy may run at a time. Launching the app again (from `/Applications`, from `build/`, or by double-clicking) does not create a second icon: the new process exits immediately and asks the running instance to show its panel. This prevents the classic "installed + local build" double-icon situation.

## Limitations

- File **names only**: file contents are not indexed.
- Network volumes are not indexed.
- Excluded folder names are case-sensitive, like the macOS filesystem.
- Rebuilding to a different path may require granting Full Disk Access again.
