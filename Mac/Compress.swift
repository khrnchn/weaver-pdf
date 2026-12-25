import PDFKit
import Quartz

struct Compressed {
    var output: PDFOutput
    var page: Int
    var before: NSImage
    var after: NSImage
}

func sizeLimit(_ text: String) -> Int? {
    var text = text
    let bytes = text.withUTF8 { weaver_size_limit($0.baseAddress, $0.count) }
    guard blood_last_trap_code() == 0, bytes >= 0 else { return nil }
    return Int(bytes)
}

// Quartz can free parts of a file twice while making it smaller, and crash then or later. So another copy of Weaver does
// that work, and a crash there only means no result. `how` is "screen", "system", or "images" with dots per inch and quality.
func shrunk(_ data: Data, _ how: [String]) -> Data? {
    let helper = Process(), input = Pipe(), output = Pipe()
    helper.executableURL = Bundle.main.executableURL
    helper.arguments = ["--shrink"] + how
    helper.standardInput = input
    helper.standardOutput = output
    helper.standardError = FileHandle.nullDevice
    // Writing to a helper that is gone must fail, not end Weaver.
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    guard (try? helper.run()) != nil else { return nil }
    DispatchQueue.global(qos: .userInitiated).async {
        try? input.fileHandleForWriting.write(contentsOf: data)
        try? input.fileHandleForWriting.close()
    }
    let result = try? output.fileHandleForReading.readToEnd()
    helper.waitUntilExit()
    return helper.terminationReason == .exit && helper.terminationStatus == 0 ? result : nil
}

func shrinkInput(_ how: [String]) -> Never {
    var options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
    if how.first != "screen" {
        var filter = QuartzFilter(url: URL(fileURLWithPath: "/System/Library/Filters/Reduce File Size.qfilter"))
        if how.first == "images", how.count == 3, let dots = Int(how[1]), let quality = Double(how[2]) {
            let images: [String: Any] = ["Compression Quality": quality, "ImageCompression": "ImageJPEGCompress",
                                         "ImageScaleSettings": ["ImageResolution": dots, "ImageScaleInterpolate": true, "ImageSizeMax": 0, "ImageSizeMin": 0]]
            filter = QuartzFilter(properties: ["Name": "Weaver", "FilterType": 1, "Domains": ["Applications": true],
                                               "FilterData": ["ColorSettings": ["ImageSettings": images]]])
        }
        guard let filter else { _exit(1) }
        options = [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]
    }
    guard let data = try? FileHandle.standardInput.readToEnd(), let doc = PDFDocument(data: data),
          let result = doc.dataRepresentation(options: options),
          (try? FileHandle.standardOutput.write(contentsOf: result)) != nil else { _exit(1) }
    // Leave without freeing the document, which is what crashes.
    _exit(0)
}

private func shrink(_ data: Data, under limit: Int, baseline: Int, stopped: () -> Bool) throws -> PDFOutput {
    guard let fits = PDFDocument(data: data) else { throw FileProblem.verification }
    var sizes = [UInt64(data.count)], setting = [0.0, 0.0], latest: PDFOutput?, damage: FileProblem?
    while true {
        let next = setting.withUnsafeMutableBufferPointer { weaver_shrink(UInt64(limit), sizes, sizes.count, $0.baseAddress, $0.count) }
        guard blood_last_trap_code() == 0 else { throw FileProblem.verification }
        if next < 0 { throw damage ?? (-next < baseline ? .tooLarge(Int(-next)) : .noSavings(baseline)) }
        if next == 1 { return try latest ?? PDFOutput(fits) }
        if stopped() { throw CancellationError() }
        guard let doc = PDFDocument(data: data), let untouched = PDFDocument(data: data) else { throw FileProblem.verification }
        let originals = (0..<untouched.pageCount).compactMap { untouched.page(at: $0) }
        do {
            let output = try withExtendedLifetime(untouched) { try PDFOutput(doc, shrink: ["images", "\(Int(setting[0]))", "\(setting[1])"], originals: originals) }
            sizes.append(UInt64(output.data.count))
            latest = output
        } catch FileProblem.lostText(let page) {
            // Count it as no smaller, so that the next setting is tried.
            sizes.append(UInt64(data.count))
            damage = .lostText(page)
        }
    }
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
        var origin = [0.0, 0.0]
        let change = origin.withUnsafeMutableBufferPointer {
            weaver_changed(first.bitmapData, first.bytesPerRow * first.pixelsHigh, second.bitmapData, second.bytesPerRow * second.pixelsHigh,
                           UInt64(first.bytesPerRow), whole.width, whole.height, $0.baseAddress, $0.count)
        }
        guard blood_last_trap_code() == 0, change >= 0 else { throw FileProblem.verification }
        if change > best.change { best = (row, CGRect(origin: CGPoint(x: origin[0], y: origin[1]), size: size), Int(change)) }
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
    func compress(_ limit: Int?, of plan: Plan? = nil, done: @escaping (Result<Compressed, Error>) -> Void) {
        let plan = plan ?? self.plan
        guard progressSheet == nil, let source, let document = document(of: plan), let data = document.exportData(originals: plan.originals(in: source)) else { return }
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
                if let limit { output = try shrink(data, under: limit, baseline: baseline, stopped: stopped) } else {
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
        finished(plan) { _, plan, notes in self.compress(limit, of: plan) { result in
            switch result {
            case let .success(done):
                let fits = done.output.originalSize == nil
                self.saveOutput(done.output, suffix: "Compressed", note: (fits ? "It already fits, so nothing was compressed." : "Check the small print below. Images may lose detail.") + (notes.isEmpty ? "" : "\n" + notes),
                                missing: self.missingFields, accessory: fits ? nil : self.comparison(done))
            case let .failure(error): NSAlert(error: error).runModal()
            }
        } }
    }
}
