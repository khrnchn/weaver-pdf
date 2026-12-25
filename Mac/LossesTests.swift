import PDFKit

extension Reader {
    func lossesTest() {
        // One signature field inside another field, one file for the document and one pinned to the page.
        func file(signed: Bool, attached: Bool) -> Data {
            rawPDF(["<</Type/Catalog/Pages 2 0 R/AcroForm<</SigFlags 3/Fields[4 0 R]>>\(attached ? "/Names<</EmbeddedFiles<</Kids[7 0 R]>>>>" : "")>>",
                    "<</Type/Pages/Kids[3 0 R]/Count 1>>",
                    "<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Annots[5 0 R\(attached ? " 10 0 R" : "")]>>",
                    "<</FT/Sig/T(Approval)/Kids[5 0 R]>>",
                    "<</Type/Annot/Subtype/Widget/F 4/Parent 4 0 R/T(One)/Rect[100 100 300 150]\(signed ? "/V 6 0 R" : "")>>",
                    "<</Type/Sig/Filter/Adobe.PPKLite/SubFilter/adbe.pkcs7.detached/ByteRange[0 1 2 3]/Contents<00>>>",
                    "<</Names[(a.txt) 8 0 R]>>", "<</Type/Filespec/F(a.txt)/EF<</F 9 0 R>>>>",
                    "<</Type/EmbeddedFile/Length 5>>\nstream\nhello\nendstream",
                    "<</Type/Annot/Subtype/FileAttachment/FS 8 0 R/Rect[20 20 40 40]>>"])
        }
        for (signed, attached) in [(false, false), (true, false), (false, true)] {
            load(PDFDocument(data: file(signed: signed, attached: attached))!, URL(fileURLWithPath: "Signed.pdf"))
            check(source!.isSigned == signed && source!.attachedFiles == (attached ? 2 : 0), "found signature \(source!.isSigned) and \(source!.attachedFiles) files")
            rotate()
            let copy = try! PDFOutput(view.document!, originals: plan.originals(in: source!)).data
            let kept = PDFDocument(data: copy)!.attachedFiles, note = losses(in: copy)
            check(note.contains("digitally signed") == signed, "the signature note reads \(note)")
            check(note.contains("attached file") == (attached && kept < 2), "\(kept) files kept, the note reads \(note)")
            check(losses(in: nil).contains("2 attached files") == attached, "a split says \(losses(in: nil))")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("weaver-losses-\(getpid())")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try! file(signed: true, attached: true).write(to: folder.appendingPathComponent("signed.pdf"))
        let said = try! Operation(["rotate", "--output", folder.appendingPathComponent("turned.pdf").path, "--pages", "1", folder.appendingPathComponent("signed.pdf").path]).run()
        check(said.contains("digitally signed") && said.contains("attached file"), "the command line says \(said)")
        window.isDocumentEdited = false
        print("PASS: the save panel tells when a copy loses a digital signature or attached files")
    }
}
