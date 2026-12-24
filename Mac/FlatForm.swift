import PDFKit

// Lines a page draws, used to place text on forms that have no real fields.
struct PageRules {
    typealias Edge = core_Edge
    var level = [Edge]()      // Horizontal, at a height.
    var upright = [Edge]()    // Vertical, at a distance from the left.

    mutating func add(_ a: CGPoint, _ b: CGPoint) {
        if abs(a.y - b.y) < 0.5 { level.append(Edge(at: (a.y + b.y) / 2, from: min(a.x, b.x), to: max(a.x, b.x))) }
        else if abs(a.x - b.x) < 0.5 { upright.append(Edge(at: (a.x + b.x) / 2, from: min(a.y, b.y), to: max(a.y, b.y))) }
    }

    mutating func add(_ rect: CGRect) {
        let r = rect.standardized
        // A thin filled rectangle is how many apps draw a rule.
        if r.height < 3 { add(CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY)); return }
        if r.width < 3 { add(CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY)); return }
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        for i in 0..<4 { add(corners[i], corners[(i + 1) % 4]) }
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
            let scan = single.dataRepresentation().flatMap { try? PageFile($0) }.flatMap { try? PageTextScan($0) }
            rules = (origin, scan?.rules ?? PageRules())
        }
        return rules!.rules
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
