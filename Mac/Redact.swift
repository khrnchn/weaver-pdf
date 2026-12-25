import PDFKit

extension PDFDocument {
    var redactedPages: [Int] {
        (0..<pageCount).filter { page(at: $0)!.annotations.contains { ($0 as? MarkAnnotation)?.mark?.kind == .redact } }
    }
}

// Redraw a page from what can be seen, so nothing under a black box is left in the file: no text, form values, comments,
// hidden layers or cut-off parts of pictures. `page` must have a document of its own, and boxes are placed from the
// corner of its crop.
private func flattened(_ page: PDFPage, boxes: [CGRect], readable: Bool) throws -> Data {
    let turn = page.rotation
    page.rotation = 0
    let crop = page.bounds(for: .cropBox)
    // 300 dots per inch, held back for very large pages.
    let scale = min(300 / 72, 6000 / max(crop.width, crop.height))
    guard let context = CGContext(data: nil, width: Int(ceil(crop.width * scale)), height: Int(ceil(crop.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FileProblem.verification }
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    context.saveGState()
    context.scaleBy(x: scale, y: scale)
    page.draw(with: .cropBox, to: context)
    context.restoreGState()
    context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
    context.setShouldAntialias(false)
    for box in boxes {
        // Whole pixels only. A blended edge could still hint at what was there.
        context.fill(CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale).insetBy(dx: -1, dy: -1).integral)
    }
    guard let image = context.makeImage() else { throw FileProblem.verification }

    func write(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        var box = crop
        guard let pdf = CGDataConsumer(data: data).flatMap({ CGContext(consumer: $0, mediaBox: &box, nil) }) else { throw FileProblem.verification }
        pdf.beginPDFPage(nil)
        pdf.draw(image, in: crop)
        pdf.endPDFPage()
        pdf.closePDF()
        return data as Data
    }
    var data = try write(image)
    // Pages of text stay exact. Photos would be huge that way.
    if data.count > 1_500_000, let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85]),
       let small = CGDataProvider(data: jpeg as CFData).flatMap({ CGImage(jpegDataProviderSource: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }) {
        let smaller = try write(small)
        if smaller.count < data.count { data = smaller }
    }
    // Read the picture back, so that what is still visible can be searched and copied.
    if readable, let copy = PDFDocument(data: data), let page = copy.page(at: 0) {
        page.rotation = turn
        if let lines = try? withExtendedLifetime(copy, { try page.readScan() }), !lines.isEmpty { data = (try? addHidden(lines, to: data)) ?? data }
    }
    guard turn != 0 else { return data }
    guard let copy = PDFDocument(data: data) else { throw FileProblem.verification }
    copy.page(at: 0)!.rotation = turn
    guard let turned = copy.dataRepresentation() else { throw FileProblem.verification }
    return turned
}

extension Plan {
    var redactions: IndexSet { IndexSet(pages.indices.filter { marks[pages[$0] / 4]?.contains { $0.kind == .redact } == true }) }

    // The pages to redraw as a file of their own, without the boxes, and where the boxes go. Nil if there are none.
    func redactionJob(_ source: PDFDocument) -> (data: Data, boxes: [[CGRect]])? {
        let rows = redactions
        guard var part = extracting(rows) else { return nil }
        // Saving a copied page moves its coordinates to start at zero, so measure from the corner of the crop.
        let crops = part.originals(in: source).map { $0.bounds(for: .cropBox) }
        guard crops.count == part.pages.count else { return nil }
        let boxes = zip(part.pages, crops).map { page, crop in
            (part.marks[page / 4] ?? []).filter { $0.kind == .redact }.map { $0.rect.offsetBy(dx: -crop.minX, dy: -crop.minY) }
        }
        for page in part.pages {
            part.marks[page / 4]?.removeAll { $0.kind == .redact }
        }
        guard let data = part.render(source)?.exportData(originals: part.originals(in: source)), let saved = PDFDocument(data: data) else { return nil }
        for (i, crop) in crops.enumerated() {
            guard let size = saved.page(at: i)?.bounds(for: .cropBox).size, abs(size.width - crop.width) < 0.5, abs(size.height - crop.height) < 0.5 else { return nil }
        }
        return (data, boxes)
    }

    static func redraw(_ job: (data: Data, boxes: [[CGRect]]), readable: Bool, step: (Int) -> Bool = { _ in true }) throws -> [Data] {
        guard let doc = PDFDocument(data: job.data), doc.pageCount == job.boxes.count else { throw FileProblem.verification }
        // A page draws nothing once its document is gone.
        return try withExtendedLifetime(doc) {
            try job.boxes.indices.map { i in
                guard step(i) else { throw CancellationError() }
                return try autoreleasepool { try flattened(doc.page(at: i)!, boxes: job.boxes[i], readable: readable) }
            }
        }
    }

    // The plan with those pages standing in for the ones that had boxes.
    func replacing(_ drawn: [Data]) -> Plan? {
        var result = self
        for (row, data) in zip(redactions, drawn) {
            guard let page = PDFDocument(data: data), page.pageCount == 1 else { return nil }
            // A rotation made in Weaver is already part of the drawing's own rotation.
            let id = pages[row] / 4
            result.pages[row] = id * 4
            result.contents[id] = page
            result.marks[id] = nil
            result.edits[id] = nil
            result.forms[id] = nil
        }
        return result
    }

