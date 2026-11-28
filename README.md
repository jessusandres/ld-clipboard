# Clipboard for macOS

Fast, native, privacy-first clipboard manager for macOS. Clipboard keeps a searchable local history of text, links, images, PDFs, and files, with configurable Quick Paste.

## Features

- Menu bar app that captures clipboard changes as you work.
- Persistent history for text, URLs, images, PDFs, file references, and other available pasteboard data.
- Quick Paste panel with keyboard navigation and optional automatic pasting into the previous app.
- Full-content search across the saved text in plain text, RTF, and HTML clipboard items, plus type filters and pinned items.
- Paste rich clipboard items normally or use **Paste as Plain Text** with `Shift+Return`.
- Give pinned items custom names while keeping their original clipboard content unchanged.
- Configure the global Quick Paste shortcut. It defaults to `⌘⇧V`.
- Privacy controls to pause capture temporarily or exclude password managers and other sensitive apps by selecting an app or entering its bundle ID.
- Undo an individual deletion for 8 seconds with **Undo** or `⌘Z` in either history window.
- Local storage at `~/Library/Application Support/LDClipboard/`.
- Configurable retention limits; each representation is limited to 16 MiB and each history item to 25 MiB.

## Requirements

- macOS 13 or later
- Xcode Command Line Tools or Xcode

## Install

Build and install for the current user:

```bash
make install-local
open ~/Applications/Clipboard.app
```

To install the app in `/Applications`:

```bash
make install
```

The app is signed locally. Automatic pasting requires granting the Accessibility permission in System Settings.

## Use

1. Click the Clipboard icon in the menu bar to browse recent items.
2. Press `⌘⇧V` to open Quick Paste, or change the shortcut in **Settings → General**.
3. Select an item with the arrow keys and press `Return` to paste it.
4. Press `Shift+Return` to paste saved text without formatting, or pin items from their context menu and filter to **Pinned**.
5. Use **Undo** for up to 8 seconds after removing one history item. Open the menu bar popover to pause capture for 5 minutes, 15 minutes, or 1 hour. Open **Settings** to control capture, automatic pasting, app exclusions, appearance, launch at login, and storage limits.

Search reads the text representations stored with each clipboard item. It does not recover content that exceeded the capture limits or search inside PDFs and files. The text cache is in memory only and is limited to 32 MiB.

## Development

```bash
make test       # Run the test suite
make icon       # Compile the macOS app icon with actool
make app        # Build output/Clipboard.app
make run        # Build and launch the Xcode variant
make xcode      # Open the Xcode project
```

`make app` creates a signed local bundle in `output/Clipboard.app`. Build products are ignored by Git.

## Architecture

`ClipboardAppModel` coordinates capture, settings, windows, and paste actions. SwiftUI and AppKit present the menu bar popover, history, Quick Paste, and settings on the main actor.

```mermaid
flowchart TD
    PB["NSPasteboard"] --> MON["ClipboardMonitor + ClipboardCapture.read<br/>Main actor: bounded snapshots"]
    MODEL["ClipboardAppModel<br/>Settings, pause and app exclusions"] --> MON
    MON --> STORE["HistoryStore<br/>Observable main-actor facade"]
    STORE --> WORKER["HistoryStorageExecutor / HistoryStorage<br/>Serial storage queue"]
    WORKER <--> DISK["Application Support / LDClipboard<br/>Catalog, payloads and thumbnails"]
    STORE --> UI["SwiftUI + AppKit<br/>History and Quick Paste"]
    UI --> SEARCH["ClipboardSearchController<br/>Debounce and cancellation"]
    SEARCH --> TEXT["ClipboardTextService actor<br/>Full-text search and bounded cache"]
    DISK --> TEXT
    UI --> MODEL
    MODEL --> PASTE["ClipboardPasteboardService<br/>Original or plain text"]
    WORKER -->|Saved representations| PASTE
    TEXT -->|Extracted text| MODEL
    PASTE --> PB
    PASTE -->|Optional automatic paste| DEST["Previous app"]
```

The storage queue prepares captures, writes history, generates thumbnails, and reads saved representations for pasting. Search and plain-text paste share `ClipboardTextService`. Image previews use a separate bounded `ThumbnailCache`. The monitor skips the app's own pasteboard writes to avoid recapturing them.

## Performance and distribution

Capture retains at most 32 MiB and 64 items per event, with a queue limited to 64 MiB and eight events including processing in progress. The menu shows omissions and storage backpressure. The read budget includes rejected formats to limit their accumulation in AppKit. The clipboard provider may still need additional transient memory when delivering a representation.

Pinned items may exceed retention limits. The storage size limit counts payloads. Thumbnails and the catalog use additional disk space.

- `make dist` creates the signed `output/Clipboard.zip`, with packaging intermediates in `.swift-build/packaging`.
- Distribution strips local symbols and keeps the matching dSYM in `output/symbols/Clipboard.dSYM`, outside the ZIP. Preserve it with each release for crash diagnostics. Use `make dist STRIP_LOCAL_SYMBOLS=NO` to package without stripping.
- `Scripts/benchmark.sh` runs synthetic Release benchmarks and records the environment, hashes, and results in `.swift-build/performance`.
- [Runtime validation and symbols](docs/performance/validacion-runtime-y-simbolos.md) records the latest measurements and reproduction commands. [Initial implementation results](docs/performance/implementacion-2026-10-19.md) preserves the earlier comparisons.
- [Search performance](docs/search-performance.md) describes the search datasets and timings.

In the saved capture reports, `LD_FIXTURE_PRODUCER` is recorded as `.swift-build/fixture-producer` relative to the repository root, replacing the original machine-specific absolute path. Run reproduction commands from that root.

The completed [daily-use feature plan](docs/plan-mejoras-prioritarias.md) and [medium-priority feature plan](docs/plan-mejoras-prioridad-media.md) remain as historical design references.

## Contributing

Issues and pull requests are welcome. Please include tests for behavior changes and keep user-facing copy in English.

## License

This project is licensed under the [GNU General Public License v3.0 or later](LICENSE) (`GPL-3.0-or-later`). If you distribute a modified version, you must provide its corresponding source code under the same license.
