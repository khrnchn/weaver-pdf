import PDFKit

extension Reader {
    func compressTest() {
        for (typed, bytes) in [("Under 5 MB", 5_000_000), ("2.5", 2_500_000), ("500 kb", 500_000), ("Balanced", nil), ("0", nil), ("-3 MB", nil), ("abc", nil)] as [(String, Int?)] {
            check(sizeLimit(typed) == bytes, "\(typed) means \(sizeLimit(typed) ?? -1) bytes")
        }
        // Grainy paper with small print, 300 dots per inch.
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2550, pixelsHigh: 3300, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        var seed: UInt32 = 5
        for i in 0..<(image.bytesPerRow * 3300) {
            seed = seed &* 1664525 &+ 1013904223
            image.bitmapData![i] = i % 4 == 3 ? 255 : 235 + UInt8(seed >> 28)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        for i in 0..<30 {
            ("Clause \(i). Payable by Friday, RM 1,250.00" as NSString).draw(at: NSPoint(x: 250, y: 3000 - i * 52), withAttributes: [.font: NSFont(name: "Times New Roman", size: 42)!])
        }
        NSGraphicsContext.restoreGraphicsState()
        let picture = NSImage(size: NSSize(width: 612, height: 792))
        picture.addRepresentation(image)
        let made = PDFDocument(data: plainForm())!
        made.insert(PDFPage(image: picture)!, at: 1)
        let original = made.exportData()!
        let source = PDFDocument(data: original)!
        load(source, URL(fileURLWithPath: "Letter.pdf"))
        let agree = view.document!.page(at: 0)!.annotations.first { $0.fieldName == "Agree" }!
        agree.buttonWidgetState = .onState
        captureForms()

        var result: Result<Compressed, Error>?
        func run(_ limit: Int?) {
            result = nil
            compress(limit) { result = $0 }
            check(progressSheet != nil, "no progress is shown")
        }
        func finish() {
            let end = Date().addingTimeInterval(15)
            while result == nil, Date() < end { settle(0.02) }
            check(progressSheet == nil && window.attachedSheet == nil, "the progress sheet stayed open")
        }
        let revision = plan.revision
        var sizes = [Int]()
        for limit in [nil, original.count / 3, original.count / 8] as [Int?] {
            run(limit)
            finish()
            guard case let .success(done)? = result else { check(false, "limit \(limit ?? 0) of \(original.count): \(String(describing: result))"); return }
            check(done.output.data.count <= limit ?? original.count, "\(done.output.data.count) is over \(limit ?? original.count)")
            let saved = PDFDocument(data: done.output.data)!
            check(saved.pageCount == 2 && saved.page(at: 0)!.string == source.page(at: 0)!.string, "text changed at \(limit ?? 0)")
            check(saved.page(at: 0)!.annotations.first { $0.fieldName == "Agree" }?.buttonWidgetState == .onState, "the ticked box was lost at \(limit ?? 0)")
            sizes.append(done.output.data.count)
            if limit == original.count / 8 {
                check(done.page == 1, "the comparison shows page \(done.page + 1), not the scan")
                let panel = comparison(done)
                check(panel.subviews.compactMap { ($0 as? NSImageView)?.image }.count == 2, "the comparison lacks a picture")
                if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
                    let rep = panel.bitmapImageRepForCachingDisplay(in: panel.bounds)!
                    panel.cacheDisplay(in: panel.bounds, to: rep)
                    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/comparison.png"))
                    try! done.output.data.write(to: URL(fileURLWithPath: ".build/Weaver-Compress-Check.pdf"))
                }
            }
        }
        check(sizes[2] < sizes[1], "a tighter limit gave \(sizes)")

        run(20_000)
        finish()
        guard case let .failure(FileProblem.tooLarge(smallest))? = result else { check(false, "an impossible limit gave \(String(describing: result))"); return }
        check(smallest > 20_000 && smallest < sizes[1], "the smallest readable size is \(smallest)")

        run(original.count + 1_000_000)
        finish()
        if case let .success(done)? = result { check(done.output.originalSize == nil, "a file that already fits was degraded") } else { check(false, "a file that fits was refused") }

        run(20_000)
        cancelProgress()
        settle(1)
        check(result == nil && window.attachedSheet == nil, "Cancel still produced \(String(describing: result))")
        check(plan.revision == revision, "compressing changed the document")
        print("PASS: compression meets a size limit or says why not, keeps text and form choices, and can be cancelled")
    }
}
