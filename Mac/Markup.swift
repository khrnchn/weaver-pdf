import PDFKit

// Store geometry in PDF page coordinates so edits follow the source page through reordering.
enum Markup {
    case highlight(CGRect)
    case note(CGRect, String)
    case signature(CGRect, [[CGPoint]])

    func annotation() -> PDFAnnotation {
        switch self {
        case let .highlight(rect):
            let annotation = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
            annotation.color = NSColor.systemYellow.withAlphaComponent(0.5)
            annotation.quadrilateralPoints = [
                CGPoint(x: 0, y: rect.height), CGPoint(x: rect.width, y: rect.height),
                .zero, CGPoint(x: rect.width, y: 0)
            ].map { NSValue(point: $0) }
            return annotation
        case let .note(rect, text):
            let annotation = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
            annotation.contents = text
            annotation.iconType = .note
            annotation.color = .systemYellow
            return annotation
        case let .signature(rect, strokes):
            let annotation = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
            annotation.color = NSColor(srgbRed: 0.08, green: 0.12, blue: 0.24, alpha: 1)
            let border = PDFBorder()
            border.lineWidth = 1.6
            annotation.border = border
            for stroke in strokes where stroke.count > 1 {
                let path = NSBezierPath()
                path.move(to: stroke[0])
                for point in stroke.dropFirst() { path.line(to: point) }
                annotation.add(path)
            }
            return annotation
        }
    }
}

enum Placement {
    case note(String)
    case signature([[CGPoint]])

    var prompt: String {
        switch self {
        case .note: return "Click to place note  ·  Return to center"
        case .signature: return "Click to place signature  ·  Return to center"
        }
    }

    func markup(at point: CGPoint, on page: PDFPage) -> Markup {
        let box = page.bounds(for: .cropBox)
        let rotation = (page.rotation % 360 + 360) % 360
        let sideways = rotation == 90 || rotation == 270
        let width: CGFloat
        let height: CGFloat
        switch self {
        case .note: width = 24; height = 24
        case .signature: width = sideways ? 54 : 162; height = sideways ? 162 : 54
        }
        let w = min(width, box.width)
        let h = min(height, box.height)
        let rect = CGRect(x: min(max(box.minX, point.x - w / 2), box.maxX - w),
                          y: min(max(box.minY, point.y - h / 2), box.maxY - h), width: w, height: h)
        switch self {
        case let .note(text): return .note(rect, text)
        case let .signature(strokes):
            let paths = strokes.map { stroke in
                stroke.map { sample -> CGPoint in
                    let x = sample.x
                    let y = sample.y
                    switch rotation {
                    case 90: return CGPoint(x: (1 - y) * w, y: x * h)
                    case 180: return CGPoint(x: (1 - x) * w, y: (1 - y) * h)
                    case 270: return CGPoint(x: y * w, y: (1 - x) * h)
                    default: return CGPoint(x: x * w, y: y * h)
                    }
                }
            }
            return .signature(rect, paths)
        }
    }
}

final class SignaturePad: NSView {
    var strokes = [[CGPoint]]()
    weak var confirm: NSButton?

    override func mouseDown(with event: NSEvent) {
        strokes.append([])
        mouseDragged(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !strokes.isEmpty else { return }
        let p = convert(event.locationInWindow, from: nil)
        let normalized = CGPoint(x: min(0.99, max(0.01, p.x / bounds.width)),
                                 y: min(0.97, max(0.03, p.y / bounds.height)))
        strokes[strokes.count - 1].append(normalized)
        if strokes.last!.count > 1 { confirm?.isEnabled = true }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        NSColor.textColor.setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = 2.5
            path.lineJoinStyle = .round
            for (i, sample) in stroke.enumerated() {
                let p = CGPoint(x: sample.x * bounds.width, y: sample.y * bounds.height)
                if i == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.stroke()
        }
    }

    @objc func clear() {
        strokes = []
        confirm?.isEnabled = false
        needsDisplay = true
    }
}

extension Reader {
    func markupItems(_ menu: NSMenu) {
        add(menu, "Highlight Selection", #selector(highlight), "h", [.command, .shift])
        add(menu, "Add Note…", #selector(note), "n", [.command, .shift])
        add(menu, "Draw Signature…", #selector(sign))
    }

    @objc func markupMenu() {
        let menu = NSMenu()
        markupItems(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 31), in: buttons[#selector(markupMenu)])
    }

    @objc func highlight() {
        guard let doc = view.document, let lines = view.currentSelection?.selectionsByLine() else { return }
        var next = plan
        var changed = false
        for line in lines {
            for page in line.pages {
                let row = doc.index(for: page)
                let rect = line.bounds(for: page).intersection(page.bounds(for: .cropBox))
                guard plan.pages.indices.contains(row), !rect.isEmpty else { continue }
                next.marks[plan.pages[row] / 4, default: []].append(.highlight(rect))
                changed = true
            }
        }
        if changed { next.selection = index; commit(next) }
    }

    @objc func note() {
        let alert = NSAlert()
        alert.messageText = "Add a note"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 310, height: 26))
        field.placeholderString = "Note text"
        alert.accessoryView = field
        alert.addButton(withTitle: "Place Note")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        beginPlacement(.note(text))
    }

    @objc func sign() {
        let alert = NSAlert()
        alert.messageText = "Draw your signature"
        alert.informativeText = "Draw in the box, then choose a spot on the page. This adds an ink annotation."
        let pad = SignaturePad(frame: NSRect(x: 0, y: 30, width: 360, height: 120))
        pad.setAccessibilityLabel("Signature drawing area")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 150))
        let clear = NSButton(title: "Clear", target: pad, action: #selector(SignaturePad.clear))
        clear.sizeToFit()
        box.addSubview(pad)
        box.addSubview(clear)
        alert.accessoryView = box
        pad.confirm = alert.addButton(withTitle: "Place Signature")
        pad.confirm?.isEnabled = false
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        beginPlacement(.signature(pad.strokes))
    }

    func beginPlacement(_ value: Placement) {
        closeFind()
        placement = value
        prompt.stringValue = value.prompt
        window.makeFirstResponder(view)
        refresh()
    }

    func place(on page: PDFPage, at point: CGPoint) {
        guard let placement, let doc = view.document else { return }
        let row = doc.index(for: page)
        guard plan.pages.indices.contains(row) else { return }
        var next = plan
        next.selection = row
        next.marks[plan.pages[row] / 4, default: []].append(placement.markup(at: point, on: page))
        commit(next)
    }
}
