import PDFKit

// A hand-written file with standard fonts, so tests start from bytes that Quartz did not produce.
func plainPDF(_ content: String, pages: Int = 1) -> Data {
    let kids = (0..<pages).map { "\(5 + $0 * 2) 0 R" }.joined(separator: " ")
    var objects = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[\(kids)]/Count \(pages)>>",
                   "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
                   "<</Type/Font/Subtype/Type1/BaseFont/Times-Bold/Encoding/WinAnsiEncoding>>"]
    for i in 0..<pages {
        objects.append("<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 3 0 R/F2 4 0 R>>>>/Contents \(6 + i * 2) 0 R>>")
        objects.append("<</Length \(content.utf8.count)>>\nstream\n\(content)\nendstream")
    }
    var file = "%PDF-1.4\n"
    var offsets = [Int]()
    for (i, object) in objects.enumerated() {
        offsets.append(file.utf8.count)
        file += "\(i + 1) 0 obj\n\(object)\nendobj\n"
    }
    let start = file.utf8.count
    file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
    file += offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
    file += "trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n"
    return Data(file.utf8)
}

let invoice = """
BT /F1 18 Tf 72 700 Td (Invoice for Alice) Tj ET
BT /F1 12 Tf 72 660 Td [(Pay ) -20 (Alice) 10 ( by Friday)] TJ 0 -20 Td (Pay Alice again) Tj ET
BT /F1 12 Tf 72 600 Td (Total) Tj 300 0 Td (RM 1,250.00) Tj ET
BT /F2 12 Tf 72 560 Td (Note:) Tj /F1 12 Tf 40 0 Td (plain words) Tj ET
0.8 0 0 rg BT /F1 12 Tf 72 520 Td (Red line) Tj ET
"""

extension PDFPage {
    // Pixels of the page at 2x, for comparing everything outside an edit.
    func pixels() -> NSBitmapImageRep {
        let box = bounds(for: .mediaBox)
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width * 2), pixelsHigh: Int(box.height * 2),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: box.width * 2, height: box.height * 2))
        context.scaleBy(x: 2, y: 2)
        draw(with: .mediaBox, to: context)
        return image
    }

    // Rows, in points from the bottom, where two renderings differ visibly.
    func changedRows(from other: PDFPage) -> ClosedRange<CGFloat>? {
        let a = pixels(), b = other.pixels()
        let stride = a.bytesPerRow
        let rows = (0..<a.pixelsHigh).filter { y in
            (0..<stride).contains { abs(Int(a.bitmapData![y * stride + $0]) - Int(b.bitmapData![y * stride + $0])) > 48 }
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        let height = CGFloat(a.pixelsHigh)
        return (height - CGFloat(last) - 1) / 2...(height - CGFloat(first)) / 2
    }

    func replacing(_ line: PDFSelection, with new: String, style: TextStyle? = nil) throws -> PDFDocument {
        try replacing(line.string!.trimmingCharacters(in: .newlines), in: line.bounds(for: self), with: new, style: style)
    }

    func line(_ text: String, _ match: Int = 0) -> PDFSelection {
        let found = document!.findString(text, withOptions: []).filter { $0.pages.first === self }[match].bounds(for: self)
        return selectionForLine(at: CGPoint(x: found.midX, y: found.midY))!
    }
}

