import PDFKit

extension Reader {
    @objc func combine() {
        view.finishEditing()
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
        view.finishEditing()
        guard let source, source.allowsDocumentAssembly else { return }
        let rows = targets
        guard let subset = plan.extracting(rows), let doc = subset.render(source) else {
            warn("Could not copy the selected pages.")
            return
        }
        _ = save(doc, suffix: rows.count == 1 ? "Page \(rows.first! + 1)" : "\(rows.count) pages")
    }

    @objc func splitCopy() {
        view.finishEditing()
        guard let source, source.allowsDocumentAssembly else { return }
        var starts = targets
        starts.remove(0)
        guard let parts = plan.split(before: starts) else {
            warn("Select the pages that should start each new file, after page 1.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (name as NSString).deletingPathExtension + " - Part.pdf"
        panel.message = "Creates \(parts.count) new files, numbered from 1."
        panel.prompt = "Split"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { _ = try writeParts(parts, of: source, to: url) }
        catch { NSAlert(error: error).runModal() }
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
