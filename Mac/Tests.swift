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

    func capture(_ file: String) {
        guard ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil else { return }
        settle(0.3)
        window.displayIfNeeded()
        // PDFKit draws annotations in layers that cacheDisplay skips, so prefer a real window capture.
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), ".build/\(file).png"]
        try? FileManager.default.removeItem(atPath: ".build/\(file).png")
        if (try? shot.run()) != nil {
            shot.waitUntilExit()
            if shot.terminationStatus == 0, FileManager.default.fileExists(atPath: ".build/\(file).png") { return }
        }
        let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
        root.cacheDisplay(in: root.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(file).png"))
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

    // Groups share nothing, so `make test` runs each in its own process.
    func uiTest(_ group: String?) {
        window.makeKeyAndOrderFront(nil)
        if group == "crash" { crash() }
        if group == nil || group == "layout" { layoutTest(); recoveryTest(); guardTest() }
        if group == nil || group == "canvas" { zoomTest(); contentTest(); editingTest(); clipboardTest(); flatTest(); sharpTest(); dragTest() }
        if group == nil || group == "marks" { pictureTest(); cutoutTest(); redactTest(); extrasTest(); palangTest(); cardTest() }
        if group == nil || group == "pages" { organizeTest(); selectionTest(); shortPageTest(); focusTest(); printTest(); formTest(); fillTest(); repeatedFieldTest(); fullFieldTest(); lossesTest(); scanTest(); compressTest() }
    }

    func layoutTest() {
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
                        precondition(view.bounds.width >= 370 && !ribbon.isHidden)
                        for next in Tab.allCases {
                            pickTab(tabs[next.rawValue])
                            root.layoutSubtreeIfNeeded()
                            for row in [header, ribbon, status, findBar] {
                                let visible = row.subviews.filter { !$0.isHidden }
                                for (i, item) in visible.enumerated() {
                                    check(row.bounds.contains(item.frame), "\(item.toolTip ?? item.className) is clipped at \(width)")
                                    check(!visible.prefix(i).contains { $0.frame.intersects(item.frame) },
                                          "\(item.toolTip ?? item.className) overlaps at \(width)")
                                }
                            }
                            let shown = next.tools.compactMap { $0 }.filter { !buttons[$0]!.isHidden }
                            check(shown + overflow == next.tools.compactMap { $0 }, "\(next.title) lost a tool at \(width)")
                            if width == 1040 && next != .home { capture("tab-\(next.title)-\(mode.rawValue)") }
                        }
                        pickTab(tabs[0])
                        root.layoutSubtreeIfNeeded()
                    }
                    if [500, 1040].contains(width) {
                        capture("\(loaded)-\(mode.rawValue)-\(width)")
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
        let saved = PDFDocument(data: extracted.dataRepresentation()!)!
        precondition(saved.pageCount == 3 && saved.page(at: 0)?.rotation == 90)
        precondition(saved.page(at: 1)?.string?.contains("Fourth") == true)
        precondition(saved.page(at: 2)?.string?.contains("Fifth") == true)
        precondition(source!.pageCount == 3 && extra.pageCount == 2)
        precondition(source!.page(at: 0)!.rotation == 0 && plan.extracting(IndexSet(integer: 8)) == nil)
        print("PASS: combined history, ordered selection, extraction, reopen and source isolation")
        load(samplePDF(["Weaver annotation check", "Second page"]), URL(fileURLWithPath: "Markup.pdf"))
        let selection = view.document!.findString("Weaver", withOptions: []).first!
        view.setCurrentSelection(selection, animate: false)
        highlight()
        note()
        press(CGPoint(x: 425, y: 580))
        view.field!.string = "Review this"
        view.finishEditing()
        let stroke = [CGPoint(x: 0.1, y: 0.3), CGPoint(x: 0.25, y: 0.8), CGPoint(x: 0.5, y: 0.1),
                      CGPoint(x: 0.7, y: 0.6), CGPoint(x: 0.9, y: 0.4)]
        let stored = try! JSONEncoder().encode(Signature(strokes: [stroke]))
        let restored = try! JSONDecoder().decode(Signature.self, from: stored)
        check(restored.strokes == [stroke] && (try? JSONDecoder().decode(Signature.self, from: Data(#"{"strokes":[],"shape":3}"#.utf8))) == nil,
              "signature storage must round trip and reject empty ink")
        signature = restored
        use(.sign)
        let spot = CGPoint(x: 180, y: 420)
        let location = view.convert(view.convert(spot, from: view.document!.page(at: 0)!), to: nil)
        let hover = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [],
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 0, pressure: 0)!
        view.mouseMoved(with: hover)
        let preview = view.stampPreview!.1
        check(preview.strokes == [stroke] && plan.marks[0]?.count == 2, "hover must not commit ink")
        capture("signature-hover")
        press(spot)
        check(view.stampPreview == nil && plan.marks[0]?.last?.rect == preview.rect &&
              plan.marks[0]?.last?.strokes == preview.strokes, "placed ink differs from preview")
        signature = Signature(strokes: [stroke])
        use(.sign)
        view.mouseMoved(with: hover)
        view.keyDown(with: key("", code: 53, modifiers: []))
        check(view.stampPreview == nil && signature == nil, "Escape must clear the signature preview")
        print("PASS: signature hover, matching placement and Escape")
        undo()
        precondition(view.document!.page(at: 0)!.annotations.filter { $0.type != "Popup" }.count == 2)
        redo()
        later()
        let marked = plan.extracting(IndexSet(integer: 1))!.render(source!)!
        let bytes = marked.dataRepresentation()!
        let reopened = PDFDocument(data: bytes)!
        let annotations = reopened.page(at: 0)!.annotations.filter { $0.type != "Popup" }
        check(annotations.count == 3 && annotations.contains { $0.contents == "Review this" },
              "extracted markup is \(annotations.map { ($0.type ?? "", $0.contents ?? "") }), marks \(plan.marks)")
        precondition(annotations.contains { $0.type == "Ink" } && annotations.contains { $0.type == "Highlight" })
        precondition(source!.page(at: 0)!.annotations.isEmpty)
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! bytes.write(to: URL(fileURLWithPath: ".build/Weaver-Markup-Check.pdf"))
        }
        print("PASS: highlight, note, ink, history, reorder and extracted markup round trip")
        print("PASS: window layout, appearance modes, rotate, undo and redo")
    }
}

extension Reader {
    // Prints to a file through the real print system. Nothing reaches a printer.
    func printTest() {
        load(samplePDF(["First", "Second", "Third"]), URL(fileURLWithPath: "Print.pdf"))
        view.setCurrentSelection(view.document!.findString("First", withOptions: []).first!, animate: false)
        highlight()
        use(.text)
        press(CGPoint(x: 100, y: 300))
        view.field!.insertText("Printed box", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.finishEditing()
        navigate(2)
        settle()
        change(.remove)
        navigate(1)
        settle()
        change(.rotate)
        let item = NSApp.mainMenu!.items.compactMap { $0.submenu?.item(withTitle: "Print…") }.first
        check(item?.keyEquivalent == "p" && item?.action == #selector(printPages) && available(#selector(printPages)),
              "Print is missing from the menu")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let job = printJob()!
        check(job.jobTitle == "Print.pdf", "print job is called \(job.jobTitle ?? "nothing")")
        job.showsPrintPanel = false
        job.showsProgressPanel = false
        job.printInfo.jobDisposition = .save
        job.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        check(job.run(), "print job failed")
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! Data(contentsOf: url).write(to: URL(fileURLWithPath: ".build/Weaver-Print-Check.pdf"))
        }
        let paper = PDFDocument(url: url)!
        check(paper.pageCount == 2, "printed \(paper.pageCount) pages")
        let first = paper.page(at: 0)!
        check(first.string?.contains("First") == true && first.string?.contains("Printed box") == true,
              "printed page 1 as \(first.string ?? "")")
        check(paper.page(at: 1)!.string?.contains("Second") == true, "printed page 2 out of order")
        // The highlight is flattened on paper, so look for its yellow.
        let shot = NSBitmapImageRep(data: first.thumbnail(of: NSSize(width: 400, height: 560), for: .mediaBox).tiffRepresentation!)!
        let yellow = (0..<shot.pixelsHigh).contains { y in
            (0..<shot.pixelsWide).contains { x in
                guard let c = shot.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return c.redComponent > 0.9 && c.greenComponent > 0.75 && c.blueComponent < 0.7
            }
        }
        check(yellow, "the highlight did not print")
        print("PASS: printed pages keep edits, order, text boxes and highlights")
    }
}

// Stands in for a live drag session, which needs a real mouse.
final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingSource: Any?
    init(_ board: NSPasteboard, from source: Any?) { draggingPasteboard = board; draggingSource = source }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

extension Reader {
    // Several short pages fit on screen at once, so PDFKit cannot scroll each one to the top.
    func shortPageTest() {
        let strips = PDFDocument()
        for _ in 0..<6 {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 90), for: .mediaBox)
            page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 90), for: .cropBox)
            strips.insert(page, at: strips.pageCount)
        }
        load(strips, URL(fileURLWithPath: "Strips.pdf"))
        settle(0.2)
        var visited = [index]
        for _ in 0..<5 { nextPage(); settle(); visited.append(index) }
        check(visited == [0,1,2,3,4,5], "next page visited \(visited)")
        firstPage()
        settle()
        rail.table.selectRowIndexes(IndexSet(integer: 4), byExtendingSelection: false)
        settle()
        check(index == 4 && rail.selection == IndexSet(integer: 4), "thumbnail 5 chose page \(index + 1)")
        rotate()
        settle()
        check(plan.pages == [0,4,8,12,17,20] && index == 4, "rotated \(plan.pages), now on \(index + 1)")
        print("PASS: navigation and edits target the chosen page when several pages are visible")
    }

    func organizeTest() {
        load(samplePDF(["A", "B", "C", "D"]), URL(fileURLWithPath: "Order.pdf"))
        move(IndexSet([0, 2]), to: 4)
        settle()
        check(plan.pages == [4,12,0,8], "moved pages to \(plan.pages)")
        check(rail.selection == IndexSet([2,3]), "moved selection is \(Array(rail.selection))")
        check(view.document?.page(at: 2)?.string?.contains("A") == true, "page A did not move")
        undo()
        check(plan.pages == [0,4,8,12] && !window.isDocumentEdited, "undo did not restore the order")
        let steps = history.count
        move(IndexSet(integer: 1), to: 2)
        check(history.count == steps && !window.isDocumentEdited, "a drop in place changed history")
        let writer = rail.tableView(rail.table, pasteboardWriterForRow: 2) as? NSPasteboardItem
        check(writer?.string(forType: Rail.pageType) == "2", "thumbnails cannot be dragged")
        let board = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([2, 3].map { rail.tableView(rail.table, pasteboardWriterForRow: $0)! })
        let drag = Drag(board, from: rail.table)
        check(rail.tableView(rail.table, validateDrop: drag, proposedRow: 0, proposedDropOperation: .on) == .move
              && rail.tableView(rail.table, acceptDrop: drag, row: 0, dropOperation: .above), "drop was refused")
        // The move is queued behind the drag session, and a busy Mac can take a while to reach it.
        let deadline = Date().addingTimeInterval(5)
        while history.count == steps, Date() < deadline { settle() }
        settle()
        check(plan.pages == [8,12,0,4] && rail.selection == IndexSet([0,1]), "dropped pages to \(plan.pages)")
        check(rail.tableView(rail.table, validateDrop: Drag(board, from: nil), proposedRow: 0,
                             proposedDropOperation: .above) == [], "accepted pages from another source")
        window.makeFirstResponder(rail.table)
        settle()
        capture("rail-focus")
        let cell = rail.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! ThumbnailCell
        check(cell.focused, "a focused rail looks unfocused")
        window.makeFirstResponder(view)
        check(!cell.focused, "the rail kept its focus tint")
        undo()
        for title in ["About Weaver", "Hide Weaver", "Minimize", "Enter Full Screen", "Split Before Selected Pages…"] {
            check(NSApp.mainMenu!.items.contains { $0.submenu?.item(withTitle: title) != nil }, "missing menu \(title)")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try! samplePDF(["From Finder"]).dataRepresentation()!.write(to: url)
        // A second document joins as a tab and leaves this one alone.
        let before = name, pages = plan.pages, wasEdited = window.isDocumentEdited
        check(desk.open(url) && desk.readers.count == 2, "a second document did not open")
        settle(0.3)
        let second = desk.readers[1]
        check(second.name == url.lastPathComponent && second.plan.pages.count == 1 && name == before && plan.pages == pages
              && window.isDocumentEdited == wasEdited, "opening a second document changed the first")
        check(window.tabbedWindows?.count == 2, "the second document is not a tab")
        check(second.root.bounds.contains(second.view.frame) && second.view.frame.height > 300, "a tab squeezes the page to \(second.view.frame)")
        second.capture("tabs")
        check(desk.open(url) && desk.readers.count == 2, "an open document was opened twice")
        let turn = NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items).first { $0.action == #selector(rotate) }!
        desk.aimMenus(at: second)
        check(turn.target === second, "the menus act on another window")
        second.rotate()
        check(second.window.isDocumentEdited && second.draftFolder != draftFolder && plan.pages == pages, "an edit reached both documents")
        second.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        second.window.close()
        window.makeKeyAndOrderFront(nil)
        desk.aimMenus(at: self)
        settle(1.2)
        check(desk.readers.count == 1 && turn.target === self, "a closed document stayed around")
        print("PASS: multi-page move, drag source, standard menus, and several documents in tabs")
    }

    // Mouse input in page coordinates. PDFView pulls drags off the event queue itself, so queue them first.
    func pull(_ start: CGPoint, _ end: CGPoint, row: Int = 0, clicks: Int = 1) {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            let place = view.convert(view.convert(point, from: view.document!.page(at: row)!), to: nil)
            return NSEvent.mouseEvent(with: type, location: place, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let down = event(.leftMouseDown, start)
        if start != end {
            NSApp.postEvent(event(.leftMouseDragged, CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)), atStart: false)
            NSApp.postEvent(event(.leftMouseDragged, end), atStart: false)
        }
        NSApp.postEvent(event(.leftMouseUp, end), atStart: false)
        view.mouseDown(with: down)
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: nil, inMode: .default, dequeue: true) {
            if next.type == .leftMouseUp { view.mouseUp(with: next) } else { view.mouseDragged(with: next) }
        }
    }
    func press(_ point: CGPoint, row: Int = 0, clicks: Int = 1) { pull(point, point, row: row, clicks: clicks) }
    var middle: (row: Int, point: CGPoint) {
        let p = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let page = view.page(for: p, nearest: true)!
        return (view.document!.index(for: page), view.convert(p, to: page))
    }
    func same(_ a: (row: Int, point: CGPoint), _ b: (row: Int, point: CGPoint)) -> Bool {
        a.row == b.row && hypot(a.point.x - b.point.x, a.point.y - b.point.y) < 3
    }

    func zoomTest() {
        window.setContentSize(NSSize(width: 1040, height: 700))
        load(samplePDF(["One", "Two", "Three", "Four"]), URL(fileURLWithPath: "Zoom.pdf"))
        navigate(2)
        settle()
        fit()
        settle()
        let page = view.document!.page(at: 2)!
        let shown = view.convert(page.bounds(for: .cropBox), from: page)
        check(view.bounds.insetBy(dx: -1, dy: -1).contains(shown) && index == 2, "Fit Page shows \(shown) in \(view.bounds)")
        window.setContentSize(NSSize(width: 900, height: 560))
        root.layoutSubtreeIfNeeded()
        settle()
        let resized = view.convert(page.bounds(for: .cropBox), from: page)
        check(view.bounds.insetBy(dx: -1, dy: -1).contains(resized), "Fit Page was lost on resize: \(resized)")
        zoom(to: 2)
        settle()
        let start = middle
        for modifiers in [NSEvent.ModifierFlags.command, [.command, .shift]] {
            let before = view.scaleFactor
            let typed = modifiers.contains(.shift) ? "+" : "="
            check(NSApp.mainMenu!.performKeyEquivalent(with: key(typed, code: 24, modifiers: modifiers)), "no shortcut for \(typed)")
            settle()
            check(view.scaleFactor > before, "⌘\(typed) did not zoom in")
        }
        check(same(start, middle), "zooming in drifted from \(start) to \(middle)")
        zoom(to: 1.5)
        settle()
        check(same(start, middle), "zooming out drifted from \(start) to \(middle)")
        let corner = NSPoint(x: 500, y: 100)
        let held = view.convert(corner, to: page)
        zoom(to: 3, at: corner)
        settle()
        let now = view.convert(corner, to: page)
        check(hypot(held.x - now.x, held.y - now.y) < 3, "zooming at the pointer moved it from \(held) to \(now)")
        let place = middle
        var marked = newMark(.box, rect: CGRect(x: 100, y: 100, width: 50, height: 50))
        marked.size = 3
        insert(marked, row: 2)
        settle()
        check(same(place, middle) && view.scaleFactor == 3, "adding a mark moved the page to \(middle)")
        rotate()
        settle()
        check(view.scaleFactor == 3 && index == 2, "rotating reset zoom to \(view.scaleFactor), page \(index + 1)")
        for _ in 0..<30 { smaller() }
        check(view.scaleFactor == Self.minScale && !available(#selector(smaller)), "zoom out stops at \(view.scaleFactor)")
        fitWidth()
        undo()
        undo()
        print("PASS: zoom keeps its place, fit modes survive resizing, and edits keep zoom")
    }

    func editingTest() {
        window.setContentSize(NSSize(width: 1040, height: 700))
        load(samplePDF(["Original heading", "Second"]), URL(fileURLWithPath: "Edit.pdf"))
        fit()
        settle()
        note()
        press(CGPoint(x: 400, y: 500))
        check(view.field != nil, "clicking with the note tool opened no editor")
        view.field!.string = "Move me"
        view.finishEditing()
        check(tool == .select && view.picked != nil, "a new note is not ready to move")
        pull(CGPoint(x: 400, y: 500), CGPoint(x: 200, y: 300))
        var box = view.annotation(for: view.picked!)!.bounds
        check(abs(box.midX - 200) < 2 && abs(box.midY - 300) < 2, "note was dragged to \(box)")
        check(history.count == 2, "one drag took \(history.count - 1) undo steps")
        undo()
        box = view.document!.page(at: 0)!.annotations.first { $0 is MarkAnnotation }!.bounds
        check(abs(box.midX - 400) < 2, "undo left the note at \(box)")
        redo()
        view.picked = nil
        press(CGPoint(x: 200, y: 300))
        view.keyDown(with: key("", code: 124, modifiers: [.shift]))
        box = view.annotation(for: view.picked!)!.bounds
        check(abs(box.midX - 210) < 2, "arrow keys moved the note to \(box)")
        press(CGPoint(x: 210, y: 300), clicks: 2)
        check(view.field?.string == "Move me", "double-click did not reopen the note")
        view.field!.string = "Moved"
        view.finishEditing()
        check(plan.marks[0]!.first!.text == "Moved", "note edit was lost")

        textTool()
        press(CGPoint(x: 80, y: 400))
        view.field!.insertText("Hello from a text box", replacementRange: NSRange(location: NSNotFound, length: 0))
        largerSize()
        pickColor(swatches[1])
        settle(0.3)
        capture("typing")
        view.finishEditing()
        var text = plan.marks[0]!.last!
        check(text.text == "Hello from a text box" && text.size == 15 && text.color == Self.palette[1], "text box saved \(text)")
        check(text.rect.width >= text.textSize(width: 10_000).width - 1, "text box is too narrow: \(text.rect)")
        settle()
        root.layoutSubtreeIfNeeded()
        check(!styleBar.isHidden && styleBar.frame.maxY < status.frame.minY, "style bar is missing")
        capture("picked")
        // Drag the lower right handle left so the text has to wrap.
        let frame = view.convert(text.rect, from: view.document!.page(at: 0)!).insetBy(dx: -3, dy: -3)
        let handle = view.convert(NSPoint(x: frame.maxX, y: frame.minY), to: view.document!.page(at: 0)!)
        pull(handle, CGPoint(x: handle.x - 70, y: handle.y))
        let wrapped = plan.marks[0]!.last!
        check(wrapped.rect.width < text.rect.width - 50 && wrapped.rect.height > text.rect.height + 8, "resize gave \(wrapped.rect)")

        editTool()
        press(CGPoint(x: 90, y: 580))
        check(view.field?.string == "Original heading", "Edit Text opened \(view.field?.string ?? "nothing")")
        view.finishEditing()
        check(plan.marks[0]!.count == 2, "leaving a line unchanged still covered it")
        press(CGPoint(x: 90, y: 580))
        view.field!.selectAll(nil)
        view.field!.insertText("Rewritten heading", replacementRange: view.field!.selectedRange())
        pickColor(swatches[1])
        largerSize()
        view.finishEditing()
        let heading = view.document!.page(at: 0)!
        check(plan.marks[0]!.count == 2 && heading.string!.contains("Rewritten heading") && !heading.string!.contains("Original"),
              "restyled heading reads \(heading.string!)")
        let style = heading.document!.findString("Rewritten", withOptions: [])[0].attributedString!.attributes(at: 0, effectiveRange: nil)
        check(abs((style[.font] as! NSFont).pointSize - 30) < 0.1, "restyled heading is \(style)")
        settle()
        press(CGPoint(x: 90, y: 580))
        view.field!.insertText("Too wide " + String(repeating: "to fit ", count: 12), replacementRange: view.field!.selectedRange())
        view.finishEditing()
        text = plan.marks[0]!.last!
        check(plan.marks[0]!.count == 3 && text.fill != nil && coverReasons[text.id] != nil, "text that cannot fit saved \(text)")
        for width in [500, 1040] {
            window.setContentSize(NSSize(width: width, height: 700))
            root.layoutSubtreeIfNeeded()
            check(!styleLabel.isHidden && styleLabel.stringValue.contains("Cover") && root.bounds.contains(styleBar.frame),
                  "a cover is described as \(styleLabel.stringValue) at \(width), in \(styleBar.frame)")
            capture("cover-\(width)")
        }
        fit()
        settle()
        view.picked = Pick(row: 0, target: .mark(text.id))
        text.text = "Short cover"
        text.rect.size.width = 300
        text.rect.size.height = 40
        replace(view.picked!, with: text)
        let family = NSMenuItem(title: "Georgia", action: nil, keyEquivalent: "")
        let bold = NSMenuItem(title: "Bold", action: nil, keyEquivalent: "")
        bold.tag = Int(NSFontTraitMask.boldFontMask.rawValue)
        pickFamily(family)
        toggleTrait(bold)
        check(plan.marks[0]!.last!.font == "Georgia-Bold", "font became \(plan.marks[0]!.last!.font)")
        let wide = plan.marks[0]!.last!
        check(wide.rect.height < wide.textSize(width: 100_000).height * 1.5, "a one-line heading wrapped: \(wide.rect)")
        editTool()
        press(CGPoint(x: wide.rect.midX, y: wide.rect.midY))
        check(view.editingMark?.id == wide.id, "Edit Text stacked a second box on a retyped line")
        view.finishEditing()
        use(.box)
        pull(CGPoint(x: 300, y: 150), CGPoint(x: 420, y: 240))
        use(.pen)
        pull(CGPoint(x: 60, y: 150), CGPoint(x: 160, y: 220))
        use(.select)
        check(plan.marks[0]!.map(\.kind) == [.note, .text, .text, .box, .pen], "marks are \(plan.marks[0]!.map(\.kind))")
        settle()
        capture("edited")
        let reopened = PDFDocument(data: view.document!.dataRepresentation()!)!
        let types = reopened.page(at: 0)!.annotations.compactMap(\.type).filter { $0 != "Popup" }
        check(types.sorted() == ["FreeText", "FreeText", "Ink", "Square", "Text"], "export holds \(types)")
        check(source!.page(at: 0)!.annotations.isEmpty, "marks reached the source")

        // Annotations saved by any app can be moved and deleted too.
        load(reopened, URL(fileURLWithPath: "Reopened.pdf"))
        fit()
        settle()
        // A hollow rectangle is picked by its edge, and by its inside once it is picked. A filled one covers the page.
        func at(_ x: CGFloat) -> Pick? { view.hit(view.convert(CGPoint(x: x, y: 195), from: view.document!.page(at: 0)!)) }
        check(at(360) == nil, "a hollow rectangle from the file blocks the page inside it")
        let edge = at(300)
        guard case .original? = edge?.target else { return check(false, "the edge of a rectangle from the file cannot be picked") }
        view.picked = edge
        check(at(360) == edge, "a picked rectangle cannot be dragged by its inside")
        view.picked = nil
        view.annotation(for: edge!)!.interiorColor = .white
        check(at(360) == edge, "a filled rectangle from the file cannot be picked")
        view.annotation(for: edge!)!.interiorColor = nil
        press(CGPoint(x: 210, y: 300))
        guard case .original? = view.picked?.target else { return check(false, "an existing note cannot be picked") }
        pull(CGPoint(x: 210, y: 300), CGPoint(x: 260, y: 350))
        box = view.annotation(for: view.picked!)!.bounds
        check(abs(box.midX - 260) < 2, "existing note moved to \(box)")
        view.keyDown(with: key("\u{7f}", code: 51, modifiers: []))
        settle()
        check(!view.document!.page(at: 0)!.annotations.contains { $0.type == "Text" }, "existing note was not deleted")
        undo()
        undo()
        box = view.document!.page(at: 0)!.annotations.first { $0.type == "Text" }!.bounds
        check(abs(box.midX - 210) < 2, "undo left the existing note at \(box)")
        check(!window.isDocumentEdited, "undoing everything left the document dirty")
        let savedText = view.document!.page(at: 0)!.annotations.first { $0.type == "FreeText" }!
        let target = CGPoint(x: savedText.bounds.midX, y: savedText.bounds.midY)
        editTool()
        press(target)
        check(view.field?.string == savedText.contents, "reopened text did not become editable")
        view.field!.string = "Updated after reopening"
        view.finishEditing()
        let changed = PDFDocument(data: view.document!.dataRepresentation()!)!
        let boxes = changed.page(at: 0)!.annotations.filter { $0.type == "FreeText" }
        check(boxes.count == 2 && boxes.contains { $0.contents == "Updated after reopening" },
              "editing a reopened text box should replace it once, got \(boxes.map { $0.contents ?? "nil" }) in \(plan.edits)")
        undo()
        selectTool()
        check(!window.isDocumentEdited && view.document!.page(at: 0)!.annotations.contains {
            $0.contents == savedText.contents }, "undo failed to restore imported text")
        rotate()
        fit()
        settle()
        textTool()
        press(CGPoint(x: 250, y: 100))
        view.field!.insertText("Upright on a turned page", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.finishEditing()
        let turned = plan.marks[0]!.last!
        check(turned.turn == 90 && turned.rect.height > turned.rect.width, "text on a turned page is \(turned.rect)")
        settle()
        capture("turned")
        while !history.isEmpty { undo() }
        load(samplePDF(["Drag across these words"]), URL(fileURLWithPath: "Drag.pdf"))
        fit()
        settle()
        highlight()
        check(tool == .highlight, "Highlight did not wait for a drag")
        pull(CGPoint(x: 44, y: 580), CGPoint(x: 200, y: 580))
        settle()
        check(plan.marks[0]?.first?.kind == .highlight, "dragging with Highlight marked nothing")
        use(.select)
        press(CGPoint(x: 80, y: 580))
        check(view.picked != nil, "a highlight cannot be picked")
        deletePicked()
        check(plan.marks[0]?.isEmpty == true, "the highlight was not deleted")
        while !history.isEmpty { undo() }
        print("PASS: add, type, drag, resize, restyle, retype, delete and undo on the page")
    }

    func selectionTest() {
        func pick(_ rows: IndexSet) {
            rail.table.selectRowIndexes(rows, byExtendingSelection: false)
            settle()
        }
        load(samplePDF(["A", "B", "C", "D", "E"]), URL(fileURLWithPath: "Selection.pdf"))
        pick(IndexSet([1, 3]))
        check(index == 1, "view stayed on page \(index + 1), outside the selection")
        rotate()
        settle()
        check(plan.pages == [0,5,8,13,16] && rail.selection == IndexSet([1,3]), "rotate gave \(plan.pages)")
        check(history.count == 1, "one rotate took \(history.count) undo steps")
        let item = NSApp.mainMenu!.items.compactMap { $0.submenu?.items.first { $0.action == #selector(removePage) } }[0]
        check(validateMenuItem(item) && item.title == "Remove 2 Pages", "menu says \(item.title)")
        later()
        settle()
        check(plan.pages == [0,8,16,5,13] && rail.selection == IndexSet([3,4]), "later gave \(plan.pages)")
        check(!available(#selector(later)) && available(#selector(earlier)), "wrong move buttons at the end")
        earlier()
        settle()
        check(plan.pages == [0,8,5,13,16] && rail.selection == IndexSet([2,3]), "earlier gave \(plan.pages)")
        window.makeFirstResponder(rail.table)
        rail.table.keyDown(with: key("\u{7f}", code: 51, modifiers: []))
        settle()
        check(plan.pages == [0,8,16] && rail.selection.count == 1, "Delete left \(plan.pages)")
        undo()
        settle()
        check(plan.pages == [0,8,5,13,16], "one undo did not restore both pages")
        pick(IndexSet(0..<5))
        check(!available(#selector(removePage)), "every page can be removed")
        pick(IndexSet([0, 1]))
        toggleRail()
        check(targets == IndexSet(integer: index), "a hidden selection is still used")
        toggleRail()
        while !history.isEmpty { undo() }
        print("PASS: rotate, move, Delete and menu titles follow the selected pages")
    }

    func focusTest() {
        window.setContentSize(NSSize(width: 1040, height: 650))
        find()
        settle()
        var reached = Set<NSView>()
        var next: NSView? = view
        for _ in 0..<500 {
            next = next?.nextKeyView
            if let next { reached.insert(next) }
        }
        let targets: [NSView] = [rail.table, pageField, search, export] + Array(buttons.values)
        let missed = targets.filter { !$0.isHiddenOrHasHiddenAncestor && !reached.contains($0) }
        check(missed.isEmpty, "Tab never reaches \(missed.map { $0.toolTip ?? $0.className })")
        closeFind()
        print("PASS: Tab loop reaches the rail, toolbar, page field and find bar")
    }
}

func check(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    guard try !condition() else { return }
    FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
    exit(1)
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
    // Copied pages once made PDFKit crash when the document closed.
    try autoreleasepool {
        let copied = PDFDocument()
        for i in 0..<mixed.pageCount { copied.insert(mixed.page(at: i)!.copy() as! PDFPage, at: i) }
        do { _ = try PDFOutput(copied, compress: true) } catch FileProblem.noSavings {}
    }
    // Page coordinates need not start at zero.
    let moved = samplePDF(["Boxes"])
    moved.page(at: 0)!.setBounds(CGRect(x: -60, y: -80, width: 560, height: 760), for: .mediaBox)
    for i in 0..<3 {
        let box = PDFAnnotation(bounds: CGRect(x: 40 + i * 30, y: 300, width: 14, height: 14), forType: .widget, withProperties: nil)
        box.widgetFieldType = .button
        box.widgetControlType = .checkBoxControl
        box.fieldName = "box\(i)"
        box.buttonWidgetStateString = "Yes"
        moved.page(at: 0)!.addAnnotation(box)
    }
    let form = PDFDocument(data: moved.dataRepresentation()!)!, ticked = Plan(count: 1).render(form)!
    ticked.page(at: 0)!.formWidgets[1].buttonWidgetState = .onState
    let saved = try PageFile(try PDFOutput(ticked, originals: [form.page(at: 0)!]).data)
    // The box needs a drawing for both states, or another reader cannot untick it.
    let page = saved.objects[saved.pages()[0]]!.head
    let states = (saved.resolve(page.dict?["Annots"])?.array ?? []).map { item in
        let box = saved.resolve(item)?.dict ?? [:], looks = saved.resolve(saved.resolve(box["AP"])?.dict?["N"])?.dict ?? [:]
        return "\(box["AS"]?.name ?? "none") \(box["V"]?.name ?? "none") \(looks.keys.sorted())"
    }
    precondition(states == ["Off Off [\"Off\", \"Yes\"]", "Yes Yes [\"Off\", \"Yes\"]", "Off Off [\"Off\", \"Yes\"]"], "boxes on a moved page became \(states)")
    // PDFKit's own copies lose this gradient's place, show the menu's code and uncheck the group.
    let look = "<</Type/XObject/Subtype/Form/BBox[0 0 18 18]/Length 0>>\nstream\n\nendstream"
    let list = ["<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[8 0 R 9 0 R]>>>>", "<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2/MediaBox[0 0 300 300]/Resources 5 0 R>>",
        "<</Type/Page/Parent 2 0 R/Contents 6 0 R/Annots[8 0 R 10 0 R 11 0 R]>>", "<</Type/Page/Parent 2 0 R/Contents 7 0 R>>",
        "<</Shading<</S1 12 0 R>>/Font<</F1<</Type/Font/Subtype/Type1/BaseFont/Courier>>/F2<</Type/Font/Subtype/Type1/BaseFont/Times-Roman>>>>>>",
        "<</Length 7>>\nstream\n/S1 sh \nendstream", "<</Length 35>>\nstream\nBT /F2 20 Tf 30 30 Td (Other) Tj ET\nendstream",
        "<</Type/Annot/Subtype/Widget/FT/Ch/Ff 131072/T(menu)/F 4/Rect[20 20 120 40]/DA(/Helv 10 Tf 0 g)/V(200)/Opt[[(100)(One)][(200)(Two)]]>>",
        "<</FT/Btn/Ff 49152/T(group)/V/B/Kids[10 0 R 11 0 R]>>"]
        + ["A", "B"].enumerated().map { "<</Type/Annot/Subtype/Widget/Parent 9 0 R/F 4/Rect[\(20 + $0 * 40) 60 \(38 + $0 * 40) 78]/AS/\($0 == 1 ? "B" : "Off")/AP<</N<</\($1) 13 0 R/Off 13 0 R>>>>>>" }
        + ["<</ShadingType 1/ColorSpace/DeviceGray/Matrix[100 0 0 100 150 150]/Function 14 0 R>>", look,
           "<</FunctionType 4/Domain[0 1 0 1]/Range[0 1]/Length 14>>\nstream\n{pop pop 0.25 }\nendstream"]
    var text = "%PDF-1.4\n", table = "xref\n0 \(list.count + 1)\n0000000000 65535 f \n"
    for (i, object) in list.enumerated() {
        table += String(format: "%010d 00000 n \n", text.utf8.count)
        text += "\(i + 1) 0 obj\n\(object)\nendobj\n"
    }
    text += "\(table)trailer\n<</Root 1 0 R/Size \(list.count + 1)>>\nstartxref\n\(text.utf8.count)\n%%EOF\n"
    let drawn = PDFDocument(data: Data(text.utf8))!, alone = Plan(count: 2).extracting([0])!.render(drawn)!
    let bytes = try PDFOutput(alone).data, reopened = PDFDocument(data: bytes)!, first = reopened.page(at: 0)!, file = try PageFile(bytes)
    precondition(first.formValues == drawn.page(at: 0)!.formValues && first.formValues.map(\.text) == ["Two", "", ""] && first.formValues[2].checked == true, "fields of \(reopened) became \(first.formValues)")
    precondition(alone.page(at: 0)!.formValues[2].checked == true, "exporting unchecked a button on screen")
    let heads = file.objects.values.compactMap(\.head.dict)
    precondition(heads.contains { $0["ShadingType"] != nil && $0["Matrix"]?.array?.count == 6 }, "the gradient moved")
    precondition(heads.contains { $0["FT"]?.name == "Ch" && $0["V"]?.string == Array("200".utf8) }, "the menu lost its code")
    precondition(!heads.contains { $0["BaseFont"]?.name == "Times-Roman" }, "a page brought along what another one shows")
    print("PASS: copied pages keep their own drawing and field values")
    // The same file behind a password, and one that opens freely but does not let its text be copied.
    var limits: [PDFDocumentWriteOption: Any] = [.ownerPasswordOption: "owner", .accessPermissionsOption: 1 + 8 + 64 + 128 as UInt]
    let limited = PDFDocument(data: drawn.dataRepresentation(options: limits)!)!
    limits[.userPasswordOption] = "user"
    let closed = PDFDocument(data: drawn.dataRepresentation(options: limits)!)!
    precondition(closed.isLocked && closed.unlock(withPassword: "user") && limited.isEncrypted && !limited.isLocked && !limited.allowsCopying)
    for guarded in [closed, limited] {
        let bytes = try PDFOutput(Plan(count: 2).render(guarded)!).data, file = try PageFile(bytes)
        precondition(file.objects.values.contains { $0.head.dict?["ShadingType"] != nil && $0.head.dict?["Matrix"]?.array?.count == 6 }, "the gradient of an encrypted file moved")
        precondition(PDFDocument(data: bytes)!.page(at: 1)!.string == "Other", "an encrypted file lost its text")
    }
    // Without page changes the opened file itself is exported, and stays limited.
    limited.page(at: 0)!.formWidgets[0].widgetStringValue = "One"
    let kept = try PDFOutput(limited).data, limitedAgain = PDFDocument(data: kept)!
    precondition(limitedAgain.isEncrypted && !limitedAgain.allowsCopying && limitedAgain.page(at: 0)!.formValues.map(\.text) == ["One", "", ""], "a limited form became \(limitedAgain.page(at: 0)!.formValues)")
    precondition(limitedAgain.unlock(withPassword: "owner") && limitedAgain.allowsCopying, "the owner password no longer works")
    print("PASS: encrypted files keep their own drawing, field values and limits")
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
    let four = directory.appendingPathComponent("four.pdf")
    try PDFOutput(samplePDF(["One", "Two", "Three", "Four"])).write(to: four)
    let part = directory.appendingPathComponent("part.pdf").path
    _ = try Operation(["split", "--output", part, "--pages", "2,4", four.path]).run()
    let parts = (1...3).map { PDFDocument(url: directory.appendingPathComponent("part-\($0).pdf")) }
    check(parts.map { $0?.pageCount } == [1,2,1], "split page counts \(parts.map { $0?.pageCount })")
    check(parts[1]?.page(at: 0)?.string?.contains("Two") == true, "part 2 starts on the wrong page")
    let blocked = directory.appendingPathComponent("blocked-2.pdf")
    try Data("keep".utf8).write(to: blocked)
    for (output, pages) in [("blocked.pdf", "2,4"), ("first.pdf", "1"), ("range.pdf", "5")] {
        let path = directory.appendingPathComponent(output).path
        let result = try? Operation(["split", "--output", path, "--pages", pages, four.path]).run()
        let first = path.replacingOccurrences(of: ".pdf", with: "-1.pdf")
        check(result == nil && !FileManager.default.fileExists(atPath: first), "split \(output) left files behind")
    }
    try check(try Data(contentsOf: blocked) == Data("keep".utf8), "split replaced an existing file")
    print("PASS: split starts, page order, invalid pages and no partial output")
    func call(_ name: String) -> Bool {
        let request = """
        {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"weaver_pdf","arguments":{"operation":"rotate","inputs":["extracted.pdf"],"pages":[1],"output":"\(name)"}}}
        """
        let bytes = try! LocalServer.respond(request, directory: directory)!
        let reply = try! JSONSerialization.jsonObject(with: Data(bytes)) as! [String: Any]
        let result = reply["result"] as! [String: Any]
        return result["isError"] as? Bool != true
    }
    precondition(call("rotated.pdf") && !call("rotated.pdf") && !call("../outside.pdf"))
    let rotated = PDFDocument(url: directory.appendingPathComponent("rotated.pdf"))!
    precondition(rotated.page(at: 0)!.rotation == 90)
    print("PASS: CLI and MCP operations, invalid pages, path limits and existing outputs")
}

extension Reader {
    func formTest() {
        let blank = samplePDF(["Application", "Second"])
        let page = blank.page(at: 0)!
        let text = PDFAnnotation(bounds: CGRect(x: 40, y: 410, width: 180, height: 30),
                                 forType: .widget, withProperties: nil)
        text.widgetFieldType = .text
        text.fieldName = "Example"
        text.widgetStringValue = ""
        page.addAnnotation(text)
        let box = PDFAnnotation(bounds: CGRect(x: 40, y: 375, width: 22, height: 22),
                                forType: .widget, withProperties: nil)
        box.widgetFieldType = .button
        box.widgetControlType = .checkBoxControl
        box.fieldName = "Confirmed"
        box.buttonWidgetStateString = "Yes"
        box.buttonWidgetState = .offState
        page.addAnnotation(box)
        let original = PDFDocument(data: blank.dataRepresentation()!)!
        load(original, URL(fileURLWithPath: "Generated-Form.pdf"))
        let live = view.document!.page(at: 0)!
        check(live.formWidgets.count == 2, "expected two interactive fields")
        live.formWidgets[0].widgetStringValue = "Example value"
        live.formWidgets[1].buttonWidgetState = .onState
        view.annotationsChanged(on: live)
        captureForms()
        check(window.isDocumentEdited, "form edits must trigger discard protection")
        func verify(_ document: PDFDocument, row: Int = 0) {
            let bytes = try! PDFOutput(document).data
            let reopened = PDFDocument(data: bytes)!
            let fields = reopened.page(at: row)!.formWidgets
            check(fields.count == 2 && fields[0].widgetStringValue == "Example value" &&
                  fields[1].buttonWidgetState == .onState, "export lost the entered form data")
        }
        verify(view.document!)
        verify(plan.extracting(IndexSet(integer: 0))!.render(original)!)
        rotate()
        verify(view.document!)
        undo()
        verify(view.document!)
        move(IndexSet(integer: 0), to: 2)
        verify(view.document!, row: 1)
        check(original.page(at: 0)!.formWidgets[0].widgetStringValue != "Example value" &&
              original.page(at: 0)!.formWidgets[1].buttonWidgetState == .offState, "changed source widget")
        print("PASS: form text and checkbox survive export, extraction, rotate, undo and move")
    }
}