func contentTests() throws {
    let bytes = plainPDF(invoice)
    let source = PDFDocument(data: bytes)!
    let page = source.page(at: 0)!
    // Pages do not keep their document alive.
    var kept = [PDFDocument]()
    func reopen(_ data: Data) -> PDFPage {
        kept.append(PDFDocument(data: data)!)
        return kept.last!.page(at: 0)!
    }
    func replace(_ text: String, with new: String, match: Int = 0) throws -> PDFPage {
        let line = page.line(text, match)
        let result = try page.replacing(line, with: new.isEmpty ? "" : line.string!.replacingOccurrences(of: text, with: new))
        // Always judge the exported bytes, never the live object.
        return reopen(result.dataRepresentation()!)
    }

    let paid = try replace("Pay Alice by", with: "Pay Bob by")
    let words = paid.string!
    check(words.contains("Pay Bob by Friday") && !words.contains("Pay Alice by Friday"), "replaced text reads \(words)")
    check(words.contains("Invoice for Alice") && words.contains("Pay Alice again"), "another occurrence changed: \(words)")
    let rows = page.changedRows(from: paid)!
    check(rows.lowerBound > 652 && rows.upperBound < 675, "pixels changed outside the edited line, at \(rows)")
    let by = paid.document!.findString("by Friday", withOptions: [])[0].bounds(for: paid)
    let was = page.document!.findString("by Friday", withOptions: [])[0].bounds(for: page)
    check(by.minX < was.minX - 1 && by.minX > was.minX - 12, "following words did not close up: \(was) to \(by)")

    let total = try replace("Total", with: "Grand total")
    let amount = total.document!.findString("RM 1,250.00", withOptions: [])[0].bounds(for: total)
    check(total.string!.contains("Grand total") && abs(amount.minX - 372) < 2, "the next column moved to \(amount)")

    let zebra = try replace("Red line", with: "Quick zebra £5 fix")
    check(zebra.string!.contains("Quick zebra £5 fix"), "letters missing from the subset read \(zebra.string!)")
    let ink = zebra.pixels()
    let red = (Int(260 * 2)..<Int(275 * 2)).contains { y in (144..<400).contains { x in
        let c = ink.colorAt(x: x, y: y)!
        return c.redComponent > 0.6 && c.greenComponent < 0.3
    } }
    check(red, "replacement lost the original color")

    let mixed = try replace("plain words", with: "simple text")
    check(mixed.string!.contains("Note: simple text"), "mixed fonts read \(mixed.string!)")
    let removed = try replace("Pay Alice again", with: "")
    check(!removed.string!.contains("again") && removed.string!.contains("by Friday"), "deleting a line left \(removed.string!)")

    let twice = reopen(try paid.replacing(paid.line("Pay Bob"), with: "Pay Robert by Monday").dataRepresentation()!)
    check(twice.string!.contains("Pay Robert by Monday") && !twice.string!.contains("Bob"), "second edit reads \(twice.string!)")
    for (text, new) in [("Total", "Total " + String(repeating: "wide ", count: 20)),
                        ("Invoice", "Invoice " + String(repeating: "long ", count: 40))] {
        check((try? replace(text, with: new)) == nil, "accepted text that does not fit")
    }

    // Quartz lists object numbers it reserved but never wrote as in use at offset 0.
    let reserved = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "xref\n0 7\n", with: "xref\n0 8\n")
        .replacingOccurrences(of: "trailer", with: "0000000000 00000 n \ntrailer")
    check((try? PageFile(Data(reserved.utf8)))?.objects.count == 6, "a reserved object number made the page unreadable")

    let hidden = reopen(plainPDF("BT 3 Tr /F1 12 Tf 72 700 Td (Scanned words) Tj ET"))
    check((try? hidden.replacing(hidden.line("Scanned"), with: "New words")) == nil, "edited the invisible text of a scan")
    let under = reopen(plainPDF("BT /F1 12 Tf 72 700 Td (Scanned words) Tj ET q 612 0 0 792 0 0 cm BI /W 1 /H 1 /CS /G /BPC 8 ID \u{7f} EI Q"))
    check((try? under.replacing(under.line("Scanned"), with: "New words")) == nil, "edited text hidden under a picture")
    let tagged = reopen(plainPDF("/Span <</ActualText (Secret)>> BDC BT /F1 12 Tf 72 700 Td (Shown) Tj ET EMC"))
    let spoken = try tagged.replacing(tagged.line("Shown"), with: "Other").dataRepresentation()!
    check(reopen(spoken).string!.contains("Other") && spoken.range(of: Data("Secret".utf8)) == nil, "alternate text outlived its line")
    check(source.dataRepresentation() != nil && page.string!.contains("Pay Alice by Friday"), "the source page changed")
    print("PASS: replaced page text exports, searches, keeps its neighbors and refuses unsupported lines")
}

