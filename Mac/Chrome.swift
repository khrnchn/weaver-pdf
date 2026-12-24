import PDFKit

extension NSColor {
    static func adaptive(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }
    static let paper = adaptive(0xFCFCFD, 0x202124)
    static let canvas = adaptive(0xE9EAEE, 0x141518)
    static let sidebar = adaptive(0xF5F6F8, 0x1C1D21)
    static let ink = adaptive(0x5650C9, 0xB3ACFF)
    static let muted = adaptive(0x595D68, 0xB1B4BF)
}

class Surface: NSView {
    var fill: NSColor = .paper
    var bottomLine = false
    var rightLine = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        bounds.fill()
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        NSColor.separatorColor.setFill()
        if bottomLine { NSRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel).fill() }
        if rightLine { NSRect(x: bounds.width - pixel, y: 0, width: pixel, height: bounds.height).fill() }
    }
}

// A small stack of offset pages with a woven W, drawn at the display's scale.
final class Mark: NSView {
    // Keep the brand colors separate from the editor's selection and focus colors.
    private let carapace = NSColor(srgbRed: 0.035, green: 0.20, blue: 0.25, alpha: 1)
    private let teal = NSColor(srgbRed: 0.06, green: 0.65, blue: 0.66, alpha: 1)
    private let vermilion = NSColor(srgbRed: 0.96, green: 0.31, blue: 0.20, alpha: 1)
    private let cyan = NSColor(srgbRed: 0.38, green: 0.95, blue: 0.91, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        for (i, color) in [(-1, teal), (1, vermilion), (0, carapace)] {
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: 60 + CGFloat(i) * 13, yBy: i == 0 ? 50 : 46)
            transform.rotate(byDegrees: CGFloat(-i) * 13)
            transform.concat()
            let page = NSBezierPath(roundedRect: NSRect(x: -29, y: -37, width: 58, height: 74), xRadius: 7, yRadius: 7)
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.14)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.set()
            color.setFill()
            page.fill()
            NSShadow().set()
            cyan.withAlphaComponent(i == 0 ? 0.36 : 0).setStroke()
            page.stroke()
            if i == 0 {
                let ribbon = NSBezierPath()
                ribbon.move(to: NSPoint(x: -17, y: 11))
                for (x, y) in [(-9, -11), (0, 8), (9, -11), (17, 11)] {
                    ribbon.line(to: NSPoint(x: x, y: y))
                }
                ribbon.lineJoinStyle = .round
                ribbon.lineCapStyle = .round
                ribbon.lineWidth = 5
                cyan.setStroke()
                ribbon.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

final class Workspace: Surface {
    weak var reader: Reader?
    var receiving = false { didSet { needsDisplay = true } }
    override func layout() {
        super.layout()
        reader?.arrange(in: bounds.size)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        receiving = dropped(sender) != nil
        return receiving ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { receiving = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        receiving = false
        guard let url = dropped(sender), let reader else { return false }
        return reader.open(url)
    }
    func dropped(_ sender: NSDraggingInfo) -> URL? {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL],
            urls.count == 1, urls[0].pathExtension.lowercased() == "pdf" else { return nil }
        return urls[0]
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if receiving {
            NSColor.ink.setStroke()
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 6), xRadius: 10, yRadius: 10)
            path.lineWidth = 2
            path.stroke()
        }
    }
}

