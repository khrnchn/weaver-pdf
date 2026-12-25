import PDFKit

// While a document has changes that were not exported, a copy with those changes is kept here.
// Each window uses a folder named after its process and number, so a leftover folder means it did not quit normally.
extension Reader {
    var draftFolder: URL { recoveryFolder.appendingPathComponent("\(getpid()).\(number)") }

    func saveDraft() {
        // The copy has no password, so a document that needs one is never left on disk this way.
        guard window.isDocumentEdited, !needsPassword, let source else { clearDraft(); return }
        // Build from the plan. The page on screen is missing whatever is open for editing.
        guard plan.revision != draftRevision, let safe = plan.redacted(source), let data = safe.render(source)?.exportData(originals: safe.originals(in: source), editable: true) else { return }
        draftRevision = plan.revision
        let folder = draftFolder, target = folder.appendingPathComponent(name)
        var root = recoveryFolder
        draftQueue.async {
            let files = FileManager.default
            try? files.createDirectory(at: root, withIntermediateDirectories: true)
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            var local = URLResourceValues()
            local.isExcludedFromBackup = true
            try? root.setResourceValues(local)
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            // Keep the last good draft until the new one is complete.
            let fresh = folder.appendingPathComponent("saving")
            guard files.createFile(atPath: fresh.path, contents: data, attributes: [.posixPermissions: 0o600]),
                  (try? fresh.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == data.count else { return }
            rename(fresh.path, target.path)
        }
    }

    // Wait for a save in progress, or it would bring the draft back.
    func clearDraft() {
        draftRevision = nil
        let folder = draftFolder
        draftQueue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    // Drafts whose Weaver is gone, newest first.
    func abandonedDrafts() -> [URL] {
        let files = FileManager.default
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        return ((try? files.contentsOfDirectory(at: recoveryFolder, includingPropertiesForKeys: nil)) ?? []).filter { folder in
            guard let process = folder.lastPathComponent.split(separator: ".").first.flatMap({ Int32($0) }), process != getpid() else { return false }
            // macOS can list an app for a moment after it dies.
            if kill(process, 0) != 0 { return true }
            let app = NSRunningApplication(processIdentifier: process)
            return app == nil || app!.bundleIdentifier != Bundle.main.bundleIdentifier
        }.flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.lastPathComponent != "saving" }.sorted { date($0) > date($1) }
    }

    func recover(_ draft: URL) -> Bool {
        // Read it all now, since the file is about to go.
        guard let data = try? Data(contentsOf: draft), let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else { return false }
        let marks = pdf.takePalangs()
        load(pdf, draft)
        guard source === pdf else { return false }
        plan.marks = marks
        plan.pages.indices.forEach(sync)
        cleanRevision = UUID()
        window.isDocumentEdited = true
        saveDraft()
        let safe = draftFolder.appendingPathComponent(name)
        draftQueue.sync {}
        if FileManager.default.fileExists(atPath: safe.path) { try? FileManager.default.removeItem(at: draft.deletingLastPathComponent()) }
        return true
    }

    // Returns true when a draft was opened.
    func offerDrafts() -> Bool {
        for draft in abandonedDrafts() {
            let date = (try? draft.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            let alert = NSAlert()
            alert.messageText = "Recover your changes to “\(draft.lastPathComponent)”?"
            alert.informativeText = "Weaver closed before they were exported. This copy was saved \(date.formatted(date: .abbreviated, time: .shortened)). Your original file was not changed."
            alert.addButton(withTitle: "Recover")
            alert.addButton(withTitle: "Not Now")
            alert.addButton(withTitle: "Delete Copy").hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if recover(draft) { return true }
                warn("This copy could not be opened. It was left in place.")
            case .alertThirdButtonReturn: try? FileManager.default.removeItem(at: draft.deletingLastPathComponent())
            default: break
            }
        }
        return false
    }
}