extension Reader {
    func contentTest() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = plainPDF(invoice, pages: 2)
        try! bytes.write(to: url)
        load(read(url)!, url)
        fit()
        settle()
        editTool()
        press(CGPoint(x: 80, y: 664))
        check(view.field?.string == "Pay Alice by Friday", "Edit Text opened \(view.field?.string ?? "nothing")")
        root.layoutSubtreeIfNeeded()
        check(styleLabel.stringValue == "Replace page text", "replacing is described as \(styleLabel.stringValue)")
        capture("replace-typing")
        view.field!.insertText("Pay Bob by Monday", replacementRange: view.field!.selectedRange())
        view.field!.keyDown(with: key("\r", code: 36, modifiers: []))
        check(view.field == nil, "Return did not finish the line")
        settle()
        capture("replaced")
        check(plan.marks.values.allSatisfy(\.isEmpty), "Edit Text still covers the line")
        let edited = view.document!.page(at: 0)!.string!
        check(edited.contains("Pay Bob by Monday") && !edited.contains("Alice by"), "the page reads \(edited)")
        check(view.document!.page(at: 1)!.string!.contains("Pay Alice by Friday"), "another page changed")
        find()
        checkSearch("Bob by Monday", count: 1)
        checkSearch("Alice by", count: 1)
        closeFind()
        navigate(1)
        settle()
        undo()
        settle()
        check(index == 0, "undo changed page 1 while showing page \(index + 1)")
        check(view.document!.page(at: 0)!.string!.contains("Pay Alice by Friday") && !window.isDocumentEdited, "undo kept the new text")
        redo()
        check(view.document!.page(at: 0)!.string!.contains("Pay Bob by Monday") && window.isDocumentEdited, "redo lost the new text")
        rotate()
        let part = plan.extracting(IndexSet(integer: 0))!.render(source!)!
        let reopened = PDFDocument(data: try! PDFOutput(part).data)!
        let saved = reopened.page(at: 0)!
        check(saved.rotation == 90 && saved.string!.contains("Pay Bob by Monday"), "extracted page turned \(saved.rotation), index \(index), pages \(plan.pages), reading \(saved.string!)")
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! PDFOutput(view.document!).data.write(to: URL(fileURLWithPath: ".build/Weaver-Text-Check.pdf"))
        }
        check((try! Data(contentsOf: url)) == bytes, "the original file changed")
        while !history.isEmpty { undo() }

        // Fields, links and marks on the page outlive an edit to its text.
        let form = PDFDocument(data: bytes)!
        let field = PDFAnnotation(bounds: CGRect(x: 72, y: 300, width: 200, height: 24), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "City"
        form.page(at: 0)!.addAnnotation(field)
        let link = PDFAnnotation(bounds: CGRect(x: 72, y: 250, width: 100, height: 20), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.com/")
        form.page(at: 0)!.addAnnotation(link)
        load(PDFDocument(data: form.dataRepresentation()!)!, URL(fileURLWithPath: "Form.pdf"))
        fit()
        settle()
        view.document!.page(at: 0)!.formWidgets[0].widgetStringValue = "Ipoh"
        insert(newMark(.box, rect: CGRect(x: 300, y: 250, width: 40, height: 40)), row: 0)
        editTool()
        press(CGPoint(x: 80, y: 604))
        view.field!.insertText("Sum", replacementRange: view.field!.selectedRange())
        view.finishEditing()
        let output = PDFDocument(data: try! PDFOutput(view.document!).data)!
        let kept = output.page(at: 0)!
        check(kept.string!.contains("Sum") && !kept.string!.contains("Total"), "the form page reads \(kept.string!)")
        check(kept.formWidgets.map(\.widgetStringValue) == ["Ipoh"], "a text edit lost the field value")
        check(kept.annotations.contains { $0.url?.host == "example.com" } && kept.annotations.contains { $0.type == "Square" },
              "a text edit left \(kept.annotations.compactMap(\.type))")
        selectTool()
        while !history.isEmpty { undo() }

        // A scan as macOS saves it: a picture, and see-through words whose size and weight are wrong.
        let lines = [("Prices for the goods on page seven", "Helvetica", 500.0), ("Example Street, Block 19, Sample Garden", "Helvetica-Bold", 488.0), ("for a term of one year from January", "Helvetica", 476.0)]
        func write(_ context: CGContext, _ text: String, _ font: String, _ size: CGFloat, _ y: CGFloat) {
            context.textPosition = CGPoint(x: 100, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: font, size: size)!])), context)
        }
        let photo = CGContext(data: nil, width: 1836, height: 2376, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        photo.setFillColor(gray: 1, alpha: 1)
        photo.fill(CGRect(x: 0, y: 0, width: 1836, height: 2376))
        photo.scaleBy(x: 3, y: 3)
        for line in lines { write(photo, line.0, line.1, 10, line.2) }
        let file = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        let sheet = CGContext(consumer: CGDataConsumer(data: file)!, mediaBox: &paper, nil)!
        sheet.beginPDFPage(nil)
        sheet.draw(photo.makeImage()!, in: paper)
        sheet.setAlpha(0)
        for line in lines { write(sheet, line.0, "Helvetica", 11, line.2) }
        sheet.endPDFPage()
        sheet.closePDF()
        load(PDFDocument(data: file as Data)!, URL(fileURLWithPath: "Scan.pdf"))
        fit()
        settle()
        let before = PDFDocument(data: file as Data)!
        editTool()
        press(CGPoint(x: 150, y: 491))
        check(view.field?.string == lines[1].0, "a scan opened \(view.field?.string ?? "nothing")")
        view.field!.insertText(lines[1].0.replacingOccurrences(of: "19", with: "21"), replacementRange: view.field!.selectedRange())
        view.finishEditing()
        let cover = plan.marks[0]!.last!
        check(cover.font == "Helvetica-Bold" && abs(cover.size - 10) <= 0.5, "new words on a scan are \(cover.font) \(cover.size)")
        let after = PDFDocument(data: try! PDFOutput(view.document!).data)!
        let changed = before.page(at: 0)!.changedRows(from: after.page(at: 0)!)!
        check(changed.lowerBound > 485 && changed.upperBound < 497, "a line of a scan changed the page at \(changed)")
        press(CGPoint(x: 150, y: 479))
        view.field!.insertText(lines[2].0 + " until the end", replacementRange: view.field!.selectedRange())
        view.finishEditing()
        check(plan.marks[0]!.last!.font == "Helvetica" && plan.marks[0]!.last!.text.hasSuffix("until the end"), "regular words became \(plan.marks[0]!.last!)")
        selectTool()
        while !history.isEmpty { undo() }
        window.isDocumentEdited = false
        print("PASS: Edit Text replaces page content through typing, search, undo, redo and extraction")
    }
}
