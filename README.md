# Clipboard for macOS

Fast, native, privacy-first clipboard manager for macOS. Clipboard keeps a searchable local history of text, links, images, PDFs, and files, with quick paste via `⌘⇧V`.

## Features

- Menu bar app that captures clipboard changes as you work.
- Persistent history for text, URLs, images, PDFs, file references, and other available pasteboard data.
- Quick Paste panel with keyboard navigation and optional automatic pasting into the previous app.
- Search, type filters, pinning, previews, and one-click copy, reveal, or open actions.
- Privacy controls to pause capture and exclude password managers or other sensitive apps.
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
2. Press `⌘⇧V` to open Quick Paste.
3. Select an item with the arrow keys and press `Return` to paste it.
4. Open **Settings** to control capture, automatic pasting, app exclusions, appearance, launch at login, and storage limits.

## Development

```bash
make test       # Run the test suite
make icon       # Compile the macOS app icon
make app        # Build output/Clipboard.app
make run        # Build and launch the Xcode variant
make xcode      # Open the Xcode project
```

`make app` creates a signed local bundle in `output/Clipboard.app`. Build products are ignored by Git.

## Architecture

- **SwiftUI + AppKit** for the menu bar, popover, settings, history, and Quick Paste UI.
- **NSPasteboard** monitoring for clipboard capture.
- **Application Support** storage for the on-device history and previews.
- **Asset Catalog Compiler** (`actool`) for native macOS `.icns` generation.

## Contributing

Issues and pull requests are welcome. Please include tests for behavior changes and keep user-facing copy in English.

## License

This project is licensed under the [GNU General Public License v3.0 or later](LICENSE) (`GPL-3.0-or-later`). If you distribute a modified version, you must provide its corresponding source code under the same license.