final class DocumentView: PDFView {
    weak var reader: Reader?
    override func mouseDown(with event: NSEvent) {
        guard let reader, reader.placement != nil else { super.mouseDown(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        if let page = page(for: point, nearest: false) {
            reader.place(on: page, at: convert(point, to: page))
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, reader?.finding == true || reader?.placement != nil {
            reader?.closeFind()
            return
        }
        if event.keyCode == 36, reader?.placement != nil, let page = currentPage {
            let box = page.bounds(for: .cropBox)
            reader?.place(on: page, at: CGPoint(x: box.midX, y: box.midY))
            return
        }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            switch event.keyCode {
            case 123, 116: reader?.previousPage()
            case 124, 121: reader?.nextPage()
            case 115: reader?.firstPage()
            case 119: reader?.lastPage()
            default: super.keyDown(with: event)
            }
        } else { super.keyDown(with: event) }
    }
}

extension Reader {
    func makeChrome() {
        root.reader = self
        root.registerForDraggedTypes([.fileURL])
        window.contentView = root
        view.reader = self
        view.backgroundColor = .canvas
        view.displayMode = .singlePageContinuous
        view.pageBreakMargins = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        rail.configure(self)
        railBox.fill = .sidebar
        railBox.rightLine = true
        bar.bottomLine = true
        findBar.bottomLine = true
        railBox.addSubview(rail)
        for item in [railBox, view, bar, findBar, welcome] { root.addSubview(item) }

        welcome.orientation = .vertical
        welcome.spacing = 9
        let mark = Mark()
        mark.widthAnchor.constraint(equalToConstant: 120).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 100).isActive = true
        let title = NSTextField(labelWithString: "Weaver PDF")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        let detail = NSTextField(labelWithString: "Drop a PDF here to start editing.")
        detail.textColor = .muted
        detail.font = .systemFont(ofSize: 14)
        let start = NSButton(title: "Open PDF…", target: self, action: #selector(choose))
        start.controlSize = .large
        start.bezelColor = .ink
        start.keyEquivalent = "\r"
        start.widthAnchor.constraint(equalToConstant: 146).isActive = true
        let hint = NSTextField(labelWithString: "⌘O  ·  Files stay on your Mac")
        hint.font = .systemFont(ofSize: 12, weight: .regular)
        hint.textColor = .muted
        for item in [mark, title, detail, start, hint] { welcome.addArrangedSubview(item) }
        welcome.setCustomSpacing(22, after: detail)
        welcome.setCustomSpacing(12, after: mark)

        func icon(_ title: String, _ symbol: String, _ action: Selector, in row: NSView = bar) {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)!
            let button = NSButton(image: image, target: self, action: action)
            button.bezelStyle = .recessed
            button.showsBorderOnlyWhileMouseInside = true
            button.imagePosition = .imageOnly
            button.toolTip = title
            button.setAccessibilityLabel(title)
            buttons[action] = button
            row.addSubview(button)
        }

        icon("Show or hide thumbnails (⌘⌥1)", "sidebar.left", #selector(toggleRail))
        icon("Open PDF (⌘O)", "folder", #selector(choose))
        icon("Undo (⌘Z)", "arrow.uturn.backward", #selector(undo))
        icon("Redo (⇧⌘Z)", "arrow.uturn.forward", #selector(redo))
        icon("Previous page", "chevron.left", #selector(previousPage))
        icon("Next page", "chevron.right", #selector(nextPage))
        icon("Zoom out (⌘−)", "minus", #selector(smaller))
        icon("Zoom in (⌘+)", "plus", #selector(larger))
        icon("Fit page (⌘0)", "arrow.up.left.and.arrow.down.right", #selector(fit))
        icon("Rotate clockwise (⌘R)", "rotate.right", #selector(rotate))
        icon("Markup", "pencil.tip.crop.circle", #selector(markupMenu))
        icon("Find (⌘F)", "magnifyingglass", #selector(find))
        icon("More actions", "ellipsis.circle", #selector(more))
        export.target = self
        export.action = #selector(exportCopy)
        export.bezelColor = .ink
        export.toolTip = "Export a copy (⌘S)"
        bar.addSubview(export)
        pageField.alignment = .center
        pageField.bezelStyle = .roundedBezel
        pageField.target = self
        pageField.action = #selector(jump)
        pageField.delegate = self
        pageField.setAccessibilityLabel("Go to page")
        for field in [pageField, total, scale, resultLabel] {
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            field.textColor = field === pageField ? .labelColor : .muted
            field.lineBreakMode = .byTruncatingTail
            (field === resultLabel ? findBar : bar).addSubview(field)
        }
        scale.alignment = .center
        search.placeholderString = "Find in document"
        search.delegate = self
        search.target = self
        search.action = #selector(submitSearch)
        search.sendsSearchStringImmediately = false
        search.sendsWholeSearchString = true
        findBar.addSubview(search)
        findBar.addSubview(prompt)
        prompt.lineBreakMode = .byTruncatingTail
        prompt.textColor = .muted
        icon("Previous match (⇧⌘G)", "chevron.up", #selector(previousMatch), in: findBar)
        icon("Next match (⌘G)", "chevron.down", #selector(nextMatch), in: findBar)
        icon("Close find (Esc)", "xmark", #selector(closeFind), in: findBar)
    }

    func arrange(in size: NSSize) {
        let w = size.width
        let h = size.height
        let empty = source == nil
        welcome.isHidden = !empty
        bar.isHidden = empty
        findBar.isHidden = empty || (!finding && placement == nil)
        search.isHidden = !finding
        resultLabel.isHidden = !finding
        prompt.isHidden = placement == nil
        prompt.frame = NSRect(x: 16, y: 11, width: w - 62, height: 20)
        view.isHidden = empty
        if empty && w > 0 && h > 0 {
            let fit = welcome.fittingSize
            welcome.frame = NSRect(x: (w - fit.width) / 2, y: (h - fit.height) / 2,
                                   width: fit.width, height: fit.height).integral
        }
        bar.frame = NSRect(x: 0, y: 0, width: w, height: 46)
        findBar.frame = NSRect(x: 0, y: 46, width: w, height: 40)
        let y: CGFloat = findBar.isHidden ? 46 : 86
        let side: CGFloat = showRail ? (w < 760 ? 124 : 148) : 0
        railBox.isHidden = empty || !showRail
        railBox.frame = NSRect(x: 0, y: y, width: max(124, side), height: h - y)
        rail.frame = railBox.bounds.insetBy(dx: 1, dy: 0)
        view.frame = NSRect(x: side, y: y, width: w - side, height: h - y)

        func place(_ action: Selector, _ x: CGFloat, _ visible: Bool = true, _ top: CGFloat = 8) {
            let button = buttons[action]!
            button.isHidden = !visible
            button.frame = NSRect(x: x, y: top, width: 30, height: 30)
        }
        place(#selector(toggleRail), 10)
        place(#selector(choose), 42)
        place(#selector(undo), 88, w >= 800)
        place(#selector(redo), 120, w >= 800)
        let origin: CGFloat = w >= 800 ? (w - 320) / 2 : 80
        place(#selector(previousPage), origin)
        pageField.frame = NSRect(x: origin + 32, y: 11, width: 54, height: 24)
        total.frame = NSRect(x: origin + 90, y: 15, width: 59, height: 17)
        place(#selector(nextPage), origin + 150)
        let zoom = w >= 730
        place(#selector(smaller), origin + 194, zoom)
        scale.isHidden = !zoom
        scale.frame = NSRect(x: origin + 224, y: 15, width: 54, height: 17)
        place(#selector(larger), origin + 278, zoom)
        place(#selector(fit), origin + 310, zoom)
        place(#selector(rotate), w - 214, w >= 580)
        place(#selector(markupMenu), w - 248, w >= 880)
        place(#selector(find), w - 180)
        place(#selector(more), w - 146)
        export.frame = NSRect(x: w - 111, y: 7, width: 101, height: 32)
        let x = max(12, w - 510)
        search.frame = NSRect(x: x, y: 6, width: w - x - 229, height: 27)
        resultLabel.frame = NSRect(x: w - 219, y: 12, width: 104, height: 17)
        place(#selector(previousMatch), w - 110, finding, 5)
        place(#selector(nextMatch), w - 78, finding, 5)
        place(#selector(closeFind), w - 40, true, 5)
    }
}

// Reuse the welcome artwork for every Finder and Dock resolution.
func buildIcon() throws {
    let mark = Mark(frame: NSRect(x: 0, y: 0, width: 120, height: 100))
    NSApp.appearance = NSAppearance(named: .aqua)
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            let context = NSGraphicsContext(bitmapImageRep: bitmap)!
            NSGraphicsContext.current = context
            let factor = CGFloat(pixels) / 128
            context.cgContext.scaleBy(x: factor, y: factor)
            NSColor.paper.setFill()
            NSBezierPath(roundedRect: NSRect(x: 11, y: 11, width: 106, height: 106), xRadius: 24, yRadius: 24).fill()
            context.cgContext.translateBy(x: 10, y: 19)
            context.cgContext.scaleBy(x: 0.9, y: 0.9)
            mark.draw(mark.bounds)
            NSGraphicsContext.restoreGraphicsState()
            let suffix = scale == 2 ? "@2x" : ""
            let path = ".build/Weaver.iconset/icon_\(size)x\(size)\(suffix).png"
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
    }
}
