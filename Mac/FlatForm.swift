import PDFKit

// Lines a page draws, used to place text on forms that have no real fields.
struct PageRules {
    struct Edge { var at: CGFloat; var from: CGFloat; var to: CGFloat }
    var level = [Edge]()      // Horizontal, at a height.
    var upright = [Edge]()    // Vertical, at a distance from the left.

    enum Spot: Equatable {
        case line(CGFloat)
        case box(CGRect)
        case boxes([CGRect])  // Equal character boxes, from the one under the pointer to the last.
    }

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

    func spot(at p: CGPoint) -> Spot? {
        let rows = level.filter { $0.from - 1 <= p.x && $0.to + 1 >= p.x }.map(\.at)
        let floor = rows.filter { $0 <= p.y }.max(), roof = rows.filter { $0 > p.y }.min()
        if let floor, let roof, roof - floor < 60 {
            // Neighboring boxes each draw the wall they share, so merge walls that nearly touch.
            var walls = [CGFloat]()
            for x in upright.filter({ $0.from <= floor + 2 && $0.to >= roof - 2 }).map(\.at).sorted() where x - (walls.last ?? -9) > 2 { walls.append(x) }
            if let i = walls.lastIndex(where: { $0 <= p.x }), i + 1 < walls.count {
                let width = walls[i + 1] - walls[i]
                func fits(_ k: Int) -> Bool {
                    walls.indices.contains(k) && walls.indices.contains(k + 1) && abs(walls[k + 1] - walls[k] - width) < width * 0.12
                }
                var first = i, last = i
                while fits(first - 1) { first -= 1 }
                while fits(last + 1) { last += 1 }
                let boxes = (i...last).map { CGRect(x: walls[$0], y: floor, width: walls[$0 + 1] - walls[$0], height: roof - floor) }
                if last - first >= 2, width < 45, width < (roof - floor) * 2 { return .boxes(boxes) }
                return .box(boxes[0])
            }
        }
        // Allow a click just below the rule, and up to a line of text above it.
        let near = level.filter { $0.to - $0.from > 20 && $0.from - 2 <= p.x && $0.to + 2 >= p.x && p.y - $0.at > -4 && p.y - $0.at < 22 }
        return near.min { abs($0.at - p.y) < abs($1.at - p.y) }.map { .line($0.at) }
    }
}

extension DocumentView {
    // Lines are read in the page's own coordinates, so a turned page gets plain placement.
    func spot(at point: NSPoint, on page: PDFPage) -> PageRules.Spot? {
        guard page.rotation % 360 == 0, let reader, let source = reader.source, let document,
              let origin = reader.plan.sourcePage(document.index(for: page), in: source) else { return nil }
        if rules?.page !== origin {
            let single = PDFDocument()
            _ = origin.annotations.count
            if let copy = origin.copy() as? PDFPage { single.insert(copy, at: 0) }
            let scan = single.dataRepresentation().flatMap { try? PageFile($0) }.flatMap { try? PageTextScan($0) }
            rules = (origin, scan?.rules ?? PageRules())
        }
        return rules!.rules.spot(at: convert(point, to: page))
    }

    // Put a one-line text mark where the page asks for it. Returns the mark, and the width it may not shrink below.
    func placed(_ mark: Markup, at point: NSPoint, on page: PDFPage) -> (Markup, CGFloat?) {
        guard let reader else { return (mark, 60) }
        var mark = mark
        let size = mark.textSize(width: 100_000)
        let p = convert(point, to: page)
        let font = mark.attributes()[.font] as! NSFont
        switch spot(at: point, on: page) {
        case let .boxes(boxes)?:
            mark.cells = boxes.count
            mark.rect = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            mark.size = min(mark.size, (boxes[0].height * 0.75).rounded(), (boxes[0].width * 1.2).rounded())
            return (mark, nil)
        case let .box(box)? where box.height < 40 && box.width > size.height:
            mark.rect = CGRect(x: max(p.x, box.minX + 2), y: box.midY - size.height / 2, width: max(60, size.width), height: size.height)
        case let .line(y)?:
            mark.rect = CGRect(x: p.x, y: y + 2 + font.descender - Markup.textInset - font.leading, width: max(60, size.width), height: size.height)
        default:
            let height = size.height * scaleFactor
            mark.rect = convert(CGRect(x: point.x, y: point.y - height / 2, width: max(60, size.width) * scaleFactor, height: height), to: page)
        }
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
