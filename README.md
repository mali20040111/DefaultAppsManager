<p align="center">
  <img src="Resources/AppIcon.png" width="112" height="112" alt="DefaultAppsManager Icon" />
</p>

<h1 align="center">DefaultAppsManager</h1>

<p align="center">
  A clean, native SwiftUI default apps manager for macOS — manage file extensions, UTIs, URL schemes, per-file overrides, batch switches, and backups with clarity and confidence.
</p>

<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-007AFF?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/SwiftUI-Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI Native" />
  <img src="https://img.shields.io/badge/License-MIT-2EA043?style=flat-square" alt="MIT License" />
</p>

---

## Why DefaultAppsManager?

macOS has no central "Default Apps" dashboard like Windows 11 Settings. Changing handlers usually means hunting down sample files in Finder, opening **Get Info (`⌘I`)**, dealing with hidden **per-file `OpenWith` overrides**, and guessing why changing `.jpg` also changed `.jpeg` (shared UTIs).

**DefaultAppsManager** puts all of macOS LaunchServices into a calm, fast, native macOS interface.

## Screenshots

| Overview & Quick Defaults | File Types & Native UTI Inspector |
| :---: | :---: |
| ![Overview](docs/images/overview.png) | ![File List and Inspector](docs/images/filelist-inspector.png) |

**Accurate Mixed States & Unknown-File Diagnostics**

![Mixed States and Unknown Extension Diagnostics](docs/images/mixed-state.png)

## Features

- **Overview & Accurate Mixed-State Display**
  - Clean grouped list of everyday defaults: Web Browser (`HTTP`/`HTTPS`), Mail (`mailto://`), Video, Code, Archives, and Markdown/Text.
  - Never misrepresents partial associations: if 6 of 9 video extensions are handled by IINA and others by QuickTime, it clearly reports **"多个应用 · IINA 负责 6/9 项"** (mixed apps). If `HTTP` and `HTTPS` use different browsers, it displays **"分别设置"** (configured separately) with an expandable split switcher.
- **110+ Built-in File Types & Native UTI Inspector (`⌥⌘I`)**
  - Categorized file extensions across Office, PDF/eBook, Markdown/Text, Config/Script, Code, Video, Audio, Archives, Images/Design, plus custom extensions.
  - Native right-hand Inspector reveals the resolved **UTI**, **MIME type**, dynamic UTI (`dyn.*`) warnings, **Conforms To** supertype hierarchy, **shared-UTI sibling extensions**, and one-click candidate switching.
  - Inline technical metadata (UTI & candidate counts) stays cleanly tucked away by default and can be toggled in **Settings (`⌘,`)**.
- **By-App Management**
  - Automatically scans `/Applications`, `/System/Applications`, `Utilities`, `Setapp`, and `~/Applications`.
  - Inspect every extension an app currently owns vs. declares support for, and claim supported types in a single reviewed batch.
- **Drag-and-Drop & Per-File Override Diagnostics (`⌘O`)**
  - Drop any file (or choose via `⌘O`) to inspect its global default handler, system UTI, and macOS extended attribute (`com.apple.LaunchServices.OpenWith`) per-file override — with one-click override removal.
  - Drop an `.app` bundle to open its management pane. If it owns or supports none of the listed file types, the app displays a message.
- **URL Schemes Management**
  - Manage `https`, `http`, `mailto`, `feed`, `webcal`, `ssh`, `sftp`, `ftp`, `smb`, `vnc`, `git`, `tel`, `magnet`, and add any custom URL scheme (e.g. `vscode://`, `obsidian://`).
- **Batch Impact Preview & Shared-UTI Deduplication**
  - Every batch action opens an **Impact Preview Sheet** showing requested extensions, current → target apps, support coverage (e.g. `6/10`), and **collateral extensions** affected via shared UTIs.
  - Unsupported extensions are unchecked by default, and writes are deduplicated to **at most once per unique UTI**.
- **Conflict-Aware Backup & Restore (JSON)**
  - Export and restore both file associations and URL schemes (backward-compatible with legacy JSON backups).
  - Detects **shared-UTI conflicts** before applying, lets you pick a winner or skip each conflict group, distinguishes unavailable items from matched items, and shows verifiable per-item outcomes after restore.
  - The restore preview groups extensions by UTI and shows known aliases, including those outside the backup. Changes to a type or its default app can invalidate a pending operation.
  - Equivalent scheme keys are merged. Conflicting targets for the same key are flagged for correction. Custom entries are added only after verification.
- **Verified Read-Back & Safe Undo**
  - Every single, batch, restore, and undo change performs read-back verification against LaunchServices.
  - Session history includes verified changes with a known previous app, including restores. Undo checks the original type and current app to protect later changes. Cancelled, failed, or unverified attempts keep their history entries.
- **Native macOS Settings (`⌘,`)**
  - Configure startup page (Overview / All File Types / Last Visited), inline technical details in list rows, and whether inspecting unknown extensions auto-adds them to your managed list.

## Installation

### Download from GitHub Releases (Recommended)

1. Open the [**Releases**](https://github.com/mali20040111/DefaultAppsManager/releases) page.
2. Download `DefaultAppsManager-2.1.1-macOS-arm64.dmg` (or `.zip`).
3. Open the `.dmg` and drag **DefaultAppsManager.app** into **Applications**.

> **Note on unsigned / ad-hoc builds:** Since this open-source build is ad-hoc signed rather than Apple-notarized, macOS Gatekeeper may show a warning on first launch. You can allow it in **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/DefaultAppsManager.app
> ```

## Building, Testing & Installing from Source

Requires **macOS 14.0+** and **Xcode / Swift 6+**.

Build and install are strictly separated — the default build script only produces a signed runnable app in `dist/DefaultAppsManager.app` and never touches `/Applications`:

```bash
# 1. Run SwiftPM unit tests (uses mocked LaunchServices backend; never modifies real system defaults)
swift test

# 2. Build a signed, runnable Release bundle in dist/DefaultAppsManager.app
./scripts/build_app.sh

# 3. Explicitly install to /Applications (pre-validates bundle and auto-rolls back on failure)
./scripts/install_app.sh

# 4. Package release artifacts (.dmg, .zip, SHA256SUMS.txt) into dist/
./scripts/package_release.sh
```

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘F` | Focus contextual search |
| `⌘N` | Add custom extension (or URL scheme on URL Schemes view) |
| `⌘O` | Pick a file or `.app` to inspect |
| `⌘R` | Refresh system LaunchServices associations |
| `⌥⌘I` | Toggle right-hand Inspector |
| `⌘,` | Open Settings |
| `⇧⌘E` | Export JSON backup |

## License

Released under the [MIT License](LICENSE).
