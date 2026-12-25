import PDFKit

extension Reader {
    // Look for a secret everywhere in the exported bytes, not only where PDFKit would show it.
    func redactTest() {
        let secret = "900101145678"
        func traces(_ data: Data) -> [String] {
            var found = [String]()
            guard let file = try? PageFile(data), let shown = PDFDocument(data: data) else { return ["an unreadable file"] }
            if shown.string?.contains(secret) == true { found.append("the text") }
            let hex = secret.utf8.map { String(format: "%02X", $0) }.joined(), wide = secret.utf8.map { String(format: "00%02X", $0) }.joined()
            func look(_ bytes: Data, _ place: String) {
                // Keeping only digits also finds text stored as UTF-16 or split up for spacing.
                if String(decoding: bytes.filter { $0 >= 48 && $0 < 58 }, as: UTF8.self).contains(secret) { found.append(place) }
                let text = String(decoding: bytes, as: UTF8.self).uppercased()
                if text.contains(hex) || text.contains(wide) { found.append(place) }
            }
            look(data, "the raw file")
            for (number, object) in file.objects {
                guard let stream = object.stream else { continue }
                // Without its two byte header, zlib data is what Foundation can read.
                let plain = (try? (Data(stream.dropFirst(2)) as NSData).decompressed(using: .zlib) as Data) ?? Data(stream)
                look(plain, "object \(number)")
            }
            return found
        }
        func finish(_ plan: Plan) -> (PDFDocument, Plan, String) {
            var result: (PDFDocument, Plan, String)?
            finished(plan) { result = ($0, $1, $2) }
            // The first time a new build reads text, macOS compiles its model, which can take over a minute on a busy Mac.
            let limit = Date().addingTimeInterval(240)
            while result == nil, Date() < limit { settle(0.02) }
            guard let result else { check(false, "redacting did not finish"); fatalError() }
            return result
        }

        // Page coordinates need not start at zero, and PDFKit moves them there when it saves a copied page.
        for (turn, corner) in [(0, CGPoint.zero), (90, .zero), (0, CGPoint(x: -60, y: -80)), (90, CGPoint(x: 15, y: 5))] {
            let made = samplePDF(["Name \(secret) Aminah", "Next page"])
            let first = made.page(at: 0)!
            first.setBounds(CGRect(x: corner.x, y: corner.y, width: 500 - corner.x, height: 680 - corner.y), for: .mediaBox)
            first.setBounds(CGRect(x: 20, y: 10, width: 460, height: 660), for: .cropBox)
            first.rotation = turn
            let field = PDFAnnotation(bounds: CGRect(x: 42, y: 400, width: 200, height: 24), forType: .widget, withProperties: nil)
            field.widgetFieldType = .text
            field.fieldName = "ic"
            field.widgetStringValue = secret
            first.addAnnotation(field)
            let comment = PDFAnnotation(bounds: CGRect(x: 300, y: 300, width: 20, height: 20), forType: .text, withProperties: nil)
            comment.contents = "Number \(secret)"
            first.addAnnotation(comment)
            load(PDFDocument(data: made.dataRepresentation()!)!, URL(fileURLWithPath: "Secret.pdf"))
            fit()
            settle(0.2)
            check(!traces(view.document!.dataRepresentation()!).isEmpty, "the search for traces finds nothing in the original")

            use(.redact)
            pull(CGPoint(x: 38, y: 396), CGPoint(x: 246, y: 428))
            check(tool == .redact && plan.redactions == [0] && plan.marks[0]?.last?.kind == .redact, "dragging made no redaction")
            find()
            checkSearch(secret, count: 1)
            check(available(#selector(redactMatches)), "matches cannot be redacted: \(matches.count) found, commands \(String(allowedCommands, radix: 2))")
            redactMatches()
            check(plan.marks[0]?.filter { $0.kind == .redact }.count == 2, "redacting the match gave \(plan.marks[0]?.count ?? 0) boxes")
            if turn == 0 { capture("redacting") }

            // An unfinished redaction must never be saved.
            check(view.document!.exportData() == nil && (try? PDFOutput(view.document!)) == nil, "a cover was exported as a redaction")
            let (doc, done, notes) = finish(plan)
            let data = try! PDFOutput(doc, originals: done.originals(in: source!)).data
            let left = traces(data)
            check(left.isEmpty, "turned \(turn), the secret is still in \(left)")
            check(notes.contains("1 redacted page is") && !notes.contains("Still in this file"), "the note says \(notes)")
            let saved = PDFDocument(data: data)!, page = saved.page(at: 0)!
            check(page.rotation == turn && page.bounds(for: .cropBox).size == CGSize(width: 460, height: 660) && page.annotations.isEmpty, "the redacted page changed shape")
            check(page.string?.contains("Aminah") == true, "what is left on the page cannot be searched: \(page.string ?? "")")
            check(saved.page(at: 1)!.string?.contains("Next page") == true, "another page changed")

            // The box is black where it was put, and the page around it still shows.
            page.rotation = 0
            let shot = NSBitmapImageRep(data: page.thumbnail(of: CGSize(width: 920, height: 1320), for: .cropBox).tiffRepresentation!)!
            func shade(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
                shot.colorAt(x: Int((x - 20) * 2), y: 1320 - Int((y - 10) * 2))!.usingColorSpace(.sRGB)!.redComponent
            }
            check(shade(140, 412) < 0.05 && shade(140, 440) > 0.95 && shade(300, 412) > 0.95, "turned \(turn) with the corner at \(corner), the black box is in the wrong place")

            // Every other way out of Weaver.
            check(traces(printJob()!.pdfPrintOperationDocument).isEmpty, "a print holds the secret")
            window.isDocumentEdited = true
            recoveryFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            draftRevision = nil
            saveDraft()
            draftQueue.sync {}
            check(traces(try! Data(contentsOf: draftFolder.appendingPathComponent(name))).isEmpty, "a recovery copy holds the secret")
            clearDraft()
            try? FileManager.default.removeItem(at: recoveryFolder)
            // The document on screen still has it, so undo works.
            undo()
            check(plan.marks[0]?.filter { $0.kind == .redact }.count == 1, "undo did not remove the redaction")
        }

        // The same words elsewhere are pointed out.
        let twice = samplePDF(["Aminah Yusof", "Dear Aminah Yusof"])
        twice.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Aminah Yusof"]
        load(PDFDocument(data: twice.dataRepresentation()!)!, URL(fileURLWithPath: "Twice.pdf"))
        settle(0.2)
        view.setCurrentSelection(view.document!.findString("Aminah Yusof", withOptions: []).first!, animate: false)
        redact()
        let notes = finish(plan).2
        check(notes.contains("on page 2") && notes.contains("in the title") && !notes.contains("on page 1"), "the note about other places says \(notes)")
        print("PASS: redacted text, form values and comments are gone from exports, prints and recovery copies")
    }
}

private extension NSPrintOperation {
    // Print to a file and read that.
    var pdfPrintOperationDocument: Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        printInfo.jobDisposition = .save
        printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        showsPrintPanel = false
        showsProgressPanel = false
        run()
        return (try? Data(contentsOf: url)) ?? Data(secretFallback.utf8)
    }
    private var secretFallback: String { "900101145678" }
}
