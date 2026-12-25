import PDFKit
import UniformTypeIdentifiers

struct WordFile {
    var data: Data
    var pictured: Int       // Pages kept as a picture, because their text cannot be read.
    var recognized: Int     // Pages whose text was read from a scan.

    // `pdf` is an exported file. `step` hears each page's index and returns false to stop.
    init(_ pdf: Data, step: (Int) -> Bool = { _ in true }) throws {
        guard let doc = PDFDocument(data: pdf), doc.pageCount > 0 else { throw FileProblem.verification }
        var pages = Data(), sizes = [UInt64](), pictures = Data(), pictureSizes = [UInt64](), read = 0
        for i in 0..<doc.pageCount {
            guard step(i) else { throw CancellationError() }
            try autoreleasepool {
                // Marks and filled fields become part of the page, in the one form Blood reads.
                let single = PDFDocument()
                guard let page = doc.page(at: i) else { throw FileProblem.verification }
                _ = page.annotations.count
                guard let copy = page.copy() as? PDFPage else { throw FileProblem.verification }
                single.insert(copy, at: 0)
                guard var flat = single.dataRepresentation(options: [PDFDocumentWriteOption.burnInAnnotationsOption: true]) else { throw FileProblem.verification }
                func drawings() throws -> Data {
                    var count: UInt64 = 0
                    let bytes = flat.withUnsafeBytes { weaver_word_pictures($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &count) }
                    guard blood_last_trap_code() == 0, let bytes else { throw FileProblem.verification }
                    return Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
                }
                var answer = try drawings()
                if answer.withUnsafeBytes({ $0.load(fromByteOffset: 8, as: UInt64.self) }) == 1, let scan = PDFDocument(data: flat), let page = scan.page(at: 0),
                   let made = try withExtendedLifetime(scan, { try page.rebuiltScan() }) {
                    flat = made
                    answer = try drawings()
                    read += 1
                }
                let total = answer.withUnsafeBytes { Int($0.load(as: UInt64.self)) }
                let areas = answer.withUnsafeBytes { raw in
                    (0..<total).map { n in
                        let part = (0..<4).map { raw.loadUnaligned(fromByteOffset: 16 + n * 32 + $0 * 8, as: Double.self) }
                        return CGRect(x: part[0], y: part[1], width: part[2], height: part[3])
                    }
                }
                if total > 0 {
                    guard let rest = PDFDocument(data: Data(answer.dropFirst(16 + total * 32))), let drawn = rest.page(at: 0) else { throw FileProblem.verification }
                    for area in areas {
                        let picture = try withExtendedLifetime(rest) { try draw(drawn, area) }
                        pictures.append(picture)
                        pictureSizes.append(UInt64(picture.count))
                    }
                }
                pages.append(flat)
                sizes.append(UInt64(flat.count))
            }
        }
        var whole: UInt64 = 0, count: UInt64 = 0
        let bytes = pages.withUnsafeBytes { pages in
            pictures.withUnsafeBytes { pictures in
                weaver_word(pages.bindMemory(to: UInt8.self).baseAddress, pages.count, sizes, sizes.count,
                            pictures.bindMemory(to: UInt8.self).baseAddress, pictures.count, pictureSizes, pictureSizes.count, &whole, &count)
            }
        }
        guard blood_last_trap_code() == 0, let bytes else { throw FileProblem.verification }
        data = Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
        pictured = Int(whole)
        recognized = read
    }

    func write(to url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "docx",
              !FileManager.default.fileExists(atPath: url.path) else { throw TextProblem("Choose a new Word filename to keep existing files intact.") }
        try data.write(to: url, options: .withoutOverwriting)
    }
}

// Draw part of a page at 200 dots per inch. `area` is measured from the top left of the page as it is seen.
private func draw(_ page: PDFPage, _ area: CGRect) throws -> Data {
    let box = page.bounds(for: .cropBox)
    let tall = page.rotation % 180 == 0 ? box.height : box.width
    let scale = min(200.0 / 72, 4000 / max(area.width, area.height))
    let wide = max(1, Int(area.width * scale)), high = max(1, Int(area.height * scale))
    guard let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw FileProblem.verification }
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: -area.minX, y: -(tall - area.maxY))
    page.draw(with: .cropBox, to: context)
    guard let image = context.makeImage() else { throw FileProblem.verification }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw FileProblem.verification }
    // Photos are far smaller as JPEG, which cannot be see-through.
    let pixels = UnsafeRawBufferPointer(start: context.data, count: context.bytesPerRow * high)
    let solid = (0..<high).allSatisfy { y in (0..<wide).allSatisfy { pixels[y * context.bytesPerRow + $0 * 4 + 3] == 255 } }
    if solid, let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]), jpeg.count < png.count / 2 { return jpeg }
    return png
}

extension Reader {
    @objc func exportWord() {
        view.finishEditing()
        captureForms()
        guard let source else { return }
        guard source.allowsCopying, plan.additions.allSatisfy(\.allowsCopying) else {
            warn("This PDF does not allow its text to be copied, so it cannot become a Word document.")
            return
        }
        finished(plan) { doc, plan, notes in
            guard let data = doc.exportData(originals: plan.originals(in: source)) else { NSAlert(error: FileProblem.verification).runModal(); return }
            let (label, bar) = self.openProgress()
            bar.maxValue = Double(doc.pageCount)
            let sheet = self.progressSheet, pages = doc.pageCount
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    try WordFile(data) { page in
                        DispatchQueue.main.sync {
                            label.stringValue = "Reading page \(page + 1) of \(pages)"
                            bar.doubleValue = Double(page)
                            return self.progressSheet === sheet
                        }
                    }
                }
                DispatchQueue.main.async {
                    guard self.progressSheet === sheet else { return }
                    self.cancelProgress()
                    switch result {
                    case let .success(file): self.saveWord(file, pages: pages, notes: notes)
                    case let .failure(error): NSAlert(error: error).runModal()
                    }
                }
            }
        }
    }

    private func saveWord(_ file: WordFile, pages: Int, notes: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType("org.openxmlformats.wordprocessingml.document")!]
        let base = (name as NSString).deletingPathExtension
        var title = base, number = 1
        while let folder = panel.directoryURL, FileManager.default.fileExists(atPath: folder.appendingPathComponent(title + ".docx").path) {
            number += 1
            title = "\(base) \(number)"
        }
        panel.nameFieldStringValue = title + ".docx"
        panel.message = "\(pages) page\(pages == 1 ? "" : "s"), \(Weaver.sizeLabel(file.data.count)). The layout is rebuilt, so check it against the PDF."
        if file.pictured > 0 {
            panel.message += "\n\(file.pictured) page\(file.pictured == 1 ? " has" : "s have") no text Weaver can read, so \(file.pictured == 1 ? "it is" : "they are") kept as a picture."
        }
        if file.recognized > 0 {
            panel.message += "\n\(file.recognized) page\(file.recognized == 1 ? " was" : "s were") read from a scan. Check names and numbers, since some letters may be wrong."
        }
        if needsPassword { panel.message += "\nIt will open without a password." }
        if !notes.isEmpty { panel.message += "\n" + notes }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try file.write(to: url) } catch { NSAlert(error: error).runModal() }
    }
}
