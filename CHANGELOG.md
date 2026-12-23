# Changelog

All notable changes to RayFind are documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.1.1] - 2026-12-23

### Changed

- Translated the app interface, menus and UI documentation references to English
- The search panel now opens automatically when RayFind launches

## [0.1.0] - 2026-12-22

First public release. Universal macOS app (Apple Silicon + Intel), macOS 14+.

### Added

- Spotlight-style floating panel with global shortcut `⌥⌘Space`, draggable window and remembered position
- Indexes only `~/Downloads`, `~/Documents`, `~/Desktop`, the Applications folders (`/Applications`, `/System/Applications`, `~/Applications`) and mounted external volumes (USB sticks, SD cards, external disks)
- Applications indexed as single entries so apps can be found and launched, without reading bundle internals
- Own SQLite index with fast parallel POSIX scanning, persistent index reuse on launch and background shadow rebuilds with atomic swap
- Live updates with FSEvents and automatic indexing/removal of external volumes on mount/unmount
- Instant tiered search ranking: exact → prefix → word start → substring → multi-token → fuzzy fallback (fuzzy never outranks real matches)
- Keystroke coalescing and background fuzzy pass on a dedicated read-only SQLite connection
- Keyboard navigation with instant centered scrolling, Quick Look preview (`⌘Y`), open (`⏎`) and reveal in Finder (`⌘⏎`)
- Exclusions for hidden files/folders, internal app/system data and bundle contents, with configurable excluded folder names
- Full Disk Access onboarding, settings window, menu bar item and single-instance guard
- Native Swift/SwiftUI/AppKit app with no third-party dependencies and custom app icon

[0.1.1]: https://github.com/daliaabbruciati/rayFind/releases/tag/v0.1.1
[0.1.0]: https://github.com/daliaabbruciati/rayFind/releases/tag/v0.1.0
