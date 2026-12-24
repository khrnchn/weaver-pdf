import PDFKit

extension Reader {
    @objc func combine() {
        guard source?.allowsDocumentAssembly == true else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.prompt = "Append"
        guard panel.runModal() == .OK else { return }
        var next = plan
        for url in panel.urls {
            guard let doc = PDFDocument(url: url), next.append(doc) else {
                warn("Cannot append \(url.lastPathComponent). Choose unlocked PDFs that allow page changes.")
                return
            }
        }
        next.selection = plan.pages.count
        commit(next)
    }

    @objc func extract() {
        guard let source, source.allowsDocumentAssembly else { return }
        let rows = showRail && !rail.selection.isEmpty ? rail.selection : IndexSet(integer: index)
        guard let subset = plan.extracting(rows), let doc = subset.render(source) else {
            warn("Could not copy the selected pages.")
            return
        }
        _ = save(doc, suffix: rows.count == 1 ? "Page \(index + 1)" : "\(rows.count) pages")
    }

    func save(_ doc: PDFDocument, suffix: String, compress: Bool = false) -> Bool {
        do {
            let output = try PDFOutput(doc, compress: compress)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = (name as NSString).deletingPathExtension + " - " + suffix + ".pdf"
            panel.message = output.summary + (compress
                ? "\nOptimized for screens. Images may lose detail."
                : "\nChoose a new filename.")
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            try output.write(to: url)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}
