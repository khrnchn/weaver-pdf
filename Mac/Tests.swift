import PDFKit

func samplePDF(_ titles: [String]) -> PDFDocument {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 500, height: 680)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    for title in titles {
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (title as NSString).draw(at: NSPoint(x: 42, y: 570),
            withAttributes: [.font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
    }
    context.closePDF()
    return PDFDocument(data: data as Data)!
}

extension Reader {
    func settle(_ seconds: Double = 0.08) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func checkSearch(_ query: String, count: Int) {
        resetSearch()
        search.stringValue = query
        runSearch()
        let deadline = Date().addingTimeInterval(3)
        while (searching || pendingQuery != nil) && Date() < deadline { settle(0.01) }
        precondition(!searching && matches.count == count, "Search failed for \(query)")
    }

    func key(_ key: String, code: UInt16, modifiers: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: key,
                         charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
    }

    func uiTest() {
        window.makeKeyAndOrderFront(nil)
        precondition(buttons.values.allSatisfy { $0.accessibilityLabel()?.isEmpty == false })
        precondition(!available(#selector(rotate)) && !available(#selector(find)))
        for loaded in [false, true] {
            if loaded {
                let pdf = samplePDF(["Chapter One", "Chapter Two", "Appendix"])
                load(pdf, URL(fileURLWithPath: "Sample.pdf"))
                precondition(NSApp.mainMenu!.performKeyEquivalent(with: key("f", code: 3)))
                precondition(finding && search.currentEditor() != nil)
                checkSearch("absent", count: 0)
                checkSearch("chapter", count: 2)
                previousMatch()
                precondition(match == 1)
                nextMatch()
                precondition(match == 0)
            }
            for mode in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: mode)
                for width in [500, 580, 729, 730, 800, 879, 880, 1040] {
                    window.setContentSize(NSSize(width: width, height: width == 500 ? 380 : 650))
                    root.layoutSubtreeIfNeeded()
                    precondition(root.bounds.contains(welcome.frame) || loaded)
                    if loaded {
                        precondition(view.bounds.width >= 370 && !bar.isHidden)
                        for row in [bar, findBar] {
                            let visible = row.subviews.filter { !$0.isHidden }
                            for (i, item) in visible.enumerated() {
                                precondition(row.bounds.contains(item.frame))
                                precondition(!visible.prefix(i).contains { $0.frame.intersects(item.frame) })
                            }
                        }
                    }
                    if [500, 1040].contains(width), ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
                        settle(0.3)
                        window.displayIfNeeded()
                        let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
                        root.cacheDisplay(in: root.bounds, to: rep)
                        let url = URL(fileURLWithPath: ".build/\(loaded)-\(mode.rawValue)-\(width).png")
                        try! rep.representation(using: .png, properties: [:])!.write(to: url)
                    }
                }
            }
        }
        search.currentEditor()!.keyDown(with: key("\u{1b}", code: 53, modifiers: []))
        precondition(!finding)
        precondition(NSApp.mainMenu!.performKeyEquivalent(with: key("l", code: 37)))
        precondition(pageField.currentEditor() != nil)
        pageField.stringValue = "2"
        jump()
        settle()
        precondition(index == 1)
        firstPage()
        settle()
        precondition(index == 0)
        toggleRail()
        root.layoutSubtreeIfNeeded()
        precondition(railBox.isHidden && view.frame.minX == 0)
        toggleRail()
        print("PASS: search, wraparound, page jump and rail toggle")
        view.keyDown(with: key("\u{f703}", code: 124, modifiers: []))
        settle()
        precondition(index == 1)
        view.keyDown(with: key("\u{f702}", code: 123, modifiers: []))
        settle()
        precondition(index == 0)
        precondition(NSApp.mainMenu!.performKeyEquivalent(with: key("r", code: 15)))
        precondition(plan.pages == [1,4,8] && window.isDocumentEdited)
        precondition(NSApp.mainMenu!.performKeyEquivalent(with: key("z", code: 6)))
        precondition(!window.isDocumentEdited)
        print("PASS: accessible icon labels, keyboard shortcuts, focus, Escape and clean revision")
        precondition(plan.pages == [0,4,8])
        redo()
        precondition(plan.pages == [1,4,8])
        let extra = samplePDF(["Fourth", "Fifth"])
        var combined = plan
        precondition(combined.append(extra))
        precondition(combined.apply(.earlier, at: 3))
        commit(combined)
        precondition(plan.pages == [1,4,12,8,16])
        undo()
        precondition(plan.pages == [1,4,8])
        redo()
        precondition(plan.pages == [1,4,12,8,16])
        rail.table.selectRowIndexes(IndexSet([0,2,4]), byExtendingSelection: false)
        let extracted = plan.extracting(rail.selection)!.render(source!)!
        let check = PDFDocument(data: extracted.dataRepresentation()!)!
        precondition(check.pageCount == 3 && check.page(at: 0)?.rotation == 90)
        precondition(check.page(at: 1)?.string?.contains("Fourth") == true)
        precondition(check.page(at: 2)?.string?.contains("Fifth") == true)
        precondition(source!.pageCount == 3 && extra.pageCount == 2)
        precondition(source!.page(at: 0)!.rotation == 0 && plan.extracting(IndexSet(integer: 8)) == nil)
        print("PASS: combined history, ordered selection, extraction, reopen and source isolation")
        load(samplePDF(["Weaver annotation check", "Second page"]), URL(fileURLWithPath: "Markup.pdf"))
        let selection = view.document!.findString("Weaver", withOptions: []).first!
        view.setCurrentSelection(selection, animate: false)
        highlight()
        beginPlacement(.note("Review this"))
        place(on: view.document!.page(at: 0)!, at: CGPoint(x: 425, y: 580))
        let stroke = [CGPoint(x: 0.1, y: 0.3), CGPoint(x: 0.25, y: 0.8), CGPoint(x: 0.5, y: 0.1),
                      CGPoint(x: 0.7, y: 0.6), CGPoint(x: 0.9, y: 0.4)]
        beginPlacement(.signature([stroke]))
        place(on: view.document!.page(at: 0)!, at: CGPoint(x: 180, y: 420))
        undo()
        precondition(view.document!.page(at: 0)!.annotations.filter { $0.type != "Popup" }.count == 2)
        redo()
        later()
        let marked = plan.extracting(IndexSet(integer: 1))!.render(source!)!
        let bytes = marked.dataRepresentation()!
        let reopened = PDFDocument(data: bytes)!
        let annotations = reopened.page(at: 0)!.annotations.filter { $0.type != "Popup" }
        precondition(annotations.count == 3 && annotations.contains { $0.contents == "Review this" })
        precondition(annotations.contains { $0.type == "Ink" } && annotations.contains { $0.type == "Highlight" })
        precondition(source!.page(at: 0)!.annotations.isEmpty)
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! bytes.write(to: URL(fileURLWithPath: ".build/Weaver-Markup-Check.pdf"))
        }
        print("PASS: highlight, note, ink, history, reorder and extracted markup round trip")
        print("PASS: window layout, appearance modes, rotate, undo and redo")
    }
}

