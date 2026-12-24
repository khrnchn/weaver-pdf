import PDFKit

extension Reader {
    // Runs in a process of its own and never returns: edit, let the draft save, then die without warning.
    func crash() {
        recoveryFolder = URL(fileURLWithPath: arguments[2])
        load(PDFDocument(data: plainPDF(invoice, pages: 2))!, URL(fileURLWithPath: "Rent & bills.pdf"))
        change(.rotate)
        insert(Markup(kind: .text, rect: CGRect(x: 72, y: 400, width: 200, height: 22), color: .black, size: 14, text: "Not exported yet"), row: 1)
        saveDraft()
        draftQueue.sync {}
        kill(getpid(), SIGKILL)
    }

    func recoveryTest() {
        let folder = URL(fileURLWithPath: ".build/recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func files() -> [String] {
            draftQueue.sync {}
            return (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".pdf") }
        }
        let doomed = Process()
        doomed.executableURL = Bundle.main.executableURL
        doomed.arguments = ["--ui-test", "crash", folder.path]
        try! doomed.run()
        doomed.waitUntilExit()
        check(doomed.terminationReason == .uncaughtSignal, "the crash run ended by itself")
        recoveryFolder = folder
        check(files().count == 1, "a crash left \(files())")

        let found = abandonedDrafts()
        check(found.map(\.lastPathComponent) == ["Rent & bills.pdf"], "found \(found)")
        let mode = try! FileManager.default.attributesOfItem(atPath: found[0].path)[.posixPermissions] as! Int
        let around = try! FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as! Int
        check(mode == 0o600 && around == 0o700, "others can read the draft: \(String(mode, radix: 8)) in \(String(around, radix: 8))")
        check(recover(found[0]), "the draft did not open")
        check(name == "Rent & bills.pdf" && window.isDocumentEdited, "recovered as \(name), edited \(window.isDocumentEdited)")
        check(plan.pages.count == 2 && view.document!.page(at: 0)!.rotation == 90, "the page change was lost")
        check(view.document!.page(at: 1)!.annotations.contains { $0.contents == "Not exported yet" }, "the text box was lost")
        check(files().count == 1 && abandonedDrafts().isEmpty, "recovered work is not protected again: \(files())")

        // The draft follows the document: gone with no changes left, back after an edit, gone on discard.
        let source = PDFDocument(data: plainPDF(invoice))!
        load(source, URL(fileURLWithPath: "Second.pdf"))
        saveDraft()
        check(files().isEmpty, "an unchanged document has a draft: \(files())")
        change(.rotate)
        saveDraft()
        check(files().count == 1 && files()[0].hasSuffix("Second.pdf"), "an edit has no draft: \(files())")
        undo()
        saveDraft()
        check(files().isEmpty, "undoing everything kept a draft")
        change(.rotate)
        saveDraft()
        clearDraft()
        check(files().isEmpty, "discarding kept a draft")
        saveDraft()
        check(files().count == 1, "a document that stayed open lost its protection")
        clearDraft()
        while !history.isEmpty { undo() }
        print("PASS: unsaved work survives a killed app, stays private and is deleted once it is not needed")
    }
}
