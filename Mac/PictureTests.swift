import PDFKit

extension Reader {
    // Pictures from files, the clipboard and typed names, on upright and turned pages.
    func pictureTest() {
        let shared = clipboard
        clipboard = NSPasteboard(name: NSPasteboard.Name("weaver-picture-test-\(getpid())"))
        defer { clipboard.releaseGlobally(); clipboard = shared }
        load(samplePDF(["One", "Two"]), URL(fileURLWithPath: "Picture.pdf"))

        // Red on the left, blue on the right, clear below: enough to see a wrong turn or a lost background.
        let context = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 100, width: 200, height: 100))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 200, y: 100, width: 200, height: 100))
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try! png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        func colors(_ page: PDFPage, _ mark: Markup) -> [String] {
            // Quarters of the picture as the reader sees them: top left, top right, bottom left.
            let size = page.rotation % 180 == 0 ? CGSize(width: 1000, height: 1360) : CGSize(width: 1360, height: 1000)
            let shot = NSBitmapImageRep(data: page.thumbnail(of: size, for: .cropBox).tiffRepresentation!)!
            let box = mark.rect.applying(page.transform(for: .cropBox)), width = page.rotation % 180 == 0 ? 500.0 : 680.0
            let k = CGFloat(shot.pixelsWide) / width
            return [(0.25, 0.75), (0.75, 0.75), (0.25, 0.25)].map { x, y in
                let c = shot.colorAt(x: Int((box.minX + box.width * x) * k), y: shot.pixelsHigh - Int((box.minY + box.height * y) * k))!.usingColorSpace(.sRGB)!
                return c.redComponent > 0.8 && c.greenComponent > 0.8 ? "white" : c.redComponent > c.blueComponent ? "red" : "blue"
            }
        }

        addPicture(url)
        settle()
        let first = plan.marks[0]!.last!
        check(first.kind == .image && abs(first.rect.width / first.rect.height - 2) < 0.01 && first.rect.width <= 350, "an added image has the frame \(first.rect)")
        check(colors(view.document!.page(at: 0)!, first) == ["red", "blue", "white"], "an added image shows \(colors(view.document!.page(at: 0)!, first))")
        check(styleBar.subviews.contains { !$0.isHidden && $0.toolTip == "Delete (⌫)" } && swatches.allSatisfy(\.isHidden), "the bar over a picture is wrong")

        // Resizing keeps the shape.
        settle()
        let gap = 3 / view.scaleFactor
        pull(CGPoint(x: first.rect.maxX + gap, y: first.rect.maxY + gap), CGPoint(x: first.rect.maxX - 80, y: first.rect.maxY - 10))
        let small = plan.marks[0]!.last!.rect
        check(small.width < first.rect.width - 20 && abs(small.width / small.height - 2) < 0.02, "a resized image has the frame \(small)")

        // Pasted from another app, onto a turned page.
        navigate(1)
        rotate()
        settle(0.2)
        clipboard.clearContents()
        clipboard.setData(png, forType: .png)
        view.paste(nil)
        let turned = plan.marks[1]!.last!
        let side = view.document!.page(at: 1)!
        check(turned.turn == 90 && turned.rect.height > turned.rect.width && colors(side, turned) == ["red", "blue", "white"],
              "an image pasted on a turned page shows \(colors(side, turned)) in \(turned.rect)")

        // A typed signature is a picture without a background, and is placed upright too.
        let sheet = SignatureSheet(canSave: false)
        sheet.ways.selectedSegment = 1
        sheet.inks.selectedSegment = 1
        sheet.pad.words = "Aminah binti Yusof"
        for style in SignaturePad.fonts.indices {
            sheet.styles.selectItem(at: style)
            sheet.change()
            guard let image = sheet.pad.signature?.picture else { check(false, "style \(style) made no signature"); continue }
            let bits = NSBitmapImageRep(cgImage: image)
            var edges = 0
            for x in 0..<bits.pixelsWide { for y in [0, bits.pixelsHigh - 1] where bits.colorAt(x: x, y: y)!.alphaComponent > 0.1 { edges += 1 } }
            check(edges == 0 && image.width > 500, "style \(style) is cut off: \(edges) pixels at its edge, \(image.width) wide")
        }
        // Every way to sign fits its sheet.
        for way in [2, 0, 1] {
            sheet.ways.selectedSegment = way
            sheet.change()
            sheet.pad.strokes = [Self.tickStrokes[0]]
            let shown = sheet.subviews.filter { !$0.isHidden && $0 !== sheet.problem }
            for (i, a) in shown.enumerated() {
                check(sheet.bounds.insetBy(dx: -8, dy: 0).contains(a.frame), "\(a) leaves the signature sheet")
                for b in shown[(i + 1)...] { check(!a.frame.insetBy(dx: 4, dy: 4).intersects(b.frame.insetBy(dx: 4, dy: 4)), "\(a) and \(b) overlap") }
            }
            if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
                let host = NSWindow(contentRect: sheet.bounds.insetBy(dx: -20, dy: -20), styleMask: .titled, backing: .buffered, defer: false)
                host.isReleasedWhenClosed = false
                host.contentView!.addSubview(sheet)
                sheet.setFrameOrigin(NSPoint(x: 20, y: 20))
                host.makeKeyAndOrderFront(nil)
                settle(0.5)
                let shot = Process()
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-o", "-l", String(host.windowNumber), ".build/sheet-\(way).png"]
                try! shot.run()
                shot.waitUntilExit()
                sheet.removeFromSuperview()
                sheet.setFrameOrigin(.zero)
                host.orderOut(nil)
                window.makeKeyAndOrderFront(nil)
            }
        }
        signature = sheet.pad.signature
        use(.sign)
        navigate(0)
        settle(0.2)
        press(CGPoint(x: 250, y: 200))
        let typed = plan.marks[0]!.last!
        check(typed.kind == .signature && typed.picture?.width == sheet.pad.signature?.picture?.width && typed.rect.width <= 162.5, "the typed signature was placed as \(typed.kind) in \(typed.rect)")

        // Drawn ink is cropped to itself, so the frame fits it.
        sheet.ways.selectedSegment = 0
        sheet.change()
        sheet.pad.strokes = [[CGPoint(x: 0.4, y: 0.4), CGPoint(x: 0.5, y: 0.6), CGPoint(x: 0.6, y: 0.4)]]
        let drawn = sheet.pad.signature!, all = drawn.strokes.joined()
        check(all.map(\.x).min()! < 0.01 && all.map(\.x).max()! > 0.99 && all.map(\.y).max()! > 0.99 && drawn.shape > 2 && drawn.shape < 8,
              "drawn ink spans \(all.map(\.x).min()!)...\(all.map(\.x).max()!) with shape \(drawn.shape)")

        // The exported file holds the pictures, and other marks and pages are untouched.
        let output = try! PDFOutput(view.document!, originals: plan.originals(in: source!))
        let saved = PDFDocument(data: output.data)!
        check(saved.page(at: 0)!.annotations.filter { $0.type == "Stamp" }.count == 2 && saved.page(at: 1)!.annotations.contains { $0.type == "Stamp" }, "the export lost a picture")
        check(colors(saved.page(at: 1)!, turned) == ["red", "blue", "white"], "the exported picture shows \(colors(saved.page(at: 1)!, turned))")
        check(output.data.range(of: Data(NSFullUserName().utf8)) == nil, "the export names the account")

        // A photo is stored as a JPEG, not as raw pixels.
        let noise = CGContext(data: nil, width: 1600, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for i in 0..<4000 {
            noise.setFillColor(CGColor(srgbRed: CGFloat(i * 37 % 256) / 255, green: CGFloat(i * 91 % 256) / 255, blue: CGFloat(i * 53 % 256) / 255, alpha: 1))
            noise.fill(CGRect(x: i * 71 % 1600, y: i * 131 % 1200, width: 90, height: 60))
        }
        let photo = NSBitmapImageRep(cgImage: noise.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
        let picture = readPicture(photo)!
        insertPicture(picture.image, size: picture.size, row: 0, at: nil)
        let heavy = try! PDFOutput(view.document!, originals: plan.originals(in: source!)).data.count - output.data.count
        check(heavy < photo.count * 2, "a \(photo.count) byte photo added \(heavy) bytes")

        // The page on screen, its thumbnail and the saved file must agree, also when a page is cropped or turned.
        for turn in [0, 90, 180, 270] {
            let trimmed = samplePDF(["Cropped"])
            trimmed.page(at: 0)!.setBounds(CGRect(x: 60, y: 40, width: 400, height: 600), for: .cropBox)
            trimmed.page(at: 0)!.rotation = turn
            load(PDFDocument(data: trimmed.dataRepresentation()!)!, URL(fileURLWithPath: "Cropped.pdf"))
            fit()
            let paint = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            insert(Markup(kind: .text, rect: CGRect(x: 100, y: 90, width: 60, height: 120), color: paint, size: 12, text: "x", fill: paint), row: 0, pick: false)
            settle(0.4)
            let page = view.document!.page(at: 0)!, mark = plan.marks[0]![0]
            let size = turn % 180 == 0 ? CGSize(width: 400, height: 600) : CGSize(width: 600, height: 400)
            func red(_ shot: NSBitmapImageRep, _ scale: CGFloat) -> CGRect {
                var found = CGRect.null
                for x in 0..<shot.pixelsWide { for y in 0..<shot.pixelsHigh {
                    let c = shot.colorAt(x: x, y: y)!
                    if c.alphaComponent > 0.9, c.redComponent > 0.85, c.greenComponent < 0.3, c.blueComponent < 0.3 {
                        found = found.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(shot.pixelsHigh - 1 - y) / scale, width: 1 / scale, height: 1 / scale))
                    }
                } }
                return found
            }
            func near(_ a: CGRect, _ b: CGRect) -> Bool {
                !a.isNull && abs(a.minX - b.minX) < 2.5 && abs(a.minY - b.minY) < 2.5 && abs(a.maxX - b.maxX) < 2.5 && abs(a.maxY - b.maxY) < 2.5
            }
            let wanted = mark.rect.applying(page.transform(for: .cropBox))
            let saved = PDFDocument(data: try! PDFOutput(view.document!, originals: plan.originals(in: source!)).data)!.page(at: 0)!
            for (name, page) in [("thumbnail", page), ("saved file", saved)] {
                let shot = NSBitmapImageRep(data: page.thumbnail(of: size, for: .cropBox).tiffRepresentation!)!
                let found = red(shot, CGFloat(shot.pixelsWide) / size.width)
                check(near(found, wanted), "turned \(turn), the \(name) has the mark at \(found.integral), not \(wanted.integral)")
            }
            // On screen each mark has a layer of its own, which its drawing must fill.
            func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
            let layer = layers(view.layer!).first { String(describing: type(of: $0)) == "PDFPageLayerAnnotationEffect" }!
            let screen = CGContext(data: nil, width: Int(layer.bounds.width), height: Int(layer.bounds.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            layer.render(in: screen)
            let seen = red(NSBitmapImageRep(cgImage: screen.makeImage()!), 1)
            check(near(seen, CGRect(origin: .zero, size: layer.bounds.size)), "turned \(turn), the mark fills \(seen) of its layer, \(layer.bounds.size)")
            if turn == 90 { capture("cropped") }
        }

        // Up to six signatures, in a Keychain entry only this test uses.
        SignatureStore.service = "local.weaver.pdf.test.\(getpid())"
        defer { try? SignatureStore.removeAll() }
        let two = [drawn, Signature(picture: typed.picture)]
        do {
            try SignatureStore.save(two)
            let back = try SignatureStore.load()
            check(back.count == 2 && back[0] == two[0] && back[1].picture?.width == typed.picture?.width, "saved signatures came back different")
            let menu = signatureMenu(back)
            check(menu.items.filter { $0.action == #selector(useSaved) }.count == 2 && menu.items.contains { $0.action == #selector(newSignature) }, "the signature menu is incomplete")
        } catch { print("SKIP: Keychain is not available here: \(error.localizedDescription)") }
        print("PASS: images and signatures from files, the clipboard and typing stay sharp, clear and upright")
    }
}
