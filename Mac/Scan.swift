import PDFKit
import Vision

struct ScanLine {
    var text: String
    var start: CGPoint    // Bottom left and right corners and the height, in page coordinates.
    var end: CGPoint
    var height: CGFloat
}

extension PDFPage {
    // Call this on a page nothing else is using, since it turns the page and draws off the main thread.
    // Vision skips sideways text, so an empty result is tried in the other directions.
    func readScan() throws -> [ScanLine] {
        let upright = try readUpright()
        if !upright.lines.isEmpty { return upright.lines }
        var best = upright
        for _ in 0..<3 {
            rotation = (rotation + 90) % 360
            let next = try readUpright()
            if next.score > best.score { best = next }
        }
        return best.lines
    }

    private func readUpright() throws -> (lines: [ScanLine], score: Float) {
        let box = bounds(for: .cropBox), turned = rotation % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        // About 200 dots per inch, held back for very large pages.
        let scale = min(200 / 72, 5000 / max(size.width, size.height))
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            throw FileProblem.verification
        }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        displaysAnnotations = false
        draw(with: .cropBox, to: context)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Correction swaps names and Malay words for English ones.
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: context.makeImage()!).perform([request])
        let back = transform(for: .cropBox).inverted()
        var score: Float = 0
        let lines = (request.results ?? []).compactMap { found -> ScanLine? in
            guard let best = found.topCandidates(1).first else { return nil }
            score += best.confidence * Float(best.string.count)
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height).applying(back) }
            let start = place(found.bottomLeft), end = place(found.bottomRight), top = place(found.topLeft)
            return ScanLine(text: best.string, start: start, end: end, height: hypot(top.x - start.x, top.y - start.y))
        }
        return (lines, score)
    }
}

// Lay invisible text over a one-page file, so it can be searched and copied but looks the same.
func addHidden(_ lines: [ScanLine], to page: Data) throws -> Data {
    let font = [NSAttributedString.Key.font: NSFont(name: "Helvetica", size: 100)!]
    var text = Data()
    let placed = lines.map { line in
        // The standard font covers Western European letters only.
        let bytes = line.text.data(using: .windowsCP1252, allowLossyConversion: true) ?? Data()
        text += bytes
        return core_state_ScanLine(x: line.start.x, y: line.start.y, to_x: line.end.x, to_y: line.end.y, height: line.height,
                                   natural: (line.text as NSString).size(withAttributes: font).width / 100, count: UInt64(bytes.count))
    }
    var count: UInt64 = 0
    let bytes = page.withUnsafeBytes { page in
        text.withUnsafeBytes { text in
            weaver_scan(page.bindMemory(to: UInt8.self).baseAddress, page.count, text.bindMemory(to: UInt8.self).baseAddress, text.count,
                        placed, placed.count, &count)
        }
    }
    guard blood_last_trap_code() == 0, let bytes else { throw FileProblem.verification }
    return Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
}

extension Reader {
    // One page at a time. The sheet blocks edits meanwhile, and closing it stops the work.
    @objc func recognize() {
        view.finishEditing()
        guard available(#selector(recognize)), progressSheet == nil, let source else { return }
        let rows = plan.pages.indices
        let (label, bar) = openProgress()
        bar.maxValue = Double(rows.count)
        let sheet = progressSheet

        var next = plan
        var failed = [Int]()
        func read(_ step: Int) {
            guard progressSheet === sheet else { return }
            guard step < rows.count else {
                cancelProgress()
                let found = next.contents != plan.contents
                if found { commit(next) }
                if !failed.isEmpty { warn("Could not add text to page \(failed.map(String.init).joined(separator: ", ")).") }
                else if !found { warn("Found no scanned text to add. Pages that already have text were left alone.") }
                return
            }
            let row = rows[step], turn = Int(plan.pages[row] % 4) * 90
            label.stringValue = "Reading page \(row + 1) of \(rows.count)"
            bar.doubleValue = Double(step)
            // The reader gets its own copy of the page.
            let single = PDFDocument()
            let page = plan.sourcePage(row, in: source)
            _ = page?.annotations.count
            if let copy = page?.copy() as? PDFPage { single.insert(copy, at: 0) }
            let data = single.dataRepresentation()
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { () throws -> Data? in
                    guard let data, let alone = PDFDocument(data: data), let page = alone.page(at: 0) else { throw FileProblem.verification }
                    // Ask this fresh copy. PDFKit reports its own reading of a scan once the page has been on screen.
                    guard (page.string ?? "").allSatisfy(\.isWhitespace) else { return nil }
                    page.rotation = (page.rotation + turn) % 360
                    let lines = try withExtendedLifetime(alone) { try page.readScan() }
                    if lines.isEmpty { return nil }
                    return try addHidden(lines, to: data)
                }
                DispatchQueue.main.async {
                    if case let .success(data) = result {
                        if let data {
                            if let made = PDFDocument(data: data), made.pageCount == 1 { next.contents[next.pages[row] / 4] = made } else { failed.append(row + 1) }
                        }
                    } else { failed.append(row + 1) }
                    read(step + 1)
                }
            }
        }
        read(0)
    }

    func openProgress() -> (NSTextField, NSProgressIndicator) {
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 118), styleMask: .titled, backing: .buffered, defer: false)
        let label = NSTextField(labelWithString: "")
        label.frame = NSRect(x: 20, y: 82, width: 300, height: 18)
        let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 54, width: 300, height: 20))
        bar.isIndeterminate = false
        bar.setAccessibilityLabel("Progress")
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelProgress))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 230, y: 12, width: 96, height: 32)
        [label, bar, cancel].forEach { sheet.contentView!.addSubview($0) }
        progressSheet = sheet
        window.beginSheet(sheet)
        refresh()
        return (label, bar)
    }

    @objc func cancelProgress() {
        guard let sheet = progressSheet else { return }
        progressSheet = nil
        window.endSheet(sheet)
        sheet.orderOut(nil)
        refresh()
    }
}
