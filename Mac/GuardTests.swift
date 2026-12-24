import PDFKit

private func picture(_ width: Int, _ height: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(.black)
    context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 4))
    return context.makeImage()!
}

private func write(_ images: [(CGImage, [CFString: Any])], _ type: String, to url: URL) {
    let file = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, images.count, nil)!
    for (image, details) in images { CGImageDestinationAddImage(file, image, details as CFDictionary) }
    precondition(CGImageDestinationFinalize(file))
}

func imageTests() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let fax = folder.appendingPathComponent("fax.tiff"), photo = folder.appendingPathComponent("photo.jpg"), scan = folder.appendingPathComponent("scan.png")
    write([(picture(200, 400), [:]), (picture(300, 400), [:]), (picture(400, 250), [:])], "public.tiff", to: fax)
    // Orientation 6 is a phone held upright.
    write([(picture(4032, 3024), [kCGImagePropertyOrientation: 6])], "public.jpeg", to: photo)
    // A3 at 300 dots per inch. A real print size must survive.
    write([(picture(3508, 4961), [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300])], "public.png", to: scan)

    let pages = try imagesToPDF([fax, photo, scan])
    let sizes = (0..<pages.pageCount).map { pages.page(at: $0)!.bounds(for: .mediaBox).size }
    check(sizes.count == 5, "3 TIFF pages, a photo and a scan made \(sizes.count) pages")
    check(sizes[0].width == 200 && sizes[1].width == 300 && sizes[2].width == 400, "TIFF pages are \(sizes[0...2])")
    check(sizes[3].width < sizes[3].height && sizes[3].width <= 613 && sizes[3].height <= 843, "an upright photo makes a page of \(sizes[3])")
    check(abs(sizes[4].width - 842) < 2 && abs(sizes[4].height - 1191) < 2, "an A3 scan makes a page of \(sizes[4])")
    let file = try PageFile(PDFOutput(try imagesToPDF([photo])).data)
    let widths = file.objects.values.filter { $0.head.dict?["Subtype"]?.name == "Image" }.compactMap { $0.head.dict?["Width"]?.number }
    check(widths.contains { $0 >= 3024 }, "a photo lost pixels: \(widths)")
    print("PASS: every TIFF page is imported and photos fit the paper with all their pixels")
}

func inkTests() throws {
    for (label, stroke, column, tall) in [("flat", [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], 200, 11),
                                          ("upright", [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 1)], 100, 190)] {
        let source = PDFDocument(data: plainPDF(""))!
        var plan = Plan(count: 1)
        let rect = label == "flat" ? CGRect(x: 100, y: 300, width: 200, height: 1) : CGRect(x: 100, y: 300, width: 1, height: 200)
        plan.marks[0] = [Markup(kind: .pen, rect: rect, color: .black, size: 12, strokes: [stroke])]
        let saved = PDFDocument(data: try PDFOutput(plan.render(source)!).data)!
        let page = saved.page(at: 0)!, box = page.bounds(for: .mediaBox), width = Int(box.width), height = Int(box.height)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(box)
        page.draw(with: .mediaBox, to: context)
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        let dark = (0..<height).filter { pixels[$0 * width + column] < 128 }
        check(dark.count >= tall, "a 12 point \(label) line is \(dark.count) points tall")
        let row = height - 1 - (label == "flat" ? 300 : 400)
        let across = (0..<width).filter { pixels[row * width + $0] < 128 }
        check(label == "flat" || across.count >= 11, "a 12 point upright line is \(across.count) points wide")
        // Growing the bounds must not move the ink.
        let middle = Double(label == "flat" ? dark.reduce(0, +) : across.reduce(0, +)) / Double(max(1, label == "flat" ? dark.count : across.count))
        check(abs(middle - Double(label == "flat" ? row : 100)) < 1.5, "a \(label) line moved to \(middle)")
    }
    print("PASS: exported ink keeps its full thickness and its place")
}

extension Reader {
    // Answers the next dialog, which otherwise waits for a person.
    private func answer(_ button: String, typing text: String? = nil, after delay: Double = 0.1) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
            guard let panel = NSApp.modalWindow, let content = panel.contentView else { return }
            if let text { views(content).compactMap { $0 as? NSSecureTextField }.first?.stringValue = text }
            views(content).compactMap { $0 as? NSButton }.first { $0.title == button }?.performClick(nil)
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    func guardTest() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let drafts = recoveryFolder
        recoveryFolder = folder.appendingPathComponent("Recovery")
        defer { recoveryFolder = drafts }
        func undoAll() { while !history.isEmpty { undo() } }

