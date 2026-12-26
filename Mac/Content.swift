import PDFKit

struct TextProblem: LocalizedError {
    static let hidden = "This is the hidden text layer of a scan."      // The same words as in core/text.blood.
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

struct TextStyle {
    var font: String?
    var scale: CGFloat = 1
    var color: NSColor?
}

extension String {
    // Compatibility forms make ligatures and their letters compare equal.
    var visibleScalars: [Unicode.Scalar] { precomposedStringWithCompatibilityMapping.unicodeScalars.filter { !$0.properties.isWhitespace } }
}

extension NSFont {
    // The installed font closest to an embedded one, for letters its subset lacks.
    static func installed(like name: String, flags: Int64) -> NSFont {
        if let font = NSFont(name: name, size: 100), !name.hasPrefix(".") { return font }
        let manager = NSFontManager.shared
        if name.hasPrefix(".") || name.hasPrefix("SF") {
            // Quartz names the system font after its variation axes, with the weight as 16.16 hex.
            let weight = name.range(of: "wght[0-9A-F]+", options: .regularExpression)
                .flatMap { Int(name[$0].dropFirst(4), radix: 16) }.map { $0 >> 16 } ?? (name.contains("Bold") ? 700 : 400)
            return .systemFont(ofSize: 100, weight: weight >= 700 ? .bold : weight >= 600 ? .semibold : weight >= 500 ? .medium
                               : weight <= 300 ? .light : .regular)
        }
        var font = NSFont(name: flags & 1 != 0 ? "Courier New" : flags & 2 != 0 ? "Times New Roman" : "Helvetica", size: 100)!
        if name.contains("Bold") || name.contains("Black") { font = manager.convert(font, toHaveTrait: .boldFontMask) }
        if flags & 64 != 0 || name.contains("Italic") || name.contains("Oblique") { font = manager.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}

extension PDFPage {
    // Return a one-page document where `old`, found within `bounds`, reads `new`. Neither page nor file changes.
    // Throws when the result would be anything other than that single change.
    func replacing(_ old: String, in bounds: CGRect, with new: String, style: TextStyle? = nil) throws -> PDFDocument {
        _ = annotations.count
        let single = PDFDocument()
        guard let copy = copy() as? PDFPage else { throw TextProblem("This page cannot be copied.") }
        single.insert(copy, at: 0)
        guard let normal = single.dataRepresentation(), let before = PDFDocument(data: normal)?.page(at: 0)?.string else {
            throw TextProblem("This page cannot be read.")
        }
        // The edited page is built from PDFKit's copy, which can lose what the letters of a font mean.
        guard before.visibleScalars.count * 10 >= (string ?? "").visibleScalars.count * 9 else {
            throw TextProblem("Editing would make other text on this page impossible to search or copy.")
        }
        let was = Array(old.utf8), now = Array(new.replacingOccurrences(of: "\n", with: " ").utf8)
        let crop = self.bounds(for: .cropBox), paint = style?.color?.usingColorSpace(.sRGB)
        let looks = core_text_Style(scale: Double(style?.scale ?? 0), font: style?.font != nil, paint: paint != nil,
                                    red: Double(paint?.redComponent ?? 0), green: Double(paint?.greenComponent ?? 0), blue: Double(paint?.blueComponent ?? 0))
        var answer = core_text_Answer(), sample = Data(), wide = 0.0
        func edit() throws -> Data {
            let bytes = normal.withUnsafeBytes { page in
                sample.withUnsafeBytes { sample in
                    weaver_replace(page.bindMemory(to: UInt8.self).baseAddress, page.count, was, was.count, now, now.count,
                                   core_Cell(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height),
                                   core_Cell(x: crop.minX, y: crop.minY, width: crop.width, height: crop.height), looks,
                                   sample.bindMemory(to: UInt8.self).baseAddress, sample.count, wide, &answer)
                }
            }
            guard blood_last_trap_code() == 0, let bytes else { throw TextProblem("This page has a structure Weaver cannot edit.") }
            let result = Data(bytesNoCopy: bytes, count: Int(answer.count), deallocator: .free)
            guard answer.status != 1 else { throw TextProblem(String(decoding: result, as: UTF8.self)) }
            return result
        }
        var edited = try edit()
        if answer.status == 2 {
            // The page's own font lacks a letter. Let CoreText draw the words in an installed one.
            let chosen = style?.font.flatMap { NSFont(name: $0, size: 100) }
                ?? .installed(like: String(decoding: edited, as: UTF8.self), flags: answer.flags)
            let words = String(decoding: now[Int(answer.from)..<Int(answer.to)], as: UTF8.self)
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: chosen]))
            for run in CTLineGetGlyphRuns(text) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as! [NSAttributedString.Key: Any]
                if (attributes[.font] as? NSFont)?.fontName == "LastResort" { throw TextProblem("No installed font has every letter you typed.") }
            }
            wide = CTLineGetTypographicBounds(text, nil, nil, nil)
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: wide + 200, height: 300)
            let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 100, y: 100)
            CTLineDraw(text, context)
            context.endPDFPage()
            context.closePDF()
            sample = data as Data
            edited = try edit()
        }

        // Accept the result only if the page gained and lost exactly the letters asked for.
        guard let result = PDFDocument(data: edited), let after = result.page(at: 0)?.string else {
            throw TextProblem("The edited page could not be reopened.")
        }
        guard (before + new).visibleScalars.sorted() == (after + old).visibleScalars.sorted(),
              new.visibleScalars.isEmpty || String(String.UnicodeScalarView(after.visibleScalars))
                .contains(String(String.UnicodeScalarView(new.visibleScalars))) else {
            throw TextProblem("The edited page did not read back correctly.")
        }
        // Some scans hide their words under the picture, where a change would never show.
        if old.visibleScalars != new.visibleScalars, let first = PDFDocument(data: normal), let last = PDFDocument(data: edited),
           let was = first.page(at: 0), let now = last.page(at: 0) {
            let shots = [was, now].map { page in
                page.rotation = 0
                let image = CGContext(data: nil, width: Int(crop.width * 2), height: Int(bounds.height * 2) + 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                image?.setFillColor(gray: 1, alpha: 1)
                image?.fill(CGRect(x: 0, y: 0, width: crop.width * 2, height: bounds.height * 2 + 8))
                image?.scaleBy(x: 2, y: 2)
                image?.translateBy(x: 0, y: crop.minY - bounds.minY + 2)
                if let image { page.draw(with: .cropBox, to: image) }
                return image?.makeImage()?.dataProvider?.data as Data?
            }
            if shots[0] == shots[1] { throw TextProblem(TextProblem.hidden) }
        }
        return result
    }
}
