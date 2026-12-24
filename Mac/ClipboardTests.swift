import PDFKit

extension Reader {
    func clipboardTest() {
        clipboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { clipboard.releaseGlobally(); clipboard = .general; Reader.copied = nil }
        window.setContentSize(NSSize(width: 1040, height: 760))
        load(samplePDF(["One", "Two", "Three"]), URL(fileURLWithPath: "Sign.pdf"))
        rail.select(IndexSet(integer: 2))
        change(.rotate)
        navigate(0)
        fit()
        settle(0.2)
        func item(_ title: String) -> NSMenuItem { NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == title }! }
        func choose(_ title: String) {
            let item = item(title)
            let target = (item.target ?? window.firstResponder) as? NSObject
            check(target === view || target === self, "\(title) goes to \(String(describing: target))")
            check(target === view ? view.validateMenuItem(item) : validateMenuItem(item), "\(title) is disabled")
            _ = target?.perform(item.action!, with: item)
            settle()
        }
        window.makeFirstResponder(view)
        check(!view.validateMenuItem(item("Paste")) && !view.validateMenuItem(item("Copy")), "Copy or Paste is on with nothing to use")

        var ink = newMark(.signature, rect: CGRect(x: 200, y: 400, width: 120, height: 40))
        ink.strokes = [[CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 1), CGPoint(x: 1, y: 0.2)]]
        insert(ink, row: 0)
        settle()
        let page = view.document!.page(at: 0)!

        // The pointer says what a drag would do.
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { view.convert(CGPoint(x: x, y: y), from: page) }
        let corners = [at(200, 400), at(320, 400), at(320, 440), at(200, 440)]
        check(corners.map { view.corner(at: $0) } == [0, 1, 2, 3], "corners are \(corners.map { view.corner(at: $0) })")
        for point in corners { check(view.cursor(at: point) != nil && view.cursor(at: point) != .openHand, "a corner shows a hand") }
        check(view.cursor(at: at(260, 420)) == .openHand, "the middle of a signature does not show a hand")
        check(view.cursor(at: at(400, 600)) == nil, "empty paper shows a special pointer")

        choose("Copy")
        check(clipboard.data(forType: .png).flatMap(NSBitmapImageRep.init)?.pixelsWide ?? 0 > 400, "other apps get no picture of the ink")
        choose("Paste")
        choose("Paste")
        let marks = plan.marks[0]!
        check(marks.count == 3 && marks.allSatisfy { $0.strokes == ink.strokes } && Set(marks.map(\.id)).count == 3, "pasting twice gave \(marks.count) marks")
        check(marks[1].rect.origin == CGPoint(x: 214, y: 386) && marks[2].rect.origin == CGPoint(x: 228, y: 372), "copies are at \(marks.map(\.rect.origin))")
        check(view.picked == Pick(row: 0, target: .mark(marks[2].id)), "the new copy is not picked")

        navigate(1)
        settle(0.2)
        choose("Paste")
        check(plan.marks[1]?.first?.rect == ink.rect, "another page got \(String(describing: plan.marks[1]?.first?.rect))")
        choose("Cut")
        check(plan.marks[1]?.isEmpty != false && view.picked == nil, "Cut left the mark")
        navigate(0)
        settle(0.2)

        // One step puts it on every page, upright on the turned one.
        view.picked = Pick(row: 0, target: .mark(ink.id))
        choose("Add to All Pages")
        let turned = plan.marks[2]?.first
        check(plan.marks[1]?.count == 1 && turned?.rect.size == CGSize(width: 40, height: 120) && turned?.rect.midX == 260, "the turned page got \(String(describing: turned?.rect))")
        undo()
        check(plan.marks[1]?.isEmpty != false && plan.marks[2]?.isEmpty != false && plan.marks[0]?.count == 3, "one undo did not remove them all")
        navigate(0)
        settle(0.2)

        view.picked = Pick(row: 0, target: .mark(ink.id))
        choose("Duplicate")
        check(plan.marks[0]?.count == 4, "Duplicate gave \(plan.marks[0]?.count ?? 0) marks")
        undo()

        // Option leaves the original where it was.
        view.picked = nil
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: .option, timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: mouse(.leftMouseDown, at(206, 420)))
        view.mouseDragged(with: mouse(.leftMouseDragged, at(206, 560)))
        view.mouseUp(with: mouse(.leftMouseUp, at(206, 560)))
        settle()
        check(plan.marks[0]?.count == 4 && plan.marks[0]?.first?.rect == ink.rect && abs(plan.marks[0]!.last!.rect.minY - 540) < 1,
              "an Option drag left \(plan.marks[0]!.map(\.rect))")
        check(page.annotations.filter { $0 is MarkAnnotation }.count == 4, "the page shows \(page.annotations.count) marks")

        // Right-click picks what is under it, and Paste lands there.
        let menu = view.menu(for: mouse(.rightMouseDown, at(260, 560)))!
        check(menu.items.map(\.title) == ["Cut", "Copy", "Paste", "Duplicate", "Add to All Pages", "", "Delete"], "the menu has \(menu.items.map(\.title))")
        let here = view.menu(for: mouse(.rightMouseDown, at(400, 200)))!.items[0]
        check(here.title == "Paste" && view.validateMenuItem(here), "no Paste on empty paper")
        view.pasteHere(here)
        check(abs(plan.marks[0]!.last!.rect.midX - 400) < 1 && abs(plan.marks[0]!.last!.rect.midY - 200) < 1, "pasted at \(plan.marks[0]!.last!.rect)")

        // Text copied elsewhere becomes a text box, and replaces the copied mark.
        clipboard.clearContents()
        clipboard.setString("Jalan Ampang\nKuala Lumpur", forType: .string)
        choose("Paste")
        let text = plan.marks[0]!.last!
        check(text.kind == .text && text.text == "Jalan Ampang\nKuala Lumpur" && page.bounds(for: .cropBox).contains(text.rect), "pasted text gave \(text)")
        view.picked = nil
        capture("signing")
        print("PASS: signatures copy, paste, duplicate and repeat, and the pointer shows how a drag resizes")
    }
}
