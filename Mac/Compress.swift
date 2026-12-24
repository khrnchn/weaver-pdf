import PDFKit
import Quartz

struct Compressed {
    var output: PDFOutput
    var page: Int
    var before: NSImage
    var after: NSImage
}

// "Under 5 MB", "2.5" and "500 KB". A bare number is in MB. Sizes count in thousands, as Finder does.
func sizeLimit(_ text: String) -> Int? {
    let words = text.lowercased().replacingOccurrences(of: "under", with: "").trimmingCharacters(in: .whitespaces)
    let scanner = Scanner(string: words)
    guard let number = scanner.scanDouble(), number > 0, number < 100_000 else { return nil }
    switch words[scanner.currentIndex...].trimmingCharacters(in: .whitespaces) {
    case "", "mb": return Int(number * 1_000_000)
    case "kb": return Int(number * 1_000)
    default: return nil
    }
}

// Try gentle settings first and keep the first result that fits. Below 100 dots per inch small print stops being readable.
private func shrink(_ data: Data, under limit: Int, stopped: () -> Bool) throws -> PDFOutput {
    guard let fits = PDFDocument(data: data) else { throw FileProblem.verification }
    if data.count <= limit { return try PDFOutput(fits) }
    var smallest = data.count
    for (dots, quality) in [(200, 0.6), (150, 0.5), (130, 0.35), (100, 0.25)] {
        if stopped() { throw CancellationError() }
        let images: [String: Any] = ["Compression Quality": quality, "ImageCompression": "ImageJPEGCompress",
                                     "ImageScaleSettings": ["ImageResolution": dots, "ImageScaleInterpolate": true, "ImageSizeMax": 0, "ImageSizeMin": 0]]
        guard let filter = QuartzFilter(properties: ["Name": "Weaver", "FilterType": 1, "Domains": ["Applications": true],
                                                     "FilterData": ["ColorSettings": ["ImageSettings": images]]]),
              let doc = PDFDocument(data: data), let untouched = PDFDocument(data: data) else { throw FileProblem.verification }
        let originals = (0..<untouched.pageCount).compactMap { untouched.page(at: $0) }
        let output = try withExtendedLifetime(untouched) { try PDFOutput(doc, filter: filter, originals: originals) }
        if output.data.count <= limit { return output }
        smallest = min(smallest, output.data.count)
    }
    throw FileProblem.tooLarge(smallest)
}

// The same crop of the page that changed most, drawn at twice its printed size.
private func compare(_ old: Data, _ output: PDFOutput) throws -> Compressed {
    guard let a = PDFDocument(data: old), let b = PDFDocument(data: output.data) else { throw FileProblem.verification }
    func draw(_ page: PDFPage, _ crop: CGRect, _ scale: CGFloat) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(crop.width * scale), pixelsHigh: Int(crop.height * scale), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        page.draw(with: .cropBox, to: context)
        return rep
    }
    let size = CGSize(width: 150, height: 100)
    var best = (page: 0, crop: CGRect(origin: .zero, size: size), change: -1)
    // Sample long documents instead of drawing every page.
    for row in stride(from: 0, to: a.pageCount, by: max(1, a.pageCount / 12)) {
        guard let old = a.page(at: row), let new = b.page(at: row) else { continue }
        let box = old.bounds(for: .cropBox), turned = old.rotation % 180 != 0
        let whole = CGRect(x: 0, y: 0, width: turned ? box.height : box.width, height: turned ? box.width : box.height)
        guard whole.width >= size.width, whole.height >= size.height, max(whole.width, whole.height) < 5000 else { continue }
        let first = draw(old, whole, 1), second = draw(new, whole, 1)
        for y in stride(from: 0, through: whole.height - size.height, by: size.height / 2) {
            for x in stride(from: 0, through: whole.width - size.width, by: size.width / 2) {
                // Prefer ink that changed. Paper grain alone says little about readability.
                var change = 0
                for py in stride(from: Int(y), to: Int(y + size.height), by: 2) {
                    for px in stride(from: Int(x), to: Int(x + size.width), by: 2) {
                        let at = min(py, first.pixelsHigh - 1) * first.bytesPerRow + min(px, first.pixelsWide - 1) * 4
                        let was = Int(first.bitmapData![at]), now = Int(second.bitmapData![at])
                        if was < 200 { change += abs(was - now) }
                    }
                }
                // Bitmap rows run down from the top, page coordinates run up.
                if change > best.change { best = (row, CGRect(x: x, y: whole.height - y - size.height, width: size.width, height: size.height), change) }
            }
        }
    }
    func picture(_ doc: PDFDocument) -> NSImage {
        let image = NSImage(size: CGSize(width: size.width * 2, height: size.height * 2))
        if let page = doc.page(at: best.page) { image.addRepresentation(draw(page, best.crop, 4)) }
        return image
    }
    return Compressed(output: output, page: best.page, before: picture(a), after: picture(b))
}

