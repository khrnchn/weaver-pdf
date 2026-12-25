import PDFKit
import Quartz

extension Reader {
    func palangTest() {
        clipboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { clipboard.releaseGlobally(); clipboard = .general; Reader.copied = nil }
        // A made-up card on an upright page, one turned page and one cropped one.
        let data = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 500, height: 680)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &paper, nil)!
        for _ in 0..<3 {
            context.beginPDFPage(nil)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            context.setFillColor(CGColor(srgbRed: 0.86, green: 0.92, blue: 0.97, alpha: 1))
            context.addPath(CGPath(roundedRect: CGRect(x: 100, y: 400, width: 243, height: 153), cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.fillPath()
            for (i, words) in ["SAMPLE CARD, NOT REAL", "Name: Example Person", "Number: 000000-00-0000"].enumerated() {
                (words as NSString).draw(at: CGPoint(x: 112, y: 525 - i * 30), withAttributes: [.font: NSFont(name: "Helvetica", size: 13)!])
            }
            context.endPDFPage()
        }
        context.closePDF()
        let pdf = PDFDocument(data: data as Data)!
        pdf.page(at: 1)!.rotation = 90
        pdf.page(at: 2)!.setBounds(CGRect(x: 60, y: 300, width: 400, height: 340), for: .cropBox)
        let field = PDFAnnotation(bounds: CGRect(x: 104, y: 532, width: 60, height: 18), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "Copy"
        field.widgetStringValue = "One"
        let link = PDFAnnotation(bounds: CGRect(x: 280, y: 405, width: 50, height: 14), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.com")
        for item in [field, link] { pdf.page(at: 0)!.addAnnotation(item) }
        window.setContentSize(NSSize(width: 1040, height: 760))
        load(PDFDocument(data: pdf.dataRepresentation()!)!, URL(fileURLWithPath: "Card.pdf"))
        fit()
        settle(0.2)

        // The purpose comes first, and dots still to be filled in keep the button off.
        func answer(_ act: @escaping (PurposeSheet, NSButton) -> NSApplication.ModalResponse) {
            var tries = 0
            func look() {
                tries += 1
                check(tries < 200, "the purpose box did not open")
                func find(_ view: NSView) -> PurposeSheet? { view as? PurposeSheet ?? view.subviews.lazy.compactMap(find).first }
                guard let sheet = NSApp.modalWindow?.contentView.flatMap(find), let confirm = sheet.confirm else {
                    RunLoop.main.perform(inModes: [.modalPanel, .default]) { usleep(10_000); look() }
                    return
                }
                NSApp.stopModal(withCode: act(sheet, confirm))
            }
            RunLoop.main.perform(inModes: [.modalPanel], block: look)
        }
        answer { sheet, confirm in
            RunLoop.main.run(mode: .modalPanel, before: Date().addingTimeInterval(0.3))
            check(sheet.purpose.currentEditor()?.selectedRange == NSRange(location: 15, length: 3), "the dots are not selected: \(String(describing: sheet.purpose.currentEditor()?.selectedRange))")
            check(sheet.words == "Untuk Kegunaan ... Sahaja" && !confirm.isEnabled, "it opened with “\(sheet.words)”")
            sheet.purpose.selectItem(at: 0)
            check(sheet.words == "Untuk Kegunaan PDRM Sahaja" && confirm.isEnabled, "picking a purpose gave “\(sheet.words)”")
            sheet.dated.state = .off
            return .alertSecondButtonReturn
        }
        palangTool()
        check(tool == .select, "Cancel still picked the tool")
        answer { sheet, confirm in
            sheet.purpose.stringValue = " Untuk Kegunaan  PDRM Sahaja "
            check(sheet.dated.state == .on, "the date is off at first")
            sheet.dated.state = .off
            return .alertFirstButtonReturn
        }
        palangTool()
        check(tool == .palang && purpose == "Untuk Kegunaan PDRM Sahaja", "ready to draw “\(purpose)”")

        func pull(_ row: Int, _ from: CGPoint, _ to: CGPoint, clicks: Int = 1) {
            let page = view.document!.page(at: row)!
            for (type, point) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] where type != .leftMouseDragged || from != to {
                let event = NSEvent.mouseEvent(with: type, location: view.convert(view.convert(point, from: page), to: nil), modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
                switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
            }
            settle()
        }
        func at(_ row: Int, _ x: CGFloat, _ y: CGFloat) -> NSPoint { view.convert(CGPoint(x: x, y: y), from: view.document!.page(at: row)!) }
        let area = CGRect(x: 100, y: 400, width: 243, height: 153)
        func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 1.5 && abs(a.minY - b.minY) < 1.5 && abs(a.width - b.width) < 1.5 && abs(a.height - b.height) < 1.5 }
        pull(0, CGPoint(x: 100, y: 400), CGPoint(x: 343, y: 553))
        let first = plan.marks[0]![0]
        check(plan.marks[0]!.count == 1 && near(first.rect, area) && first.turn == 0 && tool == .select, "a drag made \(plan.marks[0]!)")
        check(view.picked == Pick(row: 0, target: .mark(first.id)), "the new mark is not picked")

        // The band between the lines picks it. The corners leave the form field and the text to the page.
        view.picked = nil
        check(view.hit(at(0, 221, 476)) != nil && view.hit(at(0, 110, 540)) == nil && view.hit(at(0, 330, 410)) == nil, "a corner of the area takes clicks")

        pull(0, CGPoint(x: 221, y: 476), CGPoint(x: 231, y: 376))
        check(near(plan.marks[0]![0].rect, area.offsetBy(dx: 10, dy: -100)), "moved to \(plan.marks[0]![0].rect)")
        pull(0, CGPoint(x: 353, y: 453), CGPoint(x: 253, y: 403))
        check(near(plan.marks[0]![0].rect, CGRect(x: 110, y: 300, width: 143, height: 103)), "resized to \(plan.marks[0]![0].rect)")
        pickColor(swatches[5])
        check(plan.marks[0]![0].color == Self.palette[5], "the color did not change")
        view.copy(nil)
        view.paste(nil)
        duplicatePicked()
        check(plan.marks[0]!.count == 3 && Set(plan.marks[0]!.map(\.text)).count == 1, "copies gave \(plan.marks[0]!.count) marks")
        deletePicked()
        check(plan.marks[0]!.count == 2, "Delete left \(plan.marks[0]!.count) marks")
        for _ in 0..<6 { undo() }
        check(plan.marks[0]! == [first], "undoing each step left \(plan.marks[0]!)")

        answer { sheet, _ in
            check(sheet.words == first.text && sheet.dated.isHidden, "editing opened with “\(sheet.words)”")
            sheet.purpose.stringValue = "Untuk Permohonan Kerja di Syarikat Contoh Sdn Bhd Sahaja"
            return .alertFirstButtonReturn
        }
        pull(0, CGPoint(x: 221, y: 476), CGPoint(x: 221, y: 476), clicks: 2)
        check(plan.marks[0]![0].text.contains("Contoh") && plan.marks[0]![0].palang!.rows.count == 2, "a double-click gave \(plan.marks[0]![0].palang!.rows)")
        capture("palang")
        undo()
        check(plan.marks[0]! == [first], "undo kept the new words")

        // Clicks, on a turned page and a cropped one. The turned one reads upright and copies turn with their page.
        for row in [1, 2] {
            navigate(row)
            settle(0.2)
            use(.palang)
            pull(row, CGPoint(x: 221, y: 476), CGPoint(x: 221, y: 476))
        }
        let turned = plan.marks[1]![0], cropped = plan.marks[2]![0]
        check(near(turned.rect, CGRect(x: 144.5, y: 354.5, width: 153, height: 243)) && turned.turn == 90, "a click on a turned page made \(turned)")
        check(near(cropped.rect, CGRect(x: 99.5, y: 399.5, width: 243, height: 153)), "a click on a cropped page made \(cropped.rect)")
        check(near(first.turned(from: 0, to: 90).rect, CGRect(x: 145, y: 355, width: 153, height: 243)) && first.turned(from: 0, to: 90).turn == 90, "a copy did not turn")
        window.makeFirstResponder(view)

        // How dark the page is at points of a mark, given from its middle as it is read. One is on the upper line and
        // one is on the same line reflected left to right, where the page is bare.
        func shows(_ page: PDFPage, _ mark: Markup, _ name: String) {
            let shape = mark.palang!.shape, crop = page.bounds(for: .cropBox)
            let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(crop.width * 2), pixelsHigh: Int(crop.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: 2000, height: 2000))
            context.scaleBy(x: 2, y: 2)
            let turn = page.rotation
            page.rotation = 0
            page.draw(with: .cropBox, to: context)
            page.rotation = turn
            func dark(_ x: CGFloat, _ y: CGFloat) -> Bool {
                let angle = CGFloat(mark.turn) * .pi / 180
                let p = CGPoint(x: mark.rect.midX + x * cos(angle) - y * sin(angle) - crop.minX, y: mark.rect.midY + x * sin(angle) + y * cos(angle) - crop.minY)
                return image.colorAt(x: Int(p.x * 2), y: image.pixelsHigh - 1 - Int(p.y * 2))!.redComponent < 0.5
            }
            for t in [0.1, 0.3, 0.7, 0.9] {
                let x = shape.x + (shape.to_x - shape.x) * t, y = shape.y + (shape.to_y - shape.y) * t
                check(dark(x, y) && dark(-x, -y), "\(name) has no line at \(t)")
            }
            let letters = stride(from: -60.0, through: 60, by: 0.5).filter { dark($0 * cos(shape.angle), $0 * sin(shape.angle)) }
            check(letters.count > 30 && letters.count < 200, "\(name) has \(letters.count) dark spots between the lines")
        }

        // The exported file has no annotation left to delete. The field, link and text under it are as they were.
        let kept = exported()
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil { try! view.document!.exportData()!.write(to: URL(fileURLWithPath: ".build/palang.pdf")) }
        for (row, mark) in [first, turned, cropped].enumerated() {
            let page = kept.page(at: row)!
            check(page.annotations.count == (row == 0 ? 2 : 0) && !page.annotations.contains(where: \.isPalang), "page \(row + 1) has \(page.annotations.map(\.type))")
            check(page.string!.contains("Example Person") && page.string!.contains("000000-00-0000") && page.string!.contains("PDRM"), "page \(row + 1) reads \(page.string!)")
            check(page.rotation == view.document!.page(at: row)!.rotation, "page \(row + 1) turned")
            shows(page, mark, "exported page \(row + 1)")
        }
        let items = kept.page(at: 0)!.annotations
        check(items.contains { $0.widgetStringValue == "One" && $0.fieldName == "Copy" } && items.contains { $0.url?.host == "example.com" }, "the field or link changed")
        check(view.document!.page(at: 0)!.annotations.contains(where: \.isPalang), "exporting took the mark off the open document")

        let filter = QuartzFilter(url: URL(fileURLWithPath: "/System/Library/Filters/Reduce File Size.qfilter"))!
        let small = PDFDocument(data: try! PDFOutput(PDFDocument(data: kept.dataRepresentation()!)!, filter: filter).data)!
        check(small.page(at: 1)!.annotations.isEmpty && small.page(at: 1)!.string!.contains("PDRM"), "compressing changed the mark")
        shows(small.page(at: 1)!, turned, "the compressed page")

        // The page's own words can still be edited in the exported file, and it can be marked again.
        let again = kept.page(at: 2)!, title = again.selection(for: CGRect(x: 105, y: 522, width: 170, height: 18))!
        let edited = try? again.replacing(title.string!, in: title.bounds(for: again), with: "SAMPLE CARD")
        check(edited?.page(at: 0)?.string?.contains("NOT REAL") == false, "the page cannot be edited after export")
        var more = Plan(count: 3)
        var second = cropped
        second.rect.origin.y = 310
        second.rect.size.height = 80
        second.text = "Untuk Kegunaan KWSP Sahaja"
        more.marks[2] = [second]
        let twice = PDFDocument(data: more.render(kept)!.exportData()!)!
        check(twice.page(at: 2)!.string!.contains("PDRM") && twice.page(at: 2)!.string!.contains("KWSP"), "a second mark replaced the first: \(twice.page(at: 2)!.string!)")
        shows(twice.page(at: 2)!, cropped, "the first of two marks")
        shows(twice.page(at: 2)!, second, "the second of two marks")

        // A photo of a card is an annotation too, and those cover the page. The mark has to stay on top of it.
        let paint = CGContext(data: nil, width: 243, height: 153, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        paint.setFillColor(CGColor(red: 0.8, green: 0.9, blue: 1, alpha: 1))
        paint.fill(CGRect(x: 0, y: 0, width: 243, height: 153))
        var photo = cropped
        photo.kind = .image
        photo.picture = paint.makeImage()
        var layered = Plan(count: 3)
        layered.marks[2] = [photo, cropped]
        let copied = layered.render(source!)!, layers = PDFDocument(data: copied.exportData()!)!.page(at: 2)!
        check(layers.annotations.isEmpty, "the photo under a mark is still loose: \(layers.annotations.map(\.type))")
        shows(layers, cropped, "a mark on a photo")
        do { _ = try PDFOutput(copied, filter: filter) } catch { check(false, "a marked photo cannot be compressed: \(error)") }

        // A redaction on the same page turns the mark into part of the picture.
        var hidden = plan
        hidden.marks[2]!.append(newMark(.redact, rect: CGRect(x: 110, y: 460, width: 200, height: 20)))
        let covered = PDFDocument(data: hidden.redacted(source!)!.render(source!)!.exportData()!)!.page(at: 2)!
        check(covered.annotations.isEmpty && covered.string?.contains("000000") != true, "the redacted page kept its text")

        // Some files open freely but are encrypted, and those cannot be rewritten in place.
        let guarded = NSMutableData()
        let lock = CGContext(consumer: CGDataConsumer(data: guarded)!, mediaBox: &paper, [kCGPDFContextOwnerPassword: "owner"] as CFDictionary)!
        lock.beginPDFPage(nil)
        lock.endPDFPage()
        lock.closePDF()
        let free = PDFDocument(data: guarded as Data)!
        check(free.isEncrypted && !free.isLocked, "the guarded sample is not encrypted")
        free.page(at: 0)!.addAnnotation(first.annotation())
        let opened = free.exportData().flatMap(PDFDocument.init(data:))
        check(opened?.page(at: 0)?.annotations.isEmpty == true, "an encrypted file did not export")
        shows(opened!.page(at: 0)!, first, "the encrypted file")

        // A recovery copy keeps the marks editable.
        saveDraft()
        draftQueue.sync {}
        let draft = recoveryFolder.appendingPathComponent("0.0/Card.pdf")
        try! FileManager.default.createDirectory(at: draft.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: draftFolder.appendingPathComponent(self.name), to: draft)
        clearDraft()
        check(recover(draft), "the recovery copy did not open")
        settle(0.2)
        for (id, mark) in [UInt64(0): first, 1: turned, 2: cropped] {
            let back = plan.marks[id]?.first
            check(plan.marks[id]?.count == 1 && near(back!.rect, mark.rect) && back!.text == mark.text && back!.turn == mark.turn && back!.size == mark.size, "recovered \(String(describing: back))")
        }
        check(view.document!.page(at: 0)!.annotations.filter(\.isPalang).count == 1 && window.isDocumentEdited, "the recovered mark is not shown once")
        let last = exported()
        shows(last.page(at: 1)!, turned, "the recovered export")
        check(last.page(at: 1)!.annotations.isEmpty, "recovered marks export as annotations")
        clearDraft()
        try? FileManager.default.removeItem(at: recoveryFolder)
        print("PASS: cross-marks drag, click, edit and recover, and become part of the page on export")
    }

    private func exported() -> PDFDocument { PDFDocument(data: try! PDFOutput(view.document!, originals: plan.originals(in: source!)).data)! }
}
