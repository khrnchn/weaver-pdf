import PDFKit
import Quartz
import UniformTypeIdentifiers

enum FileProblem: LocalizedError {
    case unreadable(String)
    case invalidOutput
    case verification
    case badPage(Int)
    case noSavings(Int)
    case tooLarge(Int)
    case lostText(Int)

    var errorDescription: String? {
        switch self {
        case let .unreadable(name): return "Could not read \(name)."
        case .invalidOutput: return "Choose a new PDF filename to keep existing files intact."
        case .verification: return "Weaver could not reopen every page of the output."
        case let .badPage(page): return "Page \(page) did not come out right, so no file was written. Try exporting without it to see if the rest is fine."
        case let .tooLarge(bytes): return "This PDF cannot get that small and stay readable. The smallest is \(sizeLabel(bytes)). No file was written."
        case let .lostText(page): return "Compressing would damage the text on page \(page), so it could not be searched or copied. No file was written."
        case let .noSavings(bytes): return "Compression would not reduce this \(sizeLabel(bytes)) PDF. No file was written."
        }
    }
}

func sizeLabel(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

func imagesToPDF(_ urls: [URL]) throws -> PDFDocument {
    guard !urls.isEmpty else { throw FileProblem.unreadable("images") }
    let result = PDFDocument()
    for url in urls {
        guard url.isFileURL, url.pathExtension.lowercased() != "pdf",
              let file = NSImage(contentsOf: url), file.isValid else { throw FileProblem.unreadable(url.lastPathComponent) }
        // A TIFF can hold many pages, and NSImage alone draws only one of them.
        var images = [file]
        if ["tif", "tiff"].contains(url.pathExtension.lowercased()), file.representations.count > 1 {
            images = file.representations.map { page in
                let image = NSImage(size: page.size)
                image.addRepresentation(page)
                return image
            }
        }
        for image in images {
            var size = [Double(image.size.width), Double(image.size.height)]
            let pixels = image.representations.map { max($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
            let letter = ["US", "CA", "MX"].contains(Locale.current.region?.identifier)
            if size.withUnsafeMutableBufferPointer({ weaver_photo($0.baseAddress, $0.count, Double(pixels), letter) }) == 1 {
                image.size = NSSize(width: size[0], height: size[1])
            }
            guard let page = PDFPage(image: image) else { throw FileProblem.unreadable(url.lastPathComponent) }
            result.insert(page, at: result.pageCount)
        }
    }
    return result
}

struct PDFOutput {
    var data: Data
    let pages: Int
    let originalSize: Int?

    init(_ doc: PDFDocument, compress: Bool = false, filter: QuartzFilter? = nil, originals: [PDFPage] = [], baseline known: Int? = nil) throws {
        guard doc.pageCount > 0, let original = doc.exportData(originals: originals) else { throw FileProblem.verification }
        func apply(_ filter: QuartzFilter) -> Data? {
            guard let result = doc.exportData([PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter], originals: originals) else { return nil }
            var count: UInt64 = 0
            let bytes = original.withUnsafeBytes { old in
                result.withUnsafeBytes { new in
                    weaver_restore_text(old.bindMemory(to: UInt8.self).baseAddress, old.count, new.bindMemory(to: UInt8.self).baseAddress, new.count, &count)
                }
            }
            guard blood_last_trap_code() == 0 else { return nil }
            guard let bytes else { return result }
            return Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
        }
        if let filter {
            guard let filtered = apply(filter) else { throw FileProblem.verification }
            originalSize = original.count
            data = filtered
        } else if compress {
            let options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true,
                                                           .optimizeImagesForScreenOption: true]
            let baseline = known ?? (try? doc.documentURL?.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? original.count
            var candidate = doc.exportData(options, originals: originals)
            if (candidate?.count ?? baseline) >= baseline {
                let url = URL(fileURLWithPath: "/System/Library/Filters/Reduce File Size.qfilter")
                if let filter = QuartzFilter(url: url) {
                    candidate = apply(filter)
                }
            }
            guard let optimized = candidate, optimized.count < baseline else { throw FileProblem.noSavings(baseline) }
            originalSize = baseline
            data = optimized
        } else {
            originalSize = nil
            data = original
        }
        pages = doc.pageCount
        guard let check = PDFDocument(data: data), !check.isLocked, check.pageCount == pages else {
            throw FileProblem.verification
        }
        // Cross-marks only have their final form once exported.
        let crossed = (0..<pages).contains { doc.page(at: $0)!.annotations.contains(where: \.isPalang) }
        guard let before = crossed ? PDFDocument(data: original) : doc else { throw FileProblem.verification }
        for i in 0..<pages {
            guard let page = check.page(at: i), !page.bounds(for: .mediaBox).isEmpty else {
                throw FileProblem.badPage(i + 1)
            }
            guard let source = before.page(at: i), source.formValues == page.formValues else {
                throw FileProblem.badPage(i + 1)
            }
            if compress || filter != nil {
                guard source.rotation == page.rotation,
                      source.annotations.filter({ $0.type != "Popup" }).count ==
                        page.annotations.filter({ $0.type != "Popup" }).count else { throw FileProblem.badPage(i + 1) }
                var before = source.string ?? "", after = page.string ?? ""
                let kept = before.withUTF8 { old in after.withUTF8 { weaver_kept_text(old.baseAddress, old.count, $0.baseAddress, $0.count) } }
                guard blood_last_trap_code() == 0, kept else { throw FileProblem.lostText(i + 1) }
            }
        }
    }

    var summary: String {
        let sizes = (originalSize.map { sizeLabel($0) + " → " } ?? "") + sizeLabel(data.count)
        return "\(pages) page\(pages == 1 ? "" : "s") · \(sizes)"
    }

    func write(to url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "pdf",
              !FileManager.default.fileExists(atPath: url.path) else { throw FileProblem.invalidOutput }
        try data.write(to: url, options: .withoutOverwriting)
    }
}

// Verify every part before writing, and leave nothing behind if a later write fails.
func writeParts(_ parts: [Plan], of source: PDFDocument, to url: URL) throws -> String {
    let base = url.deletingPathExtension()
    let targets = parts.indices.map {
        base.deletingLastPathComponent().appendingPathComponent("\(base.lastPathComponent)-\($0 + 1).pdf")
    }
    guard !targets.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
        throw FileProblem.invalidOutput
    }
    let outputs = try parts.map { part in
        guard let doc = part.render(source) else { throw FileProblem.verification }
        return try PDFOutput(doc, originals: part.originals(in: source))
    }
    var written = [URL]()
    do {
        for (output, target) in zip(outputs, targets) {
            try output.write(to: target)
            written.append(target)
        }
    } catch {
        for target in written { try? FileManager.default.removeItem(at: target) }
        throw error
    }
    return zip(targets, outputs).map { "\($0.lastPathComponent) · \($1.summary)" }.joined(separator: "\n")
}

extension Reader {
    @objc func importImages() {
        let panel = NSOpenPanel()
        panel.title = "Create PDF from Images"
        panel.prompt = "Create PDF"
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, let first = panel.urls.first else { return }
        do {
            let doc = try imagesToPDF(panel.urls)
            let reader = desk.reader(for: self)
            reader.load(doc, first.deletingPathExtension().appendingPathExtension("pdf"))
            reader.cleanRevision = UUID()
            reader.window.isDocumentEdited = true
        } catch { NSAlert(error: error).runModal() }
    }
}