        // Nothing may change the document while a sheet shows progress.
        let other = folder.appendingPathComponent("Other.pdf")
        samplePDF(["Other"]).write(to: other)
        load(samplePDF(["One", "Two", "Three"]), URL(fileURLWithPath: "Busy.pdf"))
        _ = openProgress()
        _ = NSApp.mainMenu!.performKeyEquivalent(with: key("r", code: 15))
        check(plan.pages == [0,4,8] && history.isEmpty, "⌘R worked behind the progress sheet")
        check(!desk.open(other, in: self) && desk.readers.count == 1 && name == "Busy.pdf" && plan.pages.count == 3, "Finder opened \(name) behind the progress sheet")
        cancelProgress()
        check(buttons[#selector(rotate)]!.isEnabled && available(#selector(choose)), "tools stayed off after the sheet closed")
        load(read(other)!, other)
        check(name == "Other.pdf", "Finder open stayed blocked")

        // Find stays on its result when pages change.
        load(samplePDF(["Chapter One", "Chapter Two", "Chapter Three", "Chapter Four"]), URL(fileURLWithPath: "Find.pdf"))
        func research() {
            let limit = Date().addingTimeInterval(3)
            while searching || pendingQuery != nil, Date() < limit { settle(0.01) }
            settle()
        }
        find()
        checkSearch("chapter", count: 4)
        nextMatch()
        nextMatch()
        settle()
        rail.select(IndexSet(integer: 2))
        rotate()
        research()
        check(index == 2 && match == 2 && resultLabel.stringValue == "3 of 4", "rotating moved to page \(index + 1), result \(resultLabel.stringValue)")
        rail.select(IndexSet(integer: 0))
        removePage()
        research()
        check(match == 1 && matches.count == 3, "after removing page 1, result is \(resultLabel.stringValue)")
        nextMatch()
        check(match == 2, "Find Next did not go on from there")
        closeFind()
        undoAll()

        // A thumbnail shows what was typed on its page.
        load(PDFDocument(data: plainForm())!, URL(fileURLWithPath: "Form.pdf"))
        settle(0.2)
        func thumbnail() -> Data? { (rail.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ThumbnailCell)?.preview.image?.tiffRepresentation }
        let empty = thumbnail()
        view.document!.page(at: 0)!.formWidgets.first { $0.widgetFieldType == .text }!.widgetStringValue = "WWWWWWWW"
        captureForms()
        settle(0.6)
        check(thumbnail() != empty, "the thumbnail does not show the filled field")

        // The recovery copy keeps a text box that is open for editing.
        load(samplePDF(["Draft"]), URL(fileURLWithPath: "Draft.pdf"))
        insert(Markup(kind: .text, rect: CGRect(x: 60, y: 300, width: 200, height: 30), color: .black, size: 14, text: "Keep me"), row: 0)
        editPicked()
        saveDraft()
        draftQueue.sync {}
        let copy = PDFDocument(url: draftFolder.appendingPathComponent("Draft.pdf"))
        check(copy?.page(at: 0)?.annotations.contains { $0.contents == "Keep me" } == true, "the box being edited is missing from the recovery copy")
        view.finishEditing()
        undoAll()

        // Suggested names are free, and a split needs all of its numbers free.
        for name in ["A - Weaver.pdf", "A - Weaver 2.pdf", "A - Part-2.pdf"] { try! Data().write(to: folder.appendingPathComponent(name)) }
        check(freeName("A - Weaver", in: folder) == "A - Weaver 3.pdf" && freeName("B", in: folder) == "B.pdf" && freeName("B", in: nil) == "B.pdf",
              "suggested \(freeName("A - Weaver", in: folder))")
        check(freeName("A - Part", in: folder, parts: 2) == "A - Part 2.pdf" && freeName("A - Part", in: folder, parts: 1) == "A - Part.pdf",
              "suggested \(freeName("A - Part", in: folder, parts: 2)) for a split")

        // Password protected files open, edit and export, and never leave an unprotected draft.
        let secret = folder.appendingPathComponent("Secret.pdf")
        samplePDF(["Private words", "Second"]).write(to: secret, withOptions: [.userPasswordOption: "teh tarik", .ownerPasswordOption: "teh tarik"])
        let bytes = try! Data(contentsOf: secret)
        check(PDFDocument(url: secret)!.isLocked, "the test file is not locked")
        answer("Cancel")
        check(read(secret) == nil && name == "Draft.pdf", "Cancel opened the file")
        answer("Open", typing: "wrong")
        answer("Open", typing: "teh tarik", after: 0.6)
        read(secret).map { load($0, secret) }
        check(name == "Secret.pdf" && needsPassword, "the right password did not open the file")
        check(view.document!.pageCount == 2 && view.document!.page(at: 0)!.string?.contains("Private words") == true, "the unlocked pages are unreadable")
        for edited in [false, true] {
            if edited { rotate() }
            let output = try! PDFOutput(view.document!, originals: plan.originals(in: source!)).data
            let saved = PDFDocument(data: output)!
            check(!saved.isLocked && saved.pageCount == 2 && saved.page(at: 0)!.string?.contains("Private words") == true, "exporting an unlocked file failed")
            check(saved.page(at: 0)!.rotation == (edited ? 90 : 0), "the export lost its rotation")
        }
        saveDraft()
        draftQueue.sync {}
        check(window.isDocumentEdited && !FileManager.default.fileExists(atPath: draftFolder.path), "a protected file left an open copy on disk")
        check((try! Data(contentsOf: secret)) == bytes, "the protected file changed")
        undoAll()
        load(samplePDF(["Plain"]), URL(fileURLWithPath: "Plain.pdf"))
        check(!needsPassword, "a plain file is treated as protected")
        print("PASS: sheets block edits, Find and thumbnails follow edits, drafts are whole, names are free and passwords work")
    }
}
