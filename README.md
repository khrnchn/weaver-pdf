# Weaver PDF

Weaver is a native, offline PDF editor for Apple Silicon Macs. Search a document, rearrange its pages, combine files, add notes and export a new PDF. Your originals stay untouched.

**Requires macOS 15 or later and Xcode Command Line Tools.** The first build downloads a pinned toolchain. Once built, Weaver works without a network connection.

## Build and run

Clone the repository and run the tests in a logged-in Mac desktop session.

```sh
git clone https://github.com/khrnchn/weaver-pdf.git
cd weaver-pdf
./bootstrap.sh
make test
make run
```

The bootstrap script verifies the Blood 0.0.21 archive against its SHA-256 checksum and installs it under `.tools/`. Run it once per checkout. The build writes `.build/Weaver.app`. Run `make dmg` to test and package a disk image at `.build/Weaver.dmg`. Local builds use ad hoc signing and have no Developer ID signature or notarization.

## Work with a PDF

Drop one file on the welcome screen or press ⌘O. Use File → Create PDF from Images to start with JPEG, PNG, HEIC or TIFF files. You can change page order before exporting.

| Action | Keyboard |
| --- | --- |
| Toggle thumbnails | ⌥⌘1 |
| Previous or next page | ← or → in the document, or ⌘[ or ⌘] |
| First or last page | Home or End, or ⌥⌘[ or ⌥⌘] |
| Go to a page | ⌘L, type a number, Return |
| Find text | ⌘F, then ⌘G or ⇧⌘G, Esc to close |
| Zoom out, zoom in, auto-fit | ⌘−, ⌘=, ⌘0 |
| Rotate clockwise | ⌘R |
| Move earlier or later | ⇧⌘[ or ⇧⌘] |
| Remove current page | ⌘Delete |
| Undo or redo | ⌘Z or ⇧⌘Z |
| Append PDFs | ⇧⌘O |
| Extract selected pages | ⇧⌘E |
| Highlight selected text | ⇧⌘H |
| Add a note | ⇧⌘N |
| Export a copy | ⌘S |

Shift-click a range or ⌘-click individual thumbnails to extract them together in document order. With the rail hidden, extraction uses the current page. Move, rotate and remove act on the current page. The ellipsis menu keeps actions available in narrow windows.

Use Markup → Draw Signature for an ink annotation. Click the page to place a note or signature, press Return to center it, or Esc to cancel. Ink signatures have no cryptographic signing function.

Use File → Export Compressed Copy for lossy screen optimization. The save panel reports sizes. Weaver declines a compressed copy that would be larger or unchanged. Extraction and compression leave the working document's unsaved state intact.

## Local automation

Use explicit new output paths. Page numbers start at 1. Extraction follows document order. Rotate turns the requested pages clockwise by 90 degrees.

```sh
weaver=.build/Weaver.app/Contents/MacOS/Weaver
"$weaver" --cli combine --output combined.pdf a.pdf b.pdf
"$weaver" --cli extract --output subset.pdf --pages 1,3 combined.pdf
"$weaver" --cli rotate --output rotated.pdf --pages 1 subset.pdf
"$weaver" --cli compress --output small.pdf combined.pdf
"$weaver" --cli images --output photos.pdf a.jpg b.png
```

`"$weaver" --mcp /absolute/path/to/folder` runs an opt-in stdio server with a single tool, `weaver_pdf`. Use a dedicated folder containing only files you want the client to access. Pass plain filenames. Subdirectories, symlinks and existing output files are refused. No server is registered or started by the GUI.

```json
{"operation":"extract","inputs":["combined.pdf"],"output":"subset.pdf","pages":[1,3]}
```

## Limits and verification

Work on copies of simple documents. Rebuilding pages can lose document metadata, outlines, forms, signatures and edits made directly in PDFKit controls. Locked files are unsupported. Search requires selectable text. Rendering, image conversion and compression can block the UI on large inputs.

`make test` checks Blood, generated PDF round trips, source preservation, export safety, utilities, automation, AppKit layout, key events and markup. Use `WEAVER_CAPTURE=1 make test` to write local light and dark captures and a generated markup sample under `.build`.

## How it works

[Blood](https://github.com/anomalyco/blood) manages page identities, order, rotation and extraction in a static library. The Swift app uses AppKit for controls, PDFKit for rendering and annotations, and Quartz for image optimization. The app, CLI and stdio server share the page plan and export checks.

## Contributing and license

See [Contributing](CONTRIBUTING.md) for development, testing and commit conventions. Weaver's original code and artwork are available under the [MIT license](LICENSE).

Blood is copyright © 2026 Anomaly and distributed under MIT. Its license and third-party notices are copied into the built app. The compiler and Apple system frameworks are separate dependencies. The original page-stack logo takes its color inspiration from Valve’s Dota 2 hero Weaver. No Valve artwork is included. This project is independent of Valve.