    // At once, for printing and recovery copies, which need no searchable text.
    func redacted(_ source: PDFDocument) -> Plan? {
        guard !redactions.isEmpty else { return self }
        guard let job = redactionJob(source), let drawn = try? Plan.redraw(job, readable: false) else { return nil }
        return replacing(drawn)
    }
}

extension Reader {
    // Black out the selected text, or else wait for a drag.
    @objc func redact() {
        guard let words = view.currentSelection, words.string?.isEmpty == false else { use(.redact); return }
        redact([words])
        view.clearSelection()
    }

    @objc func redactMatches() { redact(matches) }

    private func redact(_ found: [PDFSelection]) {
        guard let doc = view.document else { return }
        var next = plan
        for line in found.flatMap({ $0.selectionsByLine() }) {
            for page in line.pages {
                let row = doc.index(for: page), rect = line.bounds(for: page).insetBy(dx: -1, dy: -1).intersection(page.bounds(for: .cropBox))
                guard plan.pages.indices.contains(row), !rect.isEmpty else { continue }
                let id = plan.pages[row] / 4
                if next.marks[id]?.contains(where: { $0.kind == .redact && $0.rect.contains(rect) }) != true {
                    next.marks[id, default: []].append(newMark(.redact, rect: rect))
                }
            }
        }
        if next.redactions.isEmpty { return }
        commit(next)
        refresh()
    }

    // What is on screen, if that is the plan asked for.
    func document(of plan: Plan) -> PDFDocument? {
        plan.revision == self.plan.revision && plan.pages == self.plan.pages && plan.redactions.isEmpty && self.plan.redactions.isEmpty
            ? view.document : source.flatMap(plan.render)
    }

    // Get a document ready to leave Weaver. Redacted pages are redrawn first, and `notes` tells what else to know.
    func finished(_ plan: Plan, then: @escaping (PDFDocument, Plan, String) -> Void) {
        guard let source, progressSheet == nil else { return }
        guard !plan.redactions.isEmpty else {
            if let doc = document(of: plan) { then(doc, plan, "") } else { NSAlert(error: FileProblem.verification).runModal() }
            return
        }
        let hidden = coveredWords(plan)
        guard let job = plan.redactionJob(source) else { NSAlert(error: FileProblem.verification).runModal(); return }
        let (label, bar) = openProgress()
        bar.maxValue = Double(job.boxes.count)
        let sheet = progressSheet
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try Plan.redraw(job, readable: true) { step in
                    DispatchQueue.main.sync {
                        label.stringValue = "Redacting page \(step + 1) of \(job.boxes.count)"
                        bar.doubleValue = Double(step)
                        return self.progressSheet === sheet
                    }
                }
            }
            DispatchQueue.main.async {
                guard self.progressSheet === sheet else { return }
                self.cancelProgress()
                guard case let .success(drawn) = result, let done = plan.replacing(drawn), let doc = done.render(source) else {
                    NSAlert(error: FileProblem.verification).runModal()
                    return
                }
                let count = drawn.count
                let left = doc.places(of: hidden)
                then(doc, done, "\(count) redacted page\(count == 1 ? " is" : "s are") now a picture, with nothing left under the black boxes."
                     + (left.isEmpty ? "" : "\nStill in this file: " + left.prefix(3).joined(separator: ", ") + (left.count > 3 ? " and \(left.count - 3) more" : "") + "."))
            }
        }
    }

    // What the boxes hide, to look for elsewhere in the file.
    func coveredWords(_ plan: Plan) -> [String] {
        guard let source else { return [] }
        var words = [String]()
        for row in plan.redactions {
            guard let page = plan.sourcePage(row, in: source) else { continue }
            for mark in plan.marks[plan.pages[row] / 4] ?? [] where mark.kind == .redact {
                words += (page.selection(for: mark.rect)?.string ?? "").components(separatedBy: .newlines)
                words += page.annotations.filter { $0.bounds.intersects(mark.rect) }.flatMap { [$0.widgetStringValue, $0.contents].compactMap { $0 } }
            }
        }
        // Short scraps would match everywhere.
        return Array(Set(words.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 4 })).sorted()
    }
}

extension PDFDocument {
    func places(of words: [String]) -> [String] {
        guard !words.isEmpty else { return [] }
        let pages = (0..<pageCount).map { i in
            ([page(at: i)?.string ?? ""] + (page(at: i)?.annotations ?? []).flatMap { [$0.widgetStringValue, $0.contents].compactMap { $0 } }).joined(separator: "\n")
        }
        var labels = [String]()
        func read(_ item: PDFOutline) {
            for i in 0..<item.numberOfChildren { if let child = item.child(at: i) { labels.append(child.label ?? ""); read(child) } }
        }
        if let outlineRoot { read(outlineRoot) }
        let about = (documentAttributes ?? [:]).values.flatMap { ($0 as? [String]) ?? [$0 as? String ?? ""] }
        return words.flatMap { word -> [String] in
            func has(_ text: String) -> Bool { text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            var found = pages.indices.filter { has(pages[$0]) }.map { "“\(word)” on page \($0 + 1)" }
            if labels.contains(where: has) { found.append("“\(word)” in the bookmarks") }
            if about.contains(where: has) { found.append("“\(word)” in the title or other details") }
            return found
        }
    }
}