func utilityTests() throws {
    let directory = URL(fileURLWithPath: ".build").appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let image = directory.appendingPathComponent("scan.png")
    let output = directory.appendingPathComponent("output.pdf")
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1800, pixelsHigh: 2400,
                               bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 450, height: 600)
    var seed: UInt32 = 9
    for i in 0..<(rep.bytesPerRow * rep.pixelsHigh) {
        seed = 1664525 &* seed &+ 1013904223
        rep.bitmapData![i] = UInt8(seed >> 24)
    }
    try rep.representation(using: .png, properties: [:])!.write(to: image)
    let photos = try imagesToPDF([image])
    let mixed = samplePDF(["Searchable title"])
    let imported = try PDFOutput(photos)
    precondition(imported.pages == 1)
    // Draw the raw bitmap directly into a small page to simulate a high-DPI scan.
    let scannedData = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 270, height: 360)
    let cg = CGContext(consumer: CGDataConsumer(data: scannedData)!, mediaBox: &box, nil)!
    cg.beginPDFPage(nil)
    cg.draw(rep.cgImage!, in: box)
    cg.endPDFPage()
    cg.closePDF()
    let scan = PDFDocument(data: scannedData as Data)!
    mixed.insert(scan.page(at: 0)!.copy() as! PDFPage, at: 1)
    let uncompressed = try PDFOutput(mixed)
    try uncompressed.write(to: output)
    do {
        try uncompressed.write(to: output)
        preconditionFailure("Replaced existing output")
    } catch FileProblem.invalidOutput {}
    let original = try Data(contentsOf: output)
    precondition(original == uncompressed.data)
    do {
        let compressed = try PDFOutput(PDFDocument(data: original)!, compress: true)
        let verified = PDFDocument(data: compressed.data)!
        precondition(verified.pageCount == 2 && verified.page(at: 0)!.string!.contains("Searchable title"))
        precondition(verified.page(at: 1)!.thumbnail(of: NSSize(width: 80, height: 80), for: .mediaBox).isValid)
        print("PASS: readable compressed output, \(compressed.summary)")
    } catch FileProblem.noSavings {
        print("PASS: refused larger compressed output, no reduction for this image")
    }
    print("PASS: image import and overwrite guard")
    let target = directory.appendingPathComponent("extracted.pdf")
    let args = ["extract", "--output", target.path, "--pages", "1", output.path]
    _ = try Operation(args).run()
    precondition(PDFDocument(url: target)?.pageCount == 1)
    for invalid in [args, ["extract", "--output", directory.appendingPathComponent("bad.pdf").path,
                          "--pages", "0", output.path], ["combine", output.path]] {
        do {
            _ = try Operation(invalid).run()
            preconditionFailure("Invalid CLI input accepted")
        } catch {}
    }
    func call(_ name: String) -> Bool {
        let request = """
        {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"weaver_pdf","arguments":{"operation":"rotate","inputs":["extracted.pdf"],"pages":[1],"output":"\(name)"}}}
        """
        let reply = LocalServer.respond(request, directory: directory)!
        let result = reply["result"] as! LocalServer.JSON
        return result["isError"] as? Bool != true
    }
    precondition(call("rotated.pdf") && !call("rotated.pdf") && !call("../outside.pdf"))
    let rotated = PDFDocument(url: directory.appendingPathComponent("rotated.pdf"))!
    precondition(rotated.page(at: 0)!.rotation == 90)
    print("PASS: CLI and MCP operations, invalid pages, path limits and existing outputs")
}
