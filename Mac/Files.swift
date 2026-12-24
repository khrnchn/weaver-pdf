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
        captureForms()
        guard let source, source.allowsDocumentAssembly else { return }
        let rows = targets
        guard let subset = plan.extracting(rows), let doc = subset.render(source) else {
            warn("Could not copy the selected pages.")
            return
        }
        _ = save(doc, suffix: rows.count == 1 ? "Page \(rows.first! + 1)" : "\(rows.count) pages", of: subset)
    }

    @objc func splitCopy() {
        view.finishEditing()
        captureForms()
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

    @objc func printPages() {
        view.finishEditing()
        captureForms()
        guard available(#selector(printPages)) else { return }
        guard let job = printJob() else {
            warn("Could not prepare this document for printing.")
            return
        }
        job.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    // Print the bytes an export would contain, so paper matches the exported file.
    func printJob() -> NSPrintOperation? {
        guard let bytes = view.document?.exportData(originals: source.map(plan.originals) ?? []), let pdf = PDFDocument(data: bytes),
              let job = pdf.printOperation(for: .shared, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return nil }
        job.jobTitle = name
        return job
    }

    func save(_ doc: PDFDocument, suffix: String, of pages: Plan) -> Bool {
        do {
            let output = try PDFOutput(doc, originals: source.map(pages.originals) ?? [])
            return saveOutput(output, suffix: suffix, note: "Choose a new filename.", missing: doc.missingFields)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    @discardableResult
    func saveOutput(_ output: PDFOutput, suffix: String, note: String, missing: [String], accessory: NSView? = nil) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (name as NSString).deletingPathExtension + " - " + suffix + ".pdf"
        panel.message = output.summary + "\n" + note
        if !missing.isEmpty { panel.message += "\nRequired and still empty: " + missing.joined(separator: ", ") + "." }
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do { try output.write(to: url) } catch {
            NSAlert(error: error).runModal()
            return false
        }
        return true
    }
}
