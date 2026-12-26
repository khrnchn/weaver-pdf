import PDFKit

extension Reader {
    // A mark looks the same while it moves as after it is dropped, and PDFKit redraws nothing in between.
    func dragTest() {
        window.setContentSize(NSSize(width: 1040, height: 700))
        load(PDFDocument(data: plainPDF("", pages: 1))!, URL(fileURLWithPath: "Drag.pdf"))
        typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let shot = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Shot.self)
        let picture = NSImage(size: CGSize(width: 40, height: 20), flipped: false) { NSColor.orange.setFill(); $0.fill(); NSColor.blue.setFill(); CGRect(x: 0, y: 0, width: 20, height: 10).fill(); return true }
            .cgImage(forProposedRect: nil, context: nil, hints: nil)!
        for turn in [0, 90] {
            if turn == 90 { rotate() }
            view.scaleFactor = 1.25
            let page = view.document!.page(at: 0)!
            view.go(to: CGRect(x: 100, y: 500, width: 200, height: 200), on: page)
            settle()
            let area = CGRect(x: 180, y: 560, width: 100, height: 50)
            for mark in [Markup(kind: .text, rect: area, color: .red, size: 20, text: "Move me"),
                         Markup(kind: .text, rect: area, color: .red, size: 20, text: "Turned", fill: .yellow, turn: 90),
                         Markup(kind: .signature, rect: area, color: .blue, size: 2, strokes: Self.crossStrokes),
                         Markup(kind: .image, rect: area, color: .black, picture: picture),
                         Markup(kind: .box, rect: area, color: .red, size: 3), Markup(kind: .redact, rect: area, color: .black),
                         Markup(kind: .note, rect: CGRect(x: 200, y: 570, width: 24, height: 24), color: .orange, text: "Note"),
                         Markup(kind: .palang, rect: area, color: .blue, size: 1, text: "Test only")] {
                insert(mark, row: 0)
                settle()
                let from = CGPoint(x: plan.marks[0]!.last!.rect.midX, y: plan.marks[0]!.last!.rect.midY)
                func mouse(_ type: NSEvent.EventType, _ step: CGFloat) -> NSEvent {
                    let point = view.convert(view.convert(CGPoint(x: from.x + step * 4, y: from.y + step * 4), from: page), to: nil)
                    return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                func pixels() -> [UInt8] {
                    window.displayIfNeeded()
                    let image = shot(.null, 8, UInt32(window.windowNumber), 1)!.takeRetainedValue()
                    let seen = view.convert(view.bounds, to: nil), scale = window.backingScaleFactor
                    // Leave out the floating style bar.
                    let part = image.cropping(to: CGRect(x: seen.minX * scale, y: (window.frame.height - seen.maxY) * scale, width: seen.width * scale, height: (seen.height - 90) * scale))!
                    var data = [UInt8](repeating: 0, count: part.width * part.height)
                    CGContext(data: &data, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
                        .draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
                    return data
                }
                let start = pixels()
                view.mouseDown(with: mouse(.leftMouseDown, 0))
                view.mouseDragged(with: mouse(.leftMouseDragged, 1))
                let shown = page.annotations
                for step in 2...5 { view.mouseDragged(with: mouse(.leftMouseDragged, CGFloat(step))); settle(0.02) }
                check(view.lifted != nil && page.annotations == shown, "\(mark.kind) at \(turn)°: dragging gave PDFKit something to redraw")
                settle(0.1)
                let held = pixels()
                view.mouseUp(with: mouse(.leftMouseUp, 5))
                settle(0.4)
                let dropped = pixels()
                func apart(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { abs(Int($0) - Int($1)) > 60 }.count }
                check(view.lifted == nil && apart(start, dropped) > 200, "\(mark.kind) at \(turn)° was not moved")
                check(apart(held, dropped) * 10 < apart(start, dropped), "\(mark.kind) at \(turn)° looks different while dragged: \(apart(held, dropped)) of \(apart(start, dropped)) pixels")
                deletePicked()
            }
        }
        while !history.isEmpty { undo() }
        print("PASS: marks keep their look while they are dragged")
    }
}