extension Reader {
    // The work happens on a copy, away from the main thread. Cancel closes the sheet and drops the result.
    func compress(_ limit: Int?, done: @escaping (Result<Compressed, Error>) -> Void) {
        guard progressSheet == nil, let document = view.document,
              let data = document.exportData(originals: source.map(plan.originals) ?? []) else { return }
        let baseline = (try? document.documentURL?.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? data.count
        let (label, bar) = openProgress()
        label.stringValue = limit.map { "Fitting under \(Weaver.sizeLabel($0))" } ?? "Compressing"
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let sheet = progressSheet
        let stopped = { DispatchQueue.main.sync { self.progressSheet !== sheet } }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> Compressed in
                let output: PDFOutput
                if let limit { output = try shrink(data, under: limit, stopped: stopped) } else {
                    guard let doc = PDFDocument(data: data), let untouched = PDFDocument(data: data) else { throw FileProblem.verification }
                    let originals = (0..<untouched.pageCount).compactMap { untouched.page(at: $0) }
                    output = try withExtendedLifetime(untouched) { try PDFOutput(doc, compress: true, originals: originals, baseline: baseline) }
                }
                if stopped() { throw CancellationError() }
                return try compare(data, output)
            }
            DispatchQueue.main.async {
                guard self.progressSheet === sheet else { return }
                self.cancelProgress()
                done(result)
            }
        }
    }

    func comparison(_ result: Compressed) -> NSView {
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 246))
        for (i, (title, image)) in [("Now", result.before), ("Compressed", result.after)].enumerated() {
            let label = NSTextField(labelWithString: "\(title), page \(result.page + 1)")
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 14 + i * 312, y: 220, width: 300, height: 16)
            let picture = NSImageView(frame: NSRect(x: 14 + i * 312, y: 14, width: 300, height: 200))
            picture.image = image
            picture.wantsLayer = true
            picture.layer!.borderWidth = 1
            picture.layer!.borderColor = NSColor.separatorColor.cgColor
            picture.setAccessibilityLabel("\(title), a close view of page \(result.page + 1)")
            box.addSubview(label)
            box.addSubview(picture)
        }
        return box
    }

    @objc func compressCopy() {
        view.finishEditing()
        captureForms()
        guard view.document != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Compress a copy"
        alert.informativeText = "Pick a quality or type the largest size you can send, such as 3 MB. Images lose detail, text stays sharp."
        let choice = NSComboBox(frame: NSRect(x: 0, y: 0, width: 230, height: 26))
        choice.addItems(withObjectValues: ["Balanced", "Under 1 MB", "Under 2 MB", "Under 5 MB", "Under 10 MB", "Under 25 MB"])
        choice.stringValue = "Balanced"
        choice.setAccessibilityLabel("Size")
        alert.accessoryView = choice
        alert.addButton(withTitle: "Compress")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = choice
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let limit = sizeLimit(choice.stringValue)
        guard limit != nil || choice.stringValue == "Balanced" else { warn("Type a size such as 3 MB or 500 KB."); return }
        compress(limit) { result in
            switch result {
            case let .success(done):
                let fits = done.output.originalSize == nil
                self.saveOutput(done.output, suffix: "Compressed", note: fits ? "It already fits, so nothing was compressed." : "Check the small print below. Images may lose detail.",
                                missing: self.missingFields, accessory: fits ? nil : self.comparison(done))
            case let .failure(error): NSAlert(error: error).runModal()
            }
        }
    }
}
