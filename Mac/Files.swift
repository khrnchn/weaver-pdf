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
        var locked = false
        for url in panel.urls {
            let doc = PDFDocument(url: url)
            if let doc, doc.isLocked {
                guard unlock(doc, url.lastPathComponent) else { return }
                locked = true
            }
            guard let doc, next.append(doc) else {
                warn("Cannot append \(url.lastPathComponent). Choose PDFs that allow page changes.")
                return
            }
        }
        if locked { needsPassword = true }
        next.selection = plan.pages.count
        commit(next)
    }

    @objc func extract() {
        view.finishEditing()
        captureForms()
        guard let source, source.allowsDocumentAssembly else { return }
        let rows = targets
        guard let subset = plan.extracting(rows) else { return }
        finished(subset) { doc, subset, notes in
            _ = self.save(doc, suffix: rows.count == 1 ? "Page \(rows.first! + 1)" : "\(rows.count) pages", of: subset, notes: notes)
        }
    }

    @objc func splitCopy() {
        view.finishEditing()
        captureForms()
        guard let source, source.allowsDocumentAssembly else { return }
        var starts = targets
        starts.remove(0)
        guard let count = plan.split(before: starts)?.count else {
            warn("Select the pages that should start each new file, after page 1.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = freeName((name as NSString).deletingPathExtension + " - Part", in: panel.directoryURL, parts: count)
        panel.message = "Creates \(count) new files, numbered from 1." + losses(in: nil)
        if needsPassword { panel.message += "\nThey will open without a password." }
        panel.prompt = "Split"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        finished(plan) { _, plan, notes in
            do { _ = try writeParts(plan.split(before: starts)!, of: source, to: url) }
            catch { NSAlert(error: error).runModal(); return }
            if !notes.isEmpty { self.warn(notes) }
        }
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
        guard let source, let plan = plan.redacted(source), let bytes = document(of: plan)?.exportData(originals: plan.originals(in: source)), let pdf = PDFDocument(data: bytes),
              let job = pdf.printOperation(for: .shared, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return nil }
        job.jobTitle = name
        return job
    }

    func save(_ doc: PDFDocument, suffix: String, of pages: Plan, notes: String = "") -> Bool {
        do {
            let output = try PDFOutput(doc, originals: source.map(pages.originals) ?? [])
            return saveOutput(output, suffix: suffix, note: notes.isEmpty ? "Choose a new filename." : notes, missing: doc.missingFields)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    @discardableResult
    func saveOutput(_ output: PDFOutput, suffix: String, note: String, missing: [String], accessory: NSView? = nil) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = freeName((name as NSString).deletingPathExtension + " - " + suffix, in: panel.directoryURL)
        panel.message = output.summary + "\n" + note
        if !missing.isEmpty { panel.message += "\nRequired and still empty: " + missing.joined(separator: ", ") + "." }
        panel.message += losses(in: output.data)
        // A file that needed a password should not lose it unnoticed.
        let lock = PasswordBox(on: needsPassword, width: accessory?.frame.width ?? 460)
        let extras = NSStackView(views: [accessory, lock].compactMap { $0 })
        extras.orientation = .vertical
        extras.spacing = 0
        extras.frame.size = extras.fittingSize
        panel.accessoryView = extras
        while true {
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            if let problem = lock.problem { warn(problem); continue }
            do {
                var output = output
                if let password = lock.password { output.data = try locked(output.data, password: password) }
                try output.write(to: url)
                return true
            }
            catch FileProblem.invalidOutput {
                // The panel offers to replace files, which Weaver never does. Ask again with a name that is free.
                NSAlert(error: FileProblem.invalidOutput).runModal()
                panel.nameFieldStringValue = freeName(url.deletingPathExtension().lastPathComponent, in: url.deletingLastPathComponent())
            } catch {
                NSAlert(error: error).runModal()
                return false
            }
        }
    }

    // Check names one at a time. Listing a folder can make macOS ask for permission. Split adds -1, -2 and so on.
    func freeName(_ base: String, in folder: URL?, parts: Int = 0) -> String {
        var name = base, number = 1
        let endings = parts == 0 ? [".pdf"] : (1...parts).map { "-\($0).pdf" }
        while let folder, endings.contains(where: { FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + $0).path) }) {
            number += 1
            name = "\(base) \(number)"
        }
        return name + ".pdf"
    }
}
