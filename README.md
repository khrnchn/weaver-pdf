<p align="center">
  <img src="docs/logo.png" width="128" height="128" alt="Weaver PDF logo, a teal insect mask with amber eyes and crimson antennae">
</p>

<h1 align="center">Weaver PDF</h1>

Weaver is a native, offline PDF editor for Apple Silicon Macs. Fill and sign forms, edit text, add images, redact, rearrange pages and export a new PDF or a Word document. Your originals stay untouched.

## Download

**[Download Weaver for Mac](https://github.com/khrnchn/weaver-pdf/releases/latest/download/Weaver.dmg)**. It needs an Apple Silicon Mac with macOS 15 or later, and works without a network connection.

1. Open `Weaver.dmg` and drag Weaver to Applications.
2. Open Weaver. macOS blocks it the first time, because this beta is not notarized by Apple. Click **Done**.
3. Go to System Settings → Privacy & Security, scroll down and click **Open Anyway** next to Weaver.

You only do this once per version. This is a beta, so check each exported PDF before you send it. Please [report problems](https://github.com/khrnchn/weaver-pdf/issues) without attaching personal documents.

## Work with a PDF

Drop a file on the window or press ⌘O. Each PDF opens in its own tab, and File → Open Recent lists earlier ones. Use File → Create PDF from Images to start with JPEG, PNG, HEIC or TIFF files. Every page of a TIFF is included, and large photos are sized to fit A4 or Letter without losing pixels. You can change page order before exporting.

If a PDF needs a password, Weaver asks for it and does not store it. Tick **Require a password to open** when you export to lock a copy. Weaver keeps no recovery copy of these files, since it would be readable without the password.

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
| Replace page text | ⌥⌘T |
| Add a text box | ⇧⌘T |
| Highlight or underline | ⇧⌘H or ⇧⌘U |
| Add a note | ⇧⌘N |
| Draw | ⇧⌘D |
| Redact | ⇧⌘R |
| Copy, cut or paste a signature, image, text box or drawing | ⌘C, ⌘X or ⌘V |
| Duplicate the picked item | ⌘D, or drag with Option |
| Move the picked item | Arrow keys, with Shift for larger steps |
| Export a copy | ⌘S |
| Print | ⌘P |

Drag thumbnails to reorder pages. Shift-click a range or ⌘-click individual thumbnails to move or extract them together in document order. File → Split Before Selected Pages starts a new numbered file at each selected page. With the rail hidden, these commands use the current page. Move, Rotate and Remove act on the same selection, and each undoes in one step. Press Delete in the rail to remove the selected pages. Tools that do not fit in a narrow window move into More.

Use **Select** to fill PDF form fields. Click a field, or press Tab and Shift-Tab to move through text, checkboxes, radio buttons and dropdowns in the order the file lists them. Space checks a box or picks a button, and opens a dropdown. When a field is full, Weaver says so and stops adding letters. Required fields that are still empty have a red outline, and the export panel lists them. Fields that share a name fill in together.

Values survive export, printing, page edits, extraction and splitting. Weaver also corrects how PDFKit saves checkboxes and radio buttons, so other apps show the same choices. It does not run calculations or scripts, so check the resulting PDF before submitting a form that relies on them.

For a flat form with no real fields, use **Text Box** and click on a line, a row of underscores, a table cell or a row of character boxes. Text sits on the line, and characters spread one to a box. **Check**, **Cross** and **Date** snap to boxes and lines the same way, and Check and Cross preview under the pointer. Snapping reads the lines a page draws, so scans and turned pages get plain placement.

Tools live in three tabs. Home has the common ones, Comment has markup and Pages has page actions. Zoom and page controls are in the bar at the bottom.

With Select, click a note, text box, drawing, rectangle, signature or highlight to pick it. Drag to move it, drag a corner to resize it, double-click to edit its text and press Delete to remove it. Highlights stay on their text. A bar near the bottom of the page sets color, size and font. Double-click a reopened text box or note to edit it. Weaver replaces a changed annotation with an editable copy, so complex formatting can change. Undo restores the original.

**Edit Text** replaces the page's own text. Click a line, type and press Return. The new text can be searched and copied, the old text is gone from that line, and words after your change close up or move along. Letters missing from the embedded font are drawn in the closest installed one. Use the bar near the bottom to change size, color or font.

Edits stay on one line and do not reflow a paragraph. Some lines cannot be replaced: text inside images or scans, text in reusable graphics, right-to-left text, fonts without a Unicode map, and new text that would leave the page or run into its neighbor. Weaver then **covers** the line with a text box and says so. A cover leaves the original text in the file.

Neither one is redaction. To remove private information, use **Redact**.

**Redact** on the Pages tab blacks out what you drag over. Search for a word and choose Markup → Redact All Matches to mark every match at once. The marks are removed for good when you export: each marked page becomes a 300 dpi picture with nothing under the black boxes, and its other words are read back so they stay searchable. If the hidden words still appear on another page, in the bookmarks or in the title, Weaver says where. It cannot find them inside images or attachments, so check the exported copy before you share it.

**Copy an IC** on the start screen and in the File menu makes a photocopy from phone photos. Choose a photo of the front, and of the back if you need it. Weaver finds the card, straightens it, and puts both sides on one A4 page at their real size, already cross-marked with the purpose you type. Drag a corner if the card was not found exactly. The photos never leave your Mac.

**Palang** on the Comment tab cross-marks a copy of an IC or another document, to show the one purpose it was given for. Type what the copy is for, such as "Untuk Kegunaan PDRM Sahaja", with today's date if you like. Then drag over the card, or click its middle. Weaver draws two parallel lines across it with the words between them, and long wording shrinks or moves to two rows. You can move, resize, recolor and copy it like other marks, and double-click it to change the words. When you export, it becomes part of the page, so a PDF reader cannot pick it and delete it. A photo, shape or text box it crosses goes into the page with it, so nothing can be lifted off to show a clean copy. Text and links on the page stay as they were. Form fields stay fillable, so they show on top of the mark. Someone with a PDF editor could still take it apart.

**Image** adds a picture to the page. You can also paste one or drop it on the page. It keeps its full resolution.

On the Pages tab, **Blank Page** adds a page after the current one, and **Numbers** puts a page number at the foot of every page. Use Numbers again after you move pages and it replaces the old ones.

If Weaver closes before you export, it offers your changes back the next time it opens. While you have unexported changes, it saves a copy about every ten seconds in `~/Library/Application Support/Weaver PDF/Recovery`. Only your account can read it, it is left out of Time Machine, and it is deleted once you export, discard or undo the changes. The copy is not encrypted by Weaver. Recovered work starts with a fresh undo history.

Choose **Read Scans** on the Pages tab to make scanned pages searchable. Apple Vision reads them on this Mac and Weaver adds the words as invisible text over the picture. Sideways pages work, pages that already have text are left alone, and one undo removes it all. It reads Western European letters only and makes mistakes, so check names and numbers against the page. macOS may add its own text to scans you have viewed.

Exported marks do not carry your account name. Names on annotations already in a file stay.

Choose **Signature** to draw your signature, type it in one of five script styles, or use a photo of one on paper. Weaver cuts the ink out of the photo, so no paper shows on the page. A plain sheet in even light works best, and printed lines close to the signature can stay. Move the pointer to preview it, click to place it or press Escape to cancel.

Tick **Save on this Mac to use again** to keep it in your Keychain. You can save up to six, and pick or remove them from the Signature button.

Copy a placed signature with ⌘C and paste it on any page with ⌘V. It lands in the same place, upright on turned pages. To initial every page, right-click the ink and choose **Add to All Pages**. One undo removes them all. A copied signature stays on this Mac and is marked so clipboard managers can skip it. Other apps paste it as a picture with a clear background. Text copied from another app pastes as a text box.

These are pictures of a signature. Weaver does not sign with a digital certificate.

Choose **Compress** for a smaller copy. Pick Balanced, or a limit such as Under 5 MB, or type your own such as 3 MB or 500 KB. With a limit, Weaver keeps the best of four image qualities that fits, and tells you the smallest readable size if none does. The save panel shows the sizes and a close view of the page before and after, so you can check small print first. You can cancel while it works. Weaver declines a compressed copy that would be larger or unchanged. Extraction, splitting and compression leave the working document's unsaved state intact.

Choose **Word** to export a `.docx` copy you can edit. Paragraphs, columns, tables, lists, tick boxes, blanks to write on and footers become the real thing in Word, and each PDF page starts a new page. Drawings, sideways text and words in a font that does not say what its letters are become pictures. The layout is rebuilt from what the page looks like, so check it against the PDF. Fonts you do not have are replaced, form fields become plain text, and links lose their address.

A scanned page is read with Apple Vision on this Mac and rebuilt as text, tables, tick boxes and logos. Crooked and sideways scans work, and so do labels in Chinese. Letters can be wrong, so check names and numbers. Italics and gray shading are lost, handwriting may be misread, and photos stay pictures. So do pages in other scripts, such as Arabic, Tamil or Japanese. The first scan after installing or updating takes about half a minute while macOS prepares its reader.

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
"$weaver" --cli word --output combined.docx combined.pdf
```

`"$weaver" --mcp /absolute/path/to/folder` runs an opt-in stdio server with a single tool, `weaver_pdf`. Use a dedicated folder containing only files you want the client to access. Pass plain filenames. Subdirectories, symlinks and existing output files are refused. No server is registered or started by the GUI.

```json
{"operation":"extract","inputs":["combined.pdf"],"output":"subset.pdf","pages":[1,3]}
```

## Limits and verification

Work on copies of simple documents. Bookmarks, links between pages, and the title and author survive page edits. A bookmark is dropped when its page is removed. Exported copies lose attachments and digital signatures, and the export panel tells you when a file has them. Custom metadata and advanced form behavior can be lost too. The command line and local server cannot open files that need a password. Search requires selectable text, so use Read Scans first on a scan. Rendering, image conversion and compression can block the UI on large inputs.

`make test` checks Blood, generated PDF round trips, source preservation, export safety, utilities, automation, AppKit layout, key events and markup. Use `WEAVER_CAPTURE=1 make test` to write local light and dark captures and a generated markup sample under `.build`.

## Build from source

You need Xcode Command Line Tools. Run the tests in a logged-in Mac desktop session.

```sh
git clone https://github.com/khrnchn/weaver-pdf.git
cd weaver-pdf
./bootstrap.sh
make test
make run
```

The bootstrap script verifies the Blood 0.0.21 archive against its SHA-256 checksum and installs it under `.tools/`. Run it once per checkout. The build writes `.build/Weaver.app`. Run `make dmg` to test and package a disk image at `.build/Weaver.dmg`. Builds use ad hoc signing and have no Developer ID signature or notarization.

## How it works

Weaver's logic is written in [Blood](https://github.com/anomalyco/blood) and built as a static library. Swift draws the window and calls Apple's frameworks: AppKit for controls, PDFKit for rendering and annotations, Vision for scans and Quartz for image optimization.

| Blood file | What it does |
|---|---|
| `core/pdf.blood` | Reads, changes and writes PDF files |
| `core/text.blood` | Edits page text, and finds the lines and boxes a page draws |
| `core/word.blood` | Finds paragraphs, columns and tables on a page and writes Word files |
| `core/forms.blood` | Writes filled form fields and checks required ones |
| `core/rules.blood`, `core/geometry.blood` | Snap text and ticks to lines and boxes, lay out cross-marks, resize, zoom and fit |
| `core/card.blood` | Finds an identity card in a photo, straightens it and places it on the page |
| `core/burn.blood` | Makes cross-marks part of the page in an exported copy |
| `core/lib.blood` | Page order, rotation, extraction and ink |
| `core/trace.blood` | Lines, tick boxes, bands and pictures of a scanned page |
| `core/state.blood` | Which commands are available, window layout, bookmark targets and scan text |
| `core/compress.blood` | Size limits and finding changed areas |
| `core/cutout.blood` | Cuts a photographed signature out of its paper |
| `core/lock.blood` | Locks an exported copy with a password (AES-256) |
| `core/automation.blood` | The command line and the stdio server |

To edit text, PDFKit first rewrites the page into a regular form. Weaver changes only the affected text operators, and keeps the result only if the page gained and lost exactly the letters you asked for. The app, command line and stdio server share the page plan and export checks.

## Contributing and license

See [Contributing](CONTRIBUTING.md) for development, testing and commit conventions. Weaver's original code and artwork are available under the [MIT license](LICENSE).

Blood is copyright © 2026 Anomaly and distributed under MIT. Its license and third-party notices are copied into the built app. The compiler and Apple system frameworks are separate dependencies. The original insect-mask logo and the app’s teal, midnight and crimson palette are inspired by Valve’s Dota 2 hero Weaver. No Valve artwork is included. This project is independent of Valve.
