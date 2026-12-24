import PDFKit

extension Reader {
    // Marks must be as sharp as the page around them, at any zoom, right after they are placed.
    func sharpTest() {
        window.setContentSize(NSSize(width: 1040, height: 700))
        load(PDFDocument(data: plainPDF(invoice, pages: 3))!, URL(fileURLWithPath: "Sharp.pdf"))
        settle()
        colors = [:]
        sizes = [:]
        func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
        func inspect(_ step: String, marks: Int) {
            settle(0.4)
            let wanted = view.scaleFactor * window.backingScaleFactor
            let found = layers(view.layer!).filter { String(describing: type(of: $0)) == "PDFPageLayerAnnotationEffect" }
            check(found.count >= marks, "\(step): found \(found.count) of \(marks) mark layers")
            for layer in found where layer.bounds.width * layer.bounds.height * wanted * wanted < 16_000_000 {
                check(layer.contentsScale >= wanted * 0.99, "\(step): a mark is drawn at \(layer.contentsScale)x on a page at \(wanted)x")
            }
        }
        view.scaleFactor = 1.5
        textTool()
        press(CGPoint(x: 100, y: 630))
        view.field!.insertText("Typed text", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.keyDown(with: key("\u{1b}", code: 53, modifiers: []))
        view.finishEditing()
        inspect("after Escape", marks: 1)
        insert(Markup(kind: .check, rect: CGRect(x: 230, y: 615, width: 20, height: 20), color: .black, size: 1.6, strokes: Reader.tickStrokes), row: 0, pick: false)
        insert(Markup(kind: .signature, rect: CGRect(x: 300, y: 615, width: 60, height: 30), color: .blue, size: 1.6, strokes: Reader.crossStrokes), row: 0, pick: false)
        insert(Markup(kind: .highlight, rect: CGRect(x: 72, y: 655, width: 90, height: 16), color: .yellow, lines: [CGRect(x: 72, y: 655, width: 90, height: 16)]), row: 0, pick: false)
        inspect("with ink", marks: 3)
        view.scaleFactor = 3
        view.go(to: CGRect(x: 60, y: 580, width: 300, height: 100), on: view.document!.page(at: 0)!)
        inspect("zoomed in", marks: 3)
        capture("sharp")
        change(.rotate)
        inspect("after a page change", marks: 3)
        while !history.isEmpty { undo() }

        // macOS caches app icons by size and once kept the old logo at the size dialogs use.
        let icon = NSAlert().icon!
        var stale = [Int]()
        for size in [32, 64, 96, 128, 192, 256] {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
            NSGraphicsContext.restoreGraphicsState()
            // The mask's tile is dark below its antennae's corners. The old logo was white there.
            if rep.colorAt(x: size / 6, y: size / 2)!.usingColorSpace(.deviceRGB)!.redComponent > 0.4 { stale.append(size) }
        }
        check(stale.isEmpty, "dialogs show another logo at \(stale)")
        check(icon.representations.contains { $0 is NSBitmapImageRep }, "dialogs take the logo from the macOS cache")
        print("PASS: marks are as sharp as the page after typing, zooming and page changes, and dialogs show the logo")
    }
}
