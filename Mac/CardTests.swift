import CoreImage
import PDFKit

extension Reader {
    func cardTest() {
        // Two made-up cards, photographed at an angle on a table. The back lies upside down.
        func photo(_ words: String, _ spots: [CGPoint]) -> Data {
            func canvas(_ width: Int, _ height: Int) -> CGContext {
                CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            }
            let card = canvas(1000, 631)
            card.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1000, height: 631), cornerWidth: 37, cornerHeight: 37, transform: nil))
            card.clip()
            card.setFillColor(CGColor(srgbRed: 0.8, green: 0.9, blue: 0.96, alpha: 1))
            card.fill(CGRect(x: 0, y: 0, width: 1000, height: 631))
            // Red at the top left tells which way up it is.
            card.setFillColor(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1))
            card.fill(CGRect(x: 50, y: 480, width: 100, height: 100))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: card, flipped: false)
            (words as NSString).draw(at: CGPoint(x: 180, y: 300), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 56)])
            let table = canvas(1600, 1200), area = CGRect(x: 0, y: 0, width: 1600, height: 1200)
            table.setFillColor(CGColor(srgbRed: 0.45, green: 0.33, blue: 0.24, alpha: 1))
            table.fill(area)
            let view = CIFilter(name: "CIPerspectiveTransform")!
            view.setValue(CIImage(cgImage: card.makeImage()!), forKey: kCIInputImageKey)
            for (key, spot) in zip(["inputTopLeft", "inputTopRight", "inputBottomRight", "inputBottomLeft"], spots) { view.setValue(CIVector(cgPoint: spot), forKey: key) }
            table.draw(CIContext().createCGImage(view.outputImage!, from: area)!, in: area)
            return NSBitmapImageRep(cgImage: table.makeImage()!).representation(using: .png, properties: [:])!
        }
        let front = photo("SAMPLE FRONT", [CGPoint(x: 260, y: 960), CGPoint(x: 1330, y: 1030), CGPoint(x: 1400, y: 350), CGPoint(x: 220, y: 290)])
        let back = photo("SAMPLE BACK", [CGPoint(x: 1300, y: 250), CGPoint(x: 290, y: 260), CGPoint(x: 300, y: 900), CGPoint(x: 1310, y: 880)])

        let sheet = CardSheet(PurposeSheet("Untuk Kegunaan ... Sahaja", dated: false)), alert = cardAlert(sheet)
        check(!sheet.confirm!.isEnabled, "a copy can be made without a photo")
        check(!sheet.wells[0].read(Data("no".utf8)) && sheet.wells[0].read(front) && sheet.wells[1].read(back), "the photos were not read")
        check(!sheet.confirm!.isEnabled, "a copy can be made without its purpose")
        sheet.crossed.performClick(nil)
        check(sheet.confirm!.isEnabled && !sheet.purpose.purpose.isEnabled, "a copy without a palang needs a purpose")
        sheet.crossed.performClick(nil)
        sheet.purpose.purpose.stringValue = "Untuk Kegunaan PDRM Sahaja"
        sheet.purpose.check()
        check(sheet.confirm!.isEnabled, "a purpose does not turn the button on")

        // Whether a card shows red at its top left, and nothing of the table at its edges.
        func upright(_ card: CGImage?) -> Bool {
            guard let card else { return false }
            let image = NSBitmapImageRep(cgImage: card), w = card.width, h = card.height
            func color(_ x: Double, _ y: Double) -> NSColor { image.colorAt(x: Int(Double(w) * x), y: Int(Double(h) * y))! }
            let mark = color(0.1, 0.16)
            return mark.redComponent > 0.6 && mark.greenComponent < 0.3 &&
                [(0.5, 0.012), (0.5, 0.988), (0.01, 0.5), (0.99, 0.5)].allSatisfy { color($0.0, $0.1).blueComponent > 0.7 }
        }
        check(upright(sheet.wells[0].card), "the front is not straight: \(sheet.wells[0].corners)")
        check(!upright(sheet.wells[1].card), "the back is upright already")
        sheet.wells[1].turn()
        check(upright(sheet.wells[1].card), "Turn did not put the back upright: \(sheet.wells[1].corners)")

        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            RunLoop.main.perform(inModes: [.modalPanel]) {
                RunLoop.main.run(mode: .modalPanel, before: Date().addingTimeInterval(0.6))
                let shot = Process(), frame = alert.window.frame
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-R\(Int(frame.minX)),\(Int(NSScreen.screens[0].frame.height - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))", ".build/card-sheet.png"]
                try? shot.run()
                shot.waitUntilExit()
                NSApp.stopModal(withCode: .alertSecondButtonReturn)
            }
            _ = alert.runModal()
            alert.window.orderOut(nil)
        }

        let (page, places) = sheet.page()!
        showCards(page, places, purpose: "Untuk Kegunaan PDRM Sahaja")
        check(places.count == 2 && places.allSatisfy { abs($0.width / 72 * 25.4 - 85.6) < 0.1 && abs($0.height / 72 * 25.4 - 54) < 0.1 }, "the cards are at \(places)")
        check(plan.marks[0]?.map(\.kind) == [.palang, .palang] && window.isDocumentEdited, "the copy has \(plan.marks[0]?.count ?? 0) cross-marks")
        settle(0.3)
        capture("card-copy")
        // Nothing dark, which here is the table, on the outer edge of a card where no cross-mark is drawn.
        let seen = view.document!.page(at: 0)!.pixels()
        for place in places {
            let rows = stride(from: place.minY + 40, to: place.maxY - 40, by: 1).map { Int((841.89 - $0) * 2) }
            check(rows.allSatisfy { seen.colorAt(x: Int(place.minX * 2) + 2, y: $0)!.blueComponent > 0.6 }, "the table shows beside a card")
        }
        let output = try! PDFOutput(view.document!), made = PDFDocument(data: output.data)!.page(at: 0)!
        check(made.annotations.isEmpty && made.string!.components(separatedBy: "PDRM").count == 3, "the exported copy reads \(made.string!)")
        check(output.data.count < 1_500_000, "the copy takes \(output.data.count) bytes")
        sheet.wells[1].clear()
        check(sheet.page()?.1.count == 1, "a copy of the front alone was not made")
        window.isDocumentEdited = false
        print("PASS: photos of a card become one straight, cross-marked page at real size")
    }
}
