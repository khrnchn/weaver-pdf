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
    var topLine = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        bounds.fill()
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        NSColor.separatorColor.setFill()
        if bottomLine { NSRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel).fill() }
        if topLine { NSRect(x: 0, y: 0, width: bounds.width, height: pixel).fill() }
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

// A labelled tool, as in a ribbon: icon above its name, filled while active.
final class ToolButton: NSButton {
    var active = false { didSet { needsDisplay = true } }
    private var hovering = false { didSet { needsDisplay = true } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func draw(_ dirtyRect: NSRect) {
        if active || (hovering && isEnabled) {
            (active ? NSColor.ink.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(0.07)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

final class Ribbon: Surface {
    var dividers = [CGFloat]() { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.separatorColor.setFill()
        for x in dividers { NSRect(x: x, y: 12, width: 1, height: bounds.height - 24).fill() }
    }
}

final class Swatch: NSButton {
    var color = NSColor.black
    var chosen = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let circle = NSRect(x: bounds.midX - 7, y: bounds.midY - 7, width: 14, height: 14)
        color.setFill()
        NSBezierPath(ovalIn: circle).fill()
        NSColor.labelColor.withAlphaComponent(0.35).setStroke()
        NSBezierPath(ovalIn: circle).stroke()
        if chosen {
            NSColor.ink.setStroke()
            let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -3, dy: -3))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }
}

// Floats over the page, so picking a mark never shifts the document.
final class StyleBar: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.paper.setFill()
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.stroke()
    }
}

enum Tab: Int, CaseIterable {
    case home, comment, pages
    var title: String { ["Home", "Comment", "Pages"][rawValue] }
    // nil starts a new group.
    var tools: [Selector?] {
        switch self {
        case .home: return [#selector(Reader.selectTool), #selector(Reader.editTool), #selector(Reader.textTool), nil,
                            #selector(Reader.highlight), #selector(Reader.note), #selector(Reader.penTool),
                            #selector(Reader.sign), nil,
                            #selector(Reader.combine), #selector(Reader.importImages), #selector(Reader.compressCopy)]
        case .comment: return [#selector(Reader.selectTool), nil, #selector(Reader.highlight), #selector(Reader.underline),
                               #selector(Reader.strikeout), nil, #selector(Reader.note), #selector(Reader.textTool), nil,
                               #selector(Reader.penTool), #selector(Reader.boxTool), #selector(Reader.sign)]
        case .pages: return [#selector(Reader.rotate), #selector(Reader.earlier), #selector(Reader.later),
                             #selector(Reader.removePage), nil, #selector(Reader.combine), #selector(Reader.extract),
                             #selector(Reader.splitCopy)]
        }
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
        view.minScaleFactor = Self.minScale
        view.maxScaleFactor = Self.maxScale
        view.installOverlay()
        rail.configure(self)
        railBox.fill = .sidebar
        railBox.rightLine = true
        ribbon.bottomLine = true
        findBar.bottomLine = true
        status.topLine = true
        railBox.addSubview(rail)
        for item in [header, ribbon, findBar, railBox, view, status, styleBar, welcome] { root.addSubview(item) }

        welcome.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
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

        @discardableResult
        func icon(_ title: String, _ symbol: String, _ action: Selector, in row: NSView) -> NSButton {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)!
            let button = ToolButton(image: image, target: self, action: action)
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.toolTip = title
            button.setAccessibilityLabel(title)
            buttons[action] = button
            row.addSubview(button)
            return button
        }
        func tool(_ label: String, _ symbol: String, _ action: Selector, _ tip: String) {
            let button = icon(tip, symbol, action, in: ribbon)
            button.title = label
            button.imagePosition = .imageAbove
            button.font = .systemFont(ofSize: 11)
            // Symbols differ in height. A fixed canvas keeps every label on one line.
            let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))!
            let canvas = NSImage(size: NSSize(width: 26, height: 20), flipped: false) { area in
                glyph.draw(in: NSRect(x: area.midX - glyph.size.width / 2, y: area.midY - glyph.size.height / 2,
                                      width: glyph.size.width, height: glyph.size.height))
                return true
            }
            canvas.isTemplate = true
            button.image = canvas
            button.setAccessibilityLabel(label)
        }

        icon("Show or hide thumbnails (⌥⌘1)", "sidebar.left", #selector(toggleRail), in: header)
        icon("Open PDF (⌘O)", "folder", #selector(choose), in: header)
        for tab in Tab.allCases {
            let button = ToolButton(title: tab.title, target: self, action: #selector(pickTab))
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.tag = tab.rawValue
            button.setAccessibilityLabel("\(tab.title) tools")
            header.addSubview(button)
            tabs.append(button)
        }
        icon("Undo (⌘Z)", "arrow.uturn.backward", #selector(undo), in: header)
        icon("Redo (⇧⌘Z)", "arrow.uturn.forward", #selector(redo), in: header)
        icon("Find (⌘F)", "magnifyingglass", #selector(find), in: header)
        export.target = self
        export.action = #selector(exportCopy)
        export.bezelColor = .ink
        export.toolTip = "Export a copy (⌘S)"
        header.addSubview(export)

        tool("Select", "cursorarrow", #selector(selectTool), "Select text, or move and resize notes and text boxes (Esc)")
        tool("Edit Text", "character.cursor.ibeam", #selector(editTool), "Click a line to retype it. The old text is covered, not deleted from the file.")
        tool("Text Box", "textbox", #selector(textTool), "Add new text anywhere (⇧⌘T)")
        tool("Highlight", "highlighter", #selector(highlight), "Highlight text (⇧⌘H)")
        tool("Underline", "underline", #selector(underline), "Underline text (⇧⌘U)")
        tool("Strikeout", "strikethrough", #selector(strikeout), "Strike out text")
        tool("Note", "note.text", #selector(note), "Add a note (⇧⌘N)")
        tool("Draw", "pencil.tip", #selector(penTool), "Draw freehand (⇧⌘D)")
        tool("Rectangle", "rectangle", #selector(boxTool), "Draw a rectangle")
        tool("Signature", "signature", #selector(sign), "Draw and place a signature")
        tool("Add PDFs", "doc.badge.plus", #selector(combine), "Append PDFs to this one (⇧⌘O)")
        tool("Images", "photo.on.rectangle", #selector(importImages), "Create a PDF from images")
        tool("Compress", "arrow.down.right.and.arrow.up.left", #selector(compressCopy), "Export a smaller copy")
        tool("Rotate", "rotate.right", #selector(rotate), "Rotate selected pages clockwise (⌘R)")
        tool("Earlier", "arrow.up", #selector(earlier), "Move selected pages earlier (⇧⌘[)")
        tool("Later", "arrow.down", #selector(later), "Move selected pages later (⇧⌘])")
        tool("Remove", "trash", #selector(removePage), "Remove selected pages (⌘Delete)")
        tool("Extract", "doc.on.doc", #selector(extract), "Save selected pages as a new PDF (⇧⌘E)")
        tool("Split", "scissors", #selector(splitCopy), "Start a new file at each selected page")
        tool("More", "ellipsis", #selector(more), "Tools that do not fit in this window")

        icon("Previous page (←)", "chevron.left", #selector(previousPage), in: status)
        icon("Next page (→)", "chevron.right", #selector(nextPage), in: status)
        icon("Fit width", "arrow.left.and.right", #selector(fitWidth), in: status)
        icon("Fit page (⌘0)", "arrow.up.left.and.arrow.down.right", #selector(fit), in: status)
        icon("Zoom out (⌘−)", "minus", #selector(smaller), in: status)
        icon("Zoom in (⌘+)", "plus", #selector(larger), in: status)
        let percent = icon("Choose a zoom level", "percent", #selector(zoomMenu), in: status)
        percent.imagePosition = .noImage
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        slider.minValue = log2(Double(Self.minScale))
        slider.maxValue = log2(Double(Self.maxScale))
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(slideZoom)
        slider.setAccessibilityLabel("Zoom")
        status.addSubview(slider)
        pageField.alignment = .center
        pageField.bezelStyle = .roundedBezel
        pageField.controlSize = .small
        pageField.target = self
        pageField.action = #selector(jump)
        pageField.delegate = self
        pageField.setAccessibilityLabel("Go to page")
        for field in [pageField, total, resultLabel] {
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            field.textColor = field === pageField ? .labelColor : .muted
            field.lineBreakMode = .byTruncatingTail
            (field === resultLabel ? findBar : status).addSubview(field)
        }

        styleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        styleBar.addSubview(styleLabel)
        for (i, name) in ["Black", "Red", "Orange", "Yellow", "Green", "Blue"].enumerated() {
            let swatch = Swatch(title: "", target: self, action: #selector(pickColor))
            swatch.isBordered = false
            swatch.color = Self.palette[i]
            swatch.tag = i
            swatch.toolTip = name
            swatch.setAccessibilityLabel(name)
            swatches.append(swatch)
            styleBar.addSubview(swatch)
        }
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        sizeLabel.alignment = .center
        for (title, symbol, action) in [("Smaller", "minus", #selector(smallerSize)), ("Larger", "plus", #selector(largerSize)),
                                        ("Font, bold and italic", "textformat", #selector(fontMenu)),
                                        ("Edit text (Return)", "pencil", #selector(editPicked)),
                                        ("Delete (⌫)", "trash", #selector(deletePicked)),
                                        ("Done (Esc)", "xmark", #selector(selectTool))] {
            let button: NSButton
            if action == #selector(selectTool) {
                // Select already has a ribbon button, so keep that one registered.
                let ribbonButton = buttons[action]
                button = icon(title, symbol, action, in: styleBar)
                buttons[action] = ribbonButton
            } else { button = icon(title, symbol, action, in: styleBar) }
            if action == #selector(largerSize) { styleBar.addSubview(sizeLabel) }
            styleBar.addSubview(button)
        }
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        styleBar.wantsLayer = true
        styleBar.shadow = shadow

        search.placeholderString = "Find in document"
        search.delegate = self
        search.target = self
        search.action = #selector(submitSearch)
        search.sendsSearchStringImmediately = false
        search.sendsWholeSearchString = true
        findBar.addSubview(search)
        icon("Previous match (⇧⌘G)", "chevron.up", #selector(previousMatch), in: findBar)
        icon("Next match (⌘G)", "chevron.down", #selector(nextMatch), in: findBar)
        icon("Close find (Esc)", "xmark", #selector(closeFind), in: findBar)
    }

    @objc func pickTab(_ sender: NSButton) {
        tab = Tab(rawValue: sender.tag)!
        refresh()
    }

    func arrange(in size: NSSize) {
        let w = size.width
        let h = size.height
        let empty = source == nil
        welcome.isHidden = !empty
        for item in [header, ribbon, status, view] { item.isHidden = empty }
        findBar.isHidden = empty || !finding
        railBox.isHidden = empty || !showRail
        if empty {
            styleBar.isHidden = true
            guard w > 0, h > 0 else { return }
            let fit = welcome.fittingSize
            welcome.frame = NSRect(x: (w - fit.width) / 2, y: (h - fit.height) / 2,
                                   width: fit.width, height: fit.height).integral
            return
        }
        header.frame = NSRect(x: 0, y: 0, width: w, height: 40)
        ribbon.frame = NSRect(x: 0, y: 40, width: w, height: 58)
        findBar.frame = NSRect(x: 0, y: 98, width: w, height: 40)
        status.frame = NSRect(x: 0, y: h - 30, width: w, height: 30)
        let y: CGFloat = finding ? 138 : 98
        let side: CGFloat = showRail ? (w < 760 ? 124 : 148) : 0
        railBox.frame = NSRect(x: 0, y: y, width: max(124, side), height: max(0, h - y - 30))
        rail.frame = railBox.bounds.insetBy(dx: 1, dy: 0)
        let page = NSRect(x: side, y: y, width: w - side, height: max(0, h - y - 30))
        if view.frame != page {
            view.frame = page
            applyFit()
        }

        func place(_ action: Selector, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat = 30, _ height: CGFloat = 30) {
            buttons[action]!.frame = NSRect(x: x, y: top, width: width, height: height)
        }
        place(#selector(toggleRail), 8, 5)
        place(#selector(choose), 40, 5)
        var x: CGFloat = 82
        for button in tabs {
            let width = ceil(button.intrinsicContentSize.width) + 18
            button.frame = NSRect(x: x, y: 6, width: width, height: 28)
            x += width + 2
        }
        place(#selector(undo), w - 194, 5)
        place(#selector(redo), w - 162, 5)
        place(#selector(find), w - 130, 5)
        export.frame = NSRect(x: w - 92, y: 5, width: 82, height: 30)

        // Tools that do not fit move into More, in order.
        for item in ribbon.subviews { item.isHidden = true }
        overflow = []
        var dividers = [CGFloat]()
        let widths = tab.tools.map { action in action.map { max(54, ceil(buttons[$0]!.intrinsicContentSize.width) + 10) } ?? 13 }
        let limit = widths.reduce(8) { $0 + $1 + 2 } <= w ? w : w - 64
        x = 8
        for (action, width) in zip(tab.tools, widths) {
            guard let action else {
                if overflow.isEmpty && x + width < limit { dividers.append(x + 5) ; x += width }
                continue
            }
            if !overflow.isEmpty || x + width > limit { overflow.append(action); continue }
            buttons[action]!.isHidden = false
            place(action, x, 5, width, 48)
            x += width + 2
        }
        if let last = dividers.last, last + 10 > x { dividers.removeLast() }
        ribbon.dividers = dividers
        buttons[#selector(more)]!.isHidden = overflow.isEmpty
        place(#selector(more), w - 62, 5, 54, 48)

        place(#selector(previousPage), 8, 3, 24, 24)
        pageField.frame = NSRect(x: 36, y: 5, width: 46, height: 20)
        total.frame = NSRect(x: 87, y: 7, width: min(59, ceil(total.fittingSize.width)), height: 17)
        place(#selector(nextPage), total.frame.maxX + 6, 3, 24, 24)
        place(#selector(zoomMenu), w - 66, 3, 58, 24)
        place(#selector(larger), w - 94, 3, 24, 24)
        slider.isHidden = w < 640
        slider.frame = NSRect(x: w - 218, y: 5, width: 120, height: 20)
        let left = slider.isHidden ? w - 122 : w - 246
        place(#selector(smaller), left, 3, 24, 24)
        place(#selector(fit), left - 34, 3, 24, 24)
        place(#selector(fitWidth), left - 62, 3, 24, 24)

        x = max(12, w - 510)
        search.frame = NSRect(x: x, y: 6, width: w - x - 229, height: 27)
        resultLabel.frame = NSRect(x: w - 219, y: 12, width: 104, height: 17)
        place(#selector(previousMatch), w - 110, 5)
        place(#selector(nextMatch), w - 78, 5)
        place(#selector(closeFind), w - 40, 5)
        arrangeStyleBar(over: page)
    }

    func arrangeStyleBar(over page: NSRect) {
        let mark = styled
        let working = view.editingMark != nil || view.picked != nil
        styleBar.isHidden = tool == .select && !working
        guard !styleBar.isHidden else { return }
        // This runs during layout. Setting label text schedules another layout, so only set changes.
        let caption = working ? (mark?.title ?? "Annotation") : tool.hint
        if styleLabel.stringValue != caption { styleLabel.stringValue = caption }
        styleLabel.isHidden = working && page.width < 440
        let styling = mark != nil && (working || tool != .edit) && (working || page.width >= 520)
        for (i, swatch) in swatches.enumerated() {
            swatch.isHidden = !styling
            swatch.chosen = mark?.color == Self.palette[i]
        }
        let sized = styling && [.text, .pen, .box, .signature].contains(mark!.kind)
        let size = mark.map { String(format: "%g", (Double($0.size) * 10).rounded() / 10) } ?? ""
        if sizeLabel.stringValue != size { sizeLabel.stringValue = size }
        sizeLabel.isHidden = !sized
        buttons[#selector(smallerSize)]!.isHidden = !sized
        buttons[#selector(largerSize)]!.isHidden = !sized
        buttons[#selector(fontMenu)]!.isHidden = !styling || mark!.kind != .text
        let editable = view.picked != nil && (mark == nil ? view.picked.flatMap(view.annotation)?.contents?.isEmpty == false
                                              : [.text, .note].contains(mark!.kind))
        buttons[#selector(editPicked)]!.isHidden = !editable
        buttons[#selector(deletePicked)]!.isHidden = view.picked == nil
        var x: CGFloat = 12
        for item in styleBar.subviews where !item.isHidden {
            let label = item === styleLabel
            let width = label ? ceil(styleLabel.fittingSize.width) : 26
            item.frame = NSRect(x: x, y: label || item === sizeLabel ? 10 : 5, width: width,
                                height: label || item === sizeLabel ? 16 : 26)
            x += width + (label ? 12 : 3)
        }
        styleBar.frame = NSRect(x: page.midX - (x + 5) / 2, y: page.maxY - 50, width: x + 5, height: 36).integral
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
