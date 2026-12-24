import PDFKit

extension Reader {
    func extrasTest() {
        // A turned page and a cropped one, since numbers must follow the page as it is seen.
        let pdf = samplePDF(["One", "Two", "Three"])
        pdf.page(at: 1)!.rotation = 90
        pdf.page(at: 2)!.setBounds(CGRect(x: 40, y: 100, width: 400, height: 500), for: .cropBox)
        load(PDFDocument(data: pdf.dataRepresentation()!)!, URL(fileURLWithPath: "Extras.pdf"))
        settle()

        navigate(1)
        settle()
        addBlank()
        settle()
        check(plan.pages.count == 4 && index == 2, "a blank page went to \(index)")
        let blank = view.document!.page(at: 2)!
        check(blank.string?.isEmpty != false && blank.bounds(for: .cropBox).size == CGSize(width: 680, height: 500), "the blank page is \(blank.bounds(for: .cropBox))")
        navigate(3)
        settle()
        addBlank()
        check(plan.pages.count == 5 && view.document!.page(at: 3)!.string!.contains("Three"), "a blank page after the last one is misplaced")
        undo()
        settle()

        addNumbers()
        settle()
        check(plan.pages.allSatisfy { plan.marks[$0 / 4]?.count == 1 }, "some pages have no number")
        _ = plan.move(IndexSet(integer: 0), to: 4)
        commit(plan)
        addNumbers()
        settle()
        check(plan.pages.enumerated().allSatisfy { plan.marks[$1 / 4]?.map(\.text) == ["\($0 + 1)"] }, "numbers did not follow the new order")
        for row in 0..<4 {
            // Dark pixels near the bottom middle of the page as it is seen.
            let page = view.document!.page(at: row)!, box = page.bounds(for: .cropBox).size
            let size = page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
            let image = NSBitmapImageRep(data: page.thumbnail(of: size, for: .cropBox).tiffRepresentation!)!
            let scale = CGFloat(image.pixelsWide) / size.width
            var spots = [CGPoint]()
            for y in 0..<image.pixelsHigh where CGFloat(y) > CGFloat(image.pixelsHigh) - 60 * scale {
                for x in 0..<image.pixelsWide where image.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!.brightnessComponent < 0.5 { spots.append(CGPoint(x: x, y: y)) }
            }
            check(!spots.isEmpty && spots.allSatisfy { abs($0.x / scale - size.width / 2) < 9 }, "page \(row + 1) at \(page.rotation) degrees has no number at its foot: \(spots.prefix(2))")
        }

        navigate(3)
        settle()
        let page = view.document!.page(at: 3)!, id = plan.pages[3] / 4
        func pull(_ from: CGPoint, _ to: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            for (type, point) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] {
                let event = NSEvent.mouseEvent(with: type, location: view.convert(view.convert(point, from: page), to: nil), modifierFlags: flags, timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
            }
        }
        use(.arrow)
        pull(CGPoint(x: 300, y: 480), CGPoint(x: 150, y: 560))
        use(.line)
        pull(CGPoint(x: 100, y: 440), CGPoint(x: 300, y: 452), .shift)
        use(.select)
        settle()
        let drawn = plan.marks[id]!.filter { $0.kind == .pen }
        check(drawn.count == 2 && drawn[0].strokes.count == 4 && drawn[1].strokes[0].count == 2, "drew \(drawn.map { $0.strokes.map(\.count) })")
        let tip = drawn[0].strokes[0][1], arrow = drawn[0].rect
        check(abs(arrow.minX + tip.x * arrow.width - 150) < 2 && abs(arrow.minY + tip.y * arrow.height - 560) < 2, "the arrow points at \(tip) of \(arrow)")
        check(drawn[1].rect.height <= 1 && abs(drawn[1].rect.width - 200) < 2, "Shift left the line at \(drawn[1].rect)")
        let saved = PDFDocument(data: view.document!.exportData()!)!
        check(saved.page(at: 3)!.annotations.filter { $0.type == "Ink" }.count == 2, "arrows are missing from the export")
        tab = .comment
        refresh()
        capture("extras")
        tab = .pages
        refresh()
        settle(0.3)
        capture("pages-tab")
        tab = .home
        print("PASS: blank pages, page numbers on turned pages, arrows and straight lines")
    }
}
