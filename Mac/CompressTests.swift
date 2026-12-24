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

        // Two fonts share one embedded file, and each knows the text of one page. The filter merges them and keeps one map.
        let words = samplePDF(["ABCDEF", ""])
        words.insert(PDFPage(image: picture)!, at: 2)
        var file = try! PageFile(words.exportData()!)
        let descriptor = file.objects.values.compactMap { $0.head.dict?["FontDescriptor"] }.first!
        let next = file.objects.keys.max()! + 1
        func node(_ text: String) -> PDFNode { var lexer = PDFLexer(bytes: Array(text.utf8)); return lexer.next()! }
        file.objects[next] = .init(head: node("<</Type/Font/Subtype/CIDFontType2/BaseFont/ABCDEF+Shared/CIDToGIDMap/Identity/DW 700" +
            "/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/FontDescriptor \(descriptor.source)>>"))
        for (i, page) in file.pages().prefix(2).enumerated() {
            let codes = [1, 2, 3].map { $0 + i * 3 }, first = next + 1 + i * 3
            let map = codes.map { String(format: "1 beginbfchar\n<%04X> <%04X>\nendbfchar\n", $0, 64 + $0) }.joined()
            file.objects[first] = .init(head: node("<</Type/Font/Subtype/Type0/BaseFont/ABCDEF+Shared/Encoding/Identity-H/DescendantFonts[\(next) 0 R]/ToUnicode \(first + 1) 0 R>>"))
            file.objects[first + 1] = .init(head: .dict([:]), stream: Array(("/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CMapName /Test def\n/CMapType 2 def\n" +
                "1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n\(map)endcmap\nend\nend").utf8))
            file.objects[first + 2] = .init(head: .dict([:]), stream: Array("BT /F1 26 Tf 42 570 Td <\(codes.map { String(format: "%04X", $0) }.joined())> Tj ET".utf8))
            var entries = file.objects[page]!.head.dict!
            entries["Resources"] = node("<</Font<</F1 \(first) 0 R>>>>")
            entries["Contents"] = .ref(first + 2)
            file.objects[page]!.head = .dict(entries)
        }
        var bytes = Data("%PDF-1.7\n".utf8), table = ""
        let last = file.objects.keys.max()!
        for number in 1...last {
            let object = file.objects[number]
            table += String(format: "%010d 00000 n \n", object == nil ? 0 : bytes.count)
            guard let object else { continue }
            var head = object.head
            if let stream = object.stream { head = .dict(head.dict!.merging(["Length": .number(Double(stream.count))]) { $1 }) }
            bytes += Data("\(number) 0 obj\n\(head.source)\n".utf8)
            if let stream = object.stream { bytes += Data("stream\n".utf8) + stream + Data("\nendstream\n".utf8) }
            bytes += Data("endobj\n".utf8)
        }
        let start = bytes.count
        bytes += Data("xref\n0 \(last + 1)\n0000000000 65535 f \n\(table)trailer\n<</Size \(last + 1)/Root \(file.root) 0 R>>\nstartxref\n\(start)\n%%EOF\n".utf8)
        let shared = PDFDocument(data: bytes)!
        check(shared.page(at: 0)!.string == "ABC" && shared.page(at: 1)!.string == "DEF", "the test file reads \(shared.string ?? "nothing")")
        load(shared, URL(fileURLWithPath: "Shared.pdf"))
        run(bytes.count / 3)
        finish()
        if case let .success(done)? = result {
            let saved = PDFDocument(data: done.output.data)!
            let read = (0..<2).map { saved.page(at: $0)!.string!.filter { !$0.isWhitespace } }
            check(read == ["ABC", "DEF"], "compressing kept only \(read)")
        } else { check(false, "a file with a shared font was refused: \(String(describing: result))") }

        // Text alone does not get smaller. The message gives the size on disk, which a new export can exceed.
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent("Weaver-\(UUID()).pdf")
        try! samplePDF(["Only text"]).exportData()!.write(to: plain)
        defer { try? FileManager.default.removeItem(at: plain) }
        let size = try! Data(contentsOf: plain).count
        load(PDFDocument(url: plain)!, plain)
        run(1000)
        finish()
        if case let .failure(FileProblem.noSavings(bytes))? = result { check(bytes == size, "the message says \(bytes) of \(size) bytes") }
        else { check(false, "a file that cannot shrink gave \(String(describing: result))") }
        print("PASS: compression meets a size limit or says why not, keeps text and form choices, and can be cancelled")
    }
}
