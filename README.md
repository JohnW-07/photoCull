# photoCull

A tiny, keyboard-driven macOS app for culling photos straight off an SD card.
Plug in the card, pick it, flip through shots one at a time, press **X** on the bad ones,
review, and delete them from the card. No catalog, no import, no Adobe install.

![Swift 6](https://img.shields.io/badge/Swift-6-orange) ![macOS 15+](https://img.shields.io/badge/macOS-15%2B-blue) ![License: MIT](https://img.shields.io/badge/License-MIT-green)

## Features

- **Instant flips.** A sliding cache keeps the photos around the current one decoded, so ←/→ lands in about 1 ms (p50, measured on a 640-photo card).
- **Lazy loading.** Never loads the whole card. The cache window grows when you outrun it and is capped by a memory budget.
- **Bursts.** Shots less than 1 s apart are grouped. **C** opens a side-by-side compare, and **K** keeps only the selected frame.
- **Safe deletes.** Rejects are only marked until you review them and confirm. JPEG+HEIF pairs with the same name are handled as one shot.
- **Resumable sessions.** Rejects and position are saved after every change and restored the next time you open the same card.
- **Info and stats.** EXIF overlay (shutter, aperture, ISO, focal length) and a live stats column (progress, MB to free, cache hit rate).
- **Recolor library.** Learn a color look from any reference image, assign it to photos on your SSD by dragging a selection onto it, and render recolored JPEG copies into a `<folder>-photoCullEdit` sibling. Originals are never touched.
- **Library on a PC.** The library can browse a photo drive on another computer over ssh: a small Python helper (sent at each connect, nothing installed) makes tiles and screen-size previews there, and renders are written back beside each dated folder. Needs Python 3 with Pillow on that computer (Settings › Library).
- **Send to PC.** Keepers and videos go to `<folder>\<card folder>\<year>\<date>` on an always-on PC over parallel `sftp` streams while you cull, so they're already there when you finish. Confirmed deletes remove them from the PC too (Settings › PC).
- **Palette looks.** Clone a 5-color palette from any image (click, drop or ⌘V paste), pick one of 36 built-in palettes, or edit the hex swatches; photos are repainted into it without changing their content. Star favorites to keep them on top.
- **Send to Photos or a device.** Select photos in the library and **Send ▾** them as they look (with their look applied) into the Photos app on this Mac, or to any device on your tailnet with Taildrop, e.g. an iPhone (they land in Files › Tailscale). Needs the Tailscale app for Taildrop.
- **Home screen.** A short boot check (looks, cards, PC link), then choose **C** Cull or **R** Recolor.
- **No dependencies.** Pure SwiftPM, built on SwiftUI, AppKit, and ImageIO.

Supported files: `.jpg .jpeg .heic .heif .hif` under the card's `DCIM/` folder. RAW files are not supported yet.

## Requirements

| | |
|---|---|
| OS | macOS 15 Sequoia or later (Apple silicon or Intel) |
| Toolchain | Swift 6 — Xcode 16+ **or** the Command Line Tools (`xcode-select --install`) |
| Third-party packages | None |

## Quickstart

```bash
git clone https://github.com/JohnW-07/photoCull.git
cd photoCull
./scripts/bundle.sh            # release build → build/PhotoCull.app (ad-hoc signed)
open build/PhotoCull.app
```

1. Insert an SD card. Any mounted volume with a `DCIM/` folder shows up in the picker.
2. Pick the card. The first photo appears within about a second.
3. Use **←/→** to flip and **X** to reject.
4. Press **R** to review the rejects, then click **Delete** and confirm.

To skip the picker and open a specific volume, run
`open build/PhotoCull.app --args --card /Volumes/MYCARD`.

## Keys

| Key | Viewer | Zoom | Compare | Review |
|---|---|---|---|---|
| ← / → | prev / next | prev / next | prev / next | |
| X | toggle reject | toggle reject | toggle reject | |
| Z | undo | undo | undo | undo |
| Space | 1:1 zoom | exit zoom | | |
| I | info overlay | info overlay | | |
| S | stats column | | | |
| C | compare burst | | close | |
| V | | | keep only selection | |
| R | review rejects | | | close |
| Esc | | close | close | close |
| ⌘, | Settings (cache size, burst calibration, library folder) | | | |

**Home**: **C** Cull, **R** Recolor; Esc from the picker or viewer returns home.

**Library** (`L` from the card picker or viewer): click, ⌘-click, ⇧-click or drag a marquee to select; drag the selection onto a look in the sidebar, or click a look to assign it. **Send ▾** sends the selection to Photos or a Tailscale device. Space opens the large view, where ←/→ move and holding `\` shows the original. Esc goes back.

A hint bar at the bottom of every screen shows the keys you can use there.

## Development

```bash
swift build                    # debug build
./scripts/test.sh              # 221 unit tests (swift-testing); on Xcode a plain `swift test` also works
build/PhotoCull.app/Contents/MacOS/PhotoCull --bench /Volumes/MYCARD/DCIM --flips 500   # flip/cache benchmark (read-only)
```

### Layout

```
Sources/
  PhotoCullCore/   UI-free, unit-tested logic: card scan, metadata, burst grouping,
                   preview cache + adaptive window, cull state, session store, deleter
  PhotoCull/       SwiftUI/AppKit app: picker, viewer, zoom, compare, review, settings
Tests/PhotoCullCoreTests/
scripts/           bundle.sh (release .app) · test.sh (tests on a Command Line Tools toolchain)
```

### Data

Sessions are stored in `~/Library/Application Support/photoCull/`, keyed by volume UUID, with
`looks.json` and `library-edits.json` for the library.
The app writes to the card only when you confirm a delete.

## License

[MIT](LICENSE)
