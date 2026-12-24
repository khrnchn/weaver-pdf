import PDFKit

extension Reader {
    func scanTest() {
        // A picture of text, as a scanner would make it.
        func scan(_ lines: [String]) -> PDFPage {
            let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1224, pixelsHigh: 1584, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 1224, height: 1584).fill()
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: NSPoint(x: 144, y: 1300 - i * 100), withAttributes: [.font: NSFont(name: "Helvetica", size: 36)!, .foregroundColor: NSColor.black])
            }
            NSGraphicsContext.restoreGraphicsState()
            let picture = NSImage(size: NSSize(width: 612, height: 792))
            picture.addRepresentation(image)
            return PDFPage(image: picture)!
        }
        let made = PDFDocument(data: plainPDF(invoice))!
        made.insert(scan(["Resit rasmi untuk Siti Aminah", "Jumlah RM 1,250.00"]), at: 1)
        made.insert(scan([]), at: 2)
        made.insert(scan(["Turned page"]), at: 3)
        made.page(at: 3)!.rotation = 90
        let source = PDFDocument(data: made.dataRepresentation()!)!
        load(source, URL(fileURLWithPath: "Scan.pdf"))
        change(.rotate)
        func finish() {
            // macOS prepares its text model the first time each build reads a scan, which can take a minute.
            let limit = Date().addingTimeInterval(120)
            while progressSheet != nil, Date() < limit { settle(0.02) }
            check(progressSheet == nil, "reading the scans did not finish")
        }
        let before = plan.revision, steps = history.count
        recognize()
        check(progressSheet != nil && window.attachedSheet === progressSheet, "no progress is shown")
        cancelProgress()
        settle(0.5)
        check(progressSheet == nil && window.attachedSheet == nil && plan.revision == before, "Cancel left something behind")

        recognize()
        capture("scan-progress")
        finish()
        check(history.count == steps + 1, "reading scans took \(history.count - steps) undo steps")
        // PDFKit also reads scans, but only ones that were on screen, so the page in view may have text already.
        check(plan.contents[3] != nil && plan.contents[0] == nil && plan.contents[2] == nil, "text was added to pages \(plan.contents.keys.sorted())")
        let saved = PDFDocument(data: try! PDFOutput(view.document!, originals: plan.originals(in: source)).data)!
        let text = (0..<4).map { saved.page(at: $0)!.string ?? "" }
        check(text[1].contains("Resit rasmi untuk Siti Aminah") && text[1].contains("Jumlah RM 1,250.00"), "the scan reads \(text[1])")
        check(text[3].contains("Turned page"), "the turned scan reads \(text[3])")
        check(text[0] == source.page(at: 0)!.string, "a page with real text changed")
        for row in [1, 3] { check(saved.page(at: row)!.changedRows(from: source.page(at: row)!) == nil, "the added text is visible") }
        for (row, word, place) in [(1, "Siti", CGRect(x: 72, y: 645, width: 260, height: 32)), (3, "Turned", CGRect(x: 72, y: 645, width: 65, height: 32))] {
            let found = saved.findString(word, withOptions: []).first { $0.pages.first === saved.page(at: row) }
            let box = found?.bounds(for: saved.page(at: row)!) ?? .zero
            check(!box.isEmpty && place.insetBy(dx: -4, dy: -4).contains(box), "\(word) is at \(box)")
        }
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! PDFOutput(view.document!).data.write(to: URL(fileURLWithPath: ".build/Weaver-Scan-Check.pdf"))
        }
        while !history.isEmpty { undo() }
        check(plan.contents.isEmpty, "undo kept the added text")
        print("PASS: scans become searchable in place, turned pages included, with Cancel and one undo step")
    }
}
