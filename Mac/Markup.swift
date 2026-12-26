import PDFKit

extension core_Cell {
    init(_ r: CGRect) { self.init(x: r.minX, y: r.minY, width: r.width, height: r.height) }
}

extension CGRect {
    init(_ c: core_Cell) { self.init(x: c.x, y: c.y, width: c.width, height: c.height) }
}

// Geometry is in PDF page coordinates, so marks follow their source page through reordering.
struct Markup: Equatable {
    enum Kind: String, CaseIterable { case highlight, underline, strikeout, note, text, pen, box, signature, check, image, redact, palang }
    static let textInset: CGFloat = 2
    static let palangFont = "Helvetica-Bold"

    var id = UUID()
    var kind: Kind
    var rect: CGRect
    var color: NSColor
    var size: CGFloat = 0          // Font size for text, line width for pen and box.
    var text = ""
    var font = "Helvetica"
    var fill: NSColor?             // Set when a text box covers existing text.
    var trimTop: CGFloat = 0       // How much of the frame the fill leaves out, for each point of `size`. Lines of a scan
    var trimBottom: CGFloat = 0    // stand closer than frames do, and a full fill would cut into the next one.
    var turn = 0                   // Page rotation when the text was added.
    var cells = 0                  // Character boxes the text is spread across, or 0.
    var lines = [CGRect]()         // One per highlighted, underlined or struck line.
    var numbers = false            // A page number, replaced when the pages are numbered again.
    var strokes = [[CGPoint]]()    // Normalized to rect, so resizing scales the ink.
    var picture: CGImage?          // An image, or a signature that was typed or photographed.

    var resizable: Bool { [.text, .pen, .box, .signature, .check, .image, .redact, .palang].contains(kind) }
    // Ink and pictures keep their proportions.
    var keepsShape: Bool { picture != nil || [.pen, .signature, .check].contains(kind) }
    var title: String {
        switch kind {
        case .text: return fill == nil ? "Text box" : "Cover, text beneath stays"
        case .check: return "Check mark"
        case .pen: return "Drawing"
        case .box: return "Rectangle"
        case .redact: return "Redaction, removed for good when you export"
        case .palang: return "Palang, part of the page once you export"
        default: return kind.rawValue.capitalized
        }
    }

    func attributes(scale: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        [.font: NSFont(name: font, size: size * scale) ?? .systemFont(ofSize: size * scale), .foregroundColor: color]
    }

    func fillArea(_ frame: CGRect, scale: CGFloat = 1) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY + trimBottom * size * scale, width: frame.width, height: max(0, frame.height - (trimTop + trimBottom) * size * scale))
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
                                                   .note: .text, .text: .freeText, .pen: .ink, .signature: .ink, .check: .ink, .box: .square, .image: .stamp, .redact: .square, .palang: .stamp]
        let result = MarkAnnotation(bounds: rect, forType: picture == nil ? types[kind]! : .stamp, withProperties: nil)
        result.mark = self
        // PDFKit signs new annotations with the full name on the account.
        result.userName = nil
        if picture != nil || kind == .redact { return result }
        result.color = color
        if kind == .palang {
            _ = result.setValue(text, forAnnotationKey: .palang)
            _ = result.setValue(turn, forAnnotationKey: .palangTurn)
            _ = result.setValue(size, forAnnotationKey: .palangLine)
            return result
        }
        switch kind {
        case .highlight, .underline, .strikeout:
            if kind == .highlight { result.color = color.withAlphaComponent(0.45) }
            result.quadrilateralPoints = lines.flatMap { line -> [NSValue] in
                let r = line.offsetBy(dx: -rect.minX, dy: -rect.minY)
                return [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY),
                        CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)].map { NSValue(point: $0) }
            }
        case .image, .redact, .palang: break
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
        guard let mark, mark.kind == .text || mark.kind == .redact || mark.kind == .palang || mark.picture != nil else { super.draw(with: box, in: context); return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.saveGState()
        // PDFKit starts in page coordinates when it saves, a crop box's distance away from them on screen, and in
        // displayed coordinates when it draws a whole page, as for a thumbnail. Only the last one leaves the rest to us.
        let crop = page?.bounds(for: box).origin ?? .zero, base = context.ctm
        func starts(at x: CGFloat, _ y: CGFloat) -> Bool { abs(base.tx / base.a + x) < 0.5 && abs(base.ty / base.d + y) < 0.5 }
        if base.a == 0 || base.d == 0 || !starts(at: bounds.minX, bounds.minY) {
            if base.a != 0, base.d != 0, starts(at: bounds.minX - crop.x, bounds.minY - crop.y) { context.translateBy(x: -crop.x, y: -crop.y) }
            else { page?.transform(context, for: box) }
        }
        if let fill = mark.kind == .redact ? .black : mark.fill {
            context.setFillColor(fill.cgColor)
            context.fill(mark.fillArea(bounds))
        }
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(mark.turn) * .pi / 180)
        if mark.kind == .palang { mark.drawPalang(in: context) }
        let size = mark.turn % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        if let picture = mark.picture {
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
        for (i, character) in mark.text.enumerated() where mark.cells > 0 {
            let letter = String(character) as NSString, width = size.width / CGFloat(mark.cells)
            let box = letter.size(withAttributes: mark.attributes())
            letter.draw(at: CGPoint(x: -size.width / 2 + (CGFloat(i) + 0.5) * width - box.width / 2, y: -box.height / 2),
                        withAttributes: mark.attributes())
        }
        if mark.cells == 0, mark.kind == .text { (mark.text as NSString).draw(
            with: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
                .insetBy(dx: Markup.textInset, dy: Markup.textInset),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: mark.attributes()) }
        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }
}
