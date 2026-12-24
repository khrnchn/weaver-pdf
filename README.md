<p align="center">
  <img src="docs/logo.png" width="128" height="128" alt="Weaver PDF logo, a teal insect mask with amber eyes and crimson antennae">
</p>

<h1 align="center">Weaver PDF</h1>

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
| Zoom out or in | ⌘− or ⌘+, or pinch, or ⌘-scroll |
| Actual size, fit page, fit width | ⌘1, ⌘0, ⌘2 |
| Rotate selected pages | ⌘R |
| Move selected pages earlier or later | ⇧⌘[ or ⇧⌘] |
| Remove selected pages | ⌘Delete |
| Undo or redo | ⌘Z or ⇧⌘Z |
| Append PDFs | ⇧⌘O |
| Extract selected pages | ⇧⌘E |
| Edit existing text | ⌥⌘T |
| Add a text box | ⇧⌘T |
| Highlight or underline | ⇧⌘H or ⇧⌘U |
| Add a note | ⇧⌘N |
| Draw | ⇧⌘D |
| Move the picked item | Arrow keys, with Shift for larger steps |
| Export a copy | ⌘S |
| Print | ⌘P |

Drag thumbnails to reorder pages. Shift-click a range or ⌘-click individual thumbnails to move or extract them together in document order. File → Split Before Selected Pages starts a new numbered file at each selected page. With the rail hidden, these commands use the current page. Move, Rotate and Remove act on the same selection, and each undoes in one step. Press Delete in the rail to remove the selected pages. Tools that do not fit in a narrow window move into More.

Use **Select** to interact with PDF form fields. Click outside the field to finish typing. Weaver captures native field values before rebuilding pages, closing, printing or exporting. Text and checkbox values are covered by generated round-trip tests. Check the resulting PDF before submitting a form, especially if it uses calculations or scripts. For a flat form, place a **Text Box** over a blank line.

Tools live in three tabs. Home has the common ones, Comment has markup and Pages has page actions. Zoom and page controls are in the bar at the bottom.

With Select, click a note, text box, drawing, rectangle, signature or highlight to pick it. Drag to move it, drag a corner to resize it, double-click to edit its text and press Delete to remove it. Highlights stay on their text. A bar near the bottom of the page sets color, size and font. Double-click a reopened text box or note to edit it. Weaver replaces a changed annotation with an editable copy, so complex formatting can change. Undo restores the original.

Edit Text covers a line with a matching background and lets you retype it. **The original text stays in the file and can still be searched or copied, so do not use it to hide private information.** Some embedded fonts are not recognized. Use the font menu to pick a closer match.

Choose **Signature**, draw in the box and optionally check **Save to this Mac’s Keychain** before clicking **Place Signature**. Move the pointer to preview your ink, click to place it or press Escape to cancel. Saving is separate from placement. Next time, the saved drawing appears automatically. Use **Clear** to draw again, check **Replace saved signature** to update it, or choose **Forget Saved Signature** to remove it. This keeps one reusable drawing. Ink signatures have no cryptographic signing function.

Use File → Export Compressed Copy for lossy screen optimization. The save panel reports sizes. Weaver declines a compressed copy that would be larger or unchanged. Extraction, splitting and compression leave the working document's unsaved state intact.

## Local automation

Use explicit new output paths. Page numbers start at 1. Extraction follows document order. Rotate turns the requested pages clockwise by 90 degrees. Split starts a new file at each listed page, so the example writes `part-1.pdf` and `part-2.pdf`.

```sh
weaver=.build/Weaver.app/Contents/MacOS/Weaver
"$weaver" --cli combine --output combined.pdf a.pdf b.pdf
"$weaver" --cli extract --output subset.pdf --pages 1,3 combined.pdf
"$weaver" --cli split --output part.pdf --pages 2 combined.pdf
"$weaver" --cli rotate --output rotated.pdf --pages 1 subset.pdf
"$weaver" --cli compress --output small.pdf combined.pdf
"$weaver" --cli images --output photos.pdf a.jpg b.png
```

`"$weaver" --mcp /absolute/path/to/folder` runs an opt-in stdio server with a single tool, `weaver_pdf`. Use a dedicated folder containing only files you want the client to access. Pass plain filenames. Subdirectories, symlinks and existing output files are refused. No server is registered or started by the GUI.

```json
{"operation":"extract","inputs":["combined.pdf"],"output":"subset.pdf","pages":[1,3]}
```

## Limits and verification

Work on copies of simple documents. Rebuilding pages can lose document metadata, outlines, advanced form behavior and digital signatures. Locked files are unsupported. Search requires selectable text. Rendering, image conversion and compression can block the UI on large inputs.

`make test` checks Blood, generated PDF round trips, source preservation, export safety, utilities, automation, AppKit layout, key events and markup. Use `WEAVER_CAPTURE=1 make test` to write local light and dark captures and a generated markup sample under `.build`.

## How it works

[Blood](https://github.com/anomalyco/blood) manages page identities, order, rotation and extraction in a static library. The Swift app uses AppKit for controls, PDFKit for rendering and annotations, and Quartz for image optimization. The app, CLI and stdio server share the page plan and export checks.

## Contributing and license

See [Contributing](CONTRIBUTING.md) for development, testing and commit conventions. Weaver's original code and artwork are available under the [MIT license](LICENSE).

Blood is copyright © 2026 Anomaly and distributed under MIT. Its license and third-party notices are copied into the built app. The compiler and Apple system frameworks are separate dependencies. The original insect-mask logo and the app’s teal, midnight and crimson palette are inspired by Valve’s Dota 2 hero Weaver. No Valve artwork is included. This project is independent of Valve.
