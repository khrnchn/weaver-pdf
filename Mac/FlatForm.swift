import PDFKit

// Lines a page draws, used to place text on forms that have no real fields.
struct PageRules {
    typealias Edge = core_Edge
    var level = [Edge]()      // Horizontal, at a height.
    var upright = [Edge]()    // Vertical, at a distance from the left.

    var letters = 0.0         // The usual size of the page's own text, or 0.

    init(_ page: Data? = nil) {
        guard let page else { return }
        var count: UInt64 = 0, flat: UInt64 = 0
        let bytes = page.withUnsafeBytes { weaver_rules($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &count, &flat, &letters) }
        defer { free(bytes) }
        guard blood_last_trap_code() == 0, let bytes else { return }
        let edges = UnsafeRawBufferPointer(start: bytes, count: Int(count)).bindMemory(to: Edge.self)
        level = Array(edges.prefix(Int(flat)))
        upright = Array(edges.dropFirst(Int(flat)))
    }
}

extension DocumentView {
    // Lines are read in the page's own coordinates, so a turned page gets plain placement.
    func lines(on page: PDFPage) -> PageRules? {
        guard page.rotation % 360 == 0, let reader, let source = reader.source, let document,
              let origin = reader.plan.sourcePage(document.index(for: page), in: source) else { return nil }
        if rules?.page !== origin {
            let single = PDFDocument()
            _ = origin.annotations.count
            if let copy = origin.copy() as? PDFPage { single.insert(copy, at: 0) }
            rules = (origin, PageRules(single.dataRepresentation()))
        }
        return rules!.rules
    }

    // Text the size of what the page already says, until another size is chosen.
    func newText(on page: PDFPage) -> Markup {
        var mark = reader!.newMark(.text, rect: .zero)
        mark.turn = (page.rotation % 360 + 360) % 360
        if reader!.sizes[.text] == nil, let letters = lines(on: page)?.letters, letters > 0 { mark.size = min(14, max(7, letters.rounded())) }
        return mark
    }

    // Put a one-line text mark where the page asks for it. Returns the mark, and the width it may not shrink below.
    func placed(_ mark: Markup, at point: NSPoint, on page: PDFPage) -> (Markup, CGFloat?) {
        guard let reader else { return (mark, 60) }
        var mark = mark
        let size = mark.textSize(width: 100_000)
        let p = convert(point, to: page)
        let font = mark.attributes()[.font] as! NSFont
        if let rules = lines(on: page) {
            var frame = core_Cell(x: 0, y: 0, width: size.width, height: size.height), fitted = Double(mark.size)
            let found = weaver_write(rules.level, rules.level.count, rules.upright, rules.upright.count, p.x, p.y,
                                     core_Cell(page.bounds(for: .cropBox)), 2 + font.descender - Markup.textInset - font.leading,
                                     &frame, &fitted)
            if blood_last_trap_code() == 0, found >= 0 {
                mark.rect = CGRect(frame)
                mark.size = fitted
                mark.cells = Int(found)
                return (mark, found > 0 ? nil : 60)
            }
        }
        let height = size.height * scaleFactor
        mark.rect = convert(CGRect(x: point.x, y: point.y - height / 2, width: max(60, size.width) * scaleFactor, height: height), to: page)
        if page.rotation % 360 == 0 { mark.rect = reader.clamped(mark.rect, to: page) }
        return (mark, 60)
    }
}

extension Reader {
    static let tickStrokes = [[CGPoint(x: 0.05, y: 0.5), CGPoint(x: 0.38, y: 0.1), CGPoint(x: 0.95, y: 0.95)]]
    static let crossStrokes = [[CGPoint(x: 0.08, y: 0.08), CGPoint(x: 0.92, y: 0.92)], [CGPoint(x: 0.08, y: 0.92), CGPoint(x: 0.92, y: 0.08)]]

    @objc func tick() { use(.tick) }
    @objc func cross() { use(.cross) }
    @objc func dateTool() { use(.date) }

    // Boxes for eight or six digits get only digits, in the order this Mac writes dates.
    func today(boxes: Int) -> String {
        let format = DateFormatter()
        guard boxes == 8 || boxes == 6 else { format.dateStyle = .short; return format.string(from: Date()) }
        let order = DateFormatter.dateFormat(fromTemplate: boxes == 8 ? "ddMMyyyy" : "ddMMyy", options: 0, locale: .current) ?? "ddMMyyyy"
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = order.filter { "dMy".contains($0) }
        return format.string(from: Date())
    }
}
