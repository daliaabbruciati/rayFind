# Security Policy

RayFind is a local macOS utility. It does not use the network, create accounts
or send telemetry. It stores your search index and preferences only on your Mac
(in `~/Library/Application Support/RayFind/` and `UserDefaults`).

Because the app can read file names in protected folders (with Full Disk Access)
and sees external volumes, we take privacy and security reports seriously.

## Supported versions

Only the latest commit on `main` is supported with security fixes.

## Reporting a vulnerability or privacy issue

Please **do not** open a public GitHub issue for security or privacy problems,
and never attach your `index.sqlite3`, full file listings or other personal data.

Instead, use GitHub's private vulnerability reporting:

1. Open the repository's **Security** tab.
2. Click **Report a vulnerability**.
3. Describe the issue, affected version/commit, impact and minimal steps to
   reproduce. Use placeholder file names in screenshots/logs.

If private reporting is not available, contact the maintainer privately via
GitHub ([@daliaabbruciati](https://github.com/daliaabbruciati)) to agree on a
safe channel before sharing details.

We will acknowledge reports as soon as possible, investigate and coordinate a
fix and disclosure with you.

## Scope

In scope:

- unintended indexing of internal app/system data, hidden files or app bundle
  contents;
- reading or exposing file paths outside the configured indexed roots;
- SQLite/index handling bugs that could corrupt data or execute unexpected code;
- update/CI/build scripts introducing code execution or leaking secrets.

Out of scope:

- the fact that Full Disk Access is required to read protected folders;
- warnings because local builds are ad-hoc signed and not notarized;
- physical access to an unlocked Mac or already-compromised local accounts.
