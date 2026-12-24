import PDFKit

extension core_Cell {
    init(_ r: CGRect) { self.init(x: r.minX, y: r.minY, width: r.width, height: r.height) }
}

extension CGRect {
    init(_ c: core_Cell) { self.init(x: c.x, y: c.y, width: c.width, height: c.height) }
}

// Geometry is in PDF page coordinates, so marks follow their source page through reordering.
struct Markup: Equatable {
    enum Kind: String, CaseIterable { case highlight, underline, strikeout, note, text, pen, box, signature, check }
    static let textInset: CGFloat = 2

    var id = UUID()
    var kind: Kind
    var rect: CGRect
    var color: NSColor
    var size: CGFloat = 0          // Font size for text, line width for pen and box.
    var text = ""
    var font = "Helvetica"
    var fill: NSColor?             // Set when a text box covers existing text.
    var turn = 0                   // Page rotation when the text was added.
    var cells = 0                  // Character boxes the text is spread across, or 0.
    var lines = [CGRect]()         // One per highlighted, underlined or struck line.
    var strokes = [[CGPoint]]()    // Normalized to rect, so resizing scales the ink.

    var resizable: Bool { [.text, .pen, .box, .signature, .check].contains(kind) }
    var title: String {
        switch kind {
        case .text: return fill == nil ? "Text box" : "Cover, text beneath stays"
        case .check: return "Check mark"
        case .pen: return "Drawing"
        case .box: return "Rectangle"
        default: return kind.rawValue.capitalized
        }
    }

    func attributes(scale: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        [.font: NSFont(name: font, size: size * scale) ?? .systemFont(ofSize: size * scale), .foregroundColor: color]
    }

    func textSize(width: CGFloat) -> CGSize {
        let sample = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let bounds = NSAttributedString(string: sample, attributes: attributes()).boundingRect(
            with: CGSize(width: max(1, width - Self.textInset * 2), height: 100_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(bounds.width) + Self.textInset * 2 + 1, height: ceil(bounds.height) + Self.textInset * 2)
    }

    func annotation() -> MarkAnnotation {
        let types: [Kind: PDFAnnotationSubtype] = [.highlight: .highlight, .underline: .underline, .strikeout: .strikeOut,
                                                   .note: .text, .text: .freeText, .pen: .ink, .signature: .ink, .check: .ink, .box: .square]
        let result = MarkAnnotation(bounds: rect, forType: types[kind]!, withProperties: nil)
        result.mark = self
        // PDFKit signs new annotations with the full name on the account.
        result.userName = nil
        result.color = color
        switch kind {
        case .highlight, .underline, .strikeout:
            if kind == .highlight { result.color = color.withAlphaComponent(0.45) }
            result.quadrilateralPoints = lines.flatMap { line -> [NSValue] in
                let r = line.offsetBy(dx: -rect.minX, dy: -rect.minY)
                return [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY),
                        CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)].map { NSValue(point: $0) }
            }
        case .note:
            result.contents = text
            result.iconType = .note
        case .text:
            result.contents = text
            result.font = attributes()[.font] as? NSFont
            result.fontColor = color
            result.color = fill ?? .clear
        case .pen, .signature, .check, .box:
            let border = PDFBorder()
            border.lineWidth = size
            result.border = border
            if kind == .box { break }
            // Readers clip ink to its bounds, so those must hold the line's thickness as well as its points.
            var frame = [rect.minX, rect.minY, rect.width, rect.height].map(Double.init)
            for stroke in strokes where stroke.count > 1 {
                var grown = [rect.minX, rect.minY, rect.width, rect.height].map(Double.init)
                var points = stroke.flatMap { [Double($0.x), Double($0.y)] }
                let status = grown.withUnsafeMutableBufferPointer { box in
                    points.withUnsafeMutableBufferPointer { weaver_ink(box.baseAddress, box.count, $0.baseAddress, $0.count, Double(size)) }
                }
                guard status == 0, blood_last_trap_code() == 0 else { continue }
                frame = grown
                let path = NSBezierPath()
                path.move(to: CGPoint(x: points[0], y: points[1]))
                for i in stride(from: 2, to: points.count, by: 2) { path.line(to: CGPoint(x: points[i], y: points[i + 1])) }
                result.add(path)
            }
            result.bounds = CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
        }
        return result
    }
}

final class MarkAnnotation: PDFAnnotation {
    var mark: Markup?

    // PDFKit stores this drawing in the exported file, so rotated and covering text survives in other readers.
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let mark, mark.kind == .text else { super.draw(with: box, in: context); return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.saveGState()
        if let fill = mark.fill {
            context.setFillColor(fill.cgColor)
            context.fill(bounds)
        }
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(mark.turn) * .pi / 180)
        let size = mark.turn % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        for (i, character) in mark.text.enumerated() where mark.cells > 0 {
            let letter = String(character) as NSString, width = size.width / CGFloat(mark.cells)
            let box = letter.size(withAttributes: mark.attributes())
            letter.draw(at: CGPoint(x: -size.width / 2 + (CGFloat(i) + 0.5) * width - box.width / 2, y: -box.height / 2),
                        withAttributes: mark.attributes())
        }
        if mark.cells == 0 { (mark.text as NSString).draw(
            with: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
                .insetBy(dx: Markup.textInset, dy: Markup.textInset),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: mark.attributes()) }
        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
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
