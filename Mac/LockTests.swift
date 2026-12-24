import PDFKit

func lockTests() throws {
    let form = PDFDocument(data: plainForm())!
    let widgets = form.page(at: 0)!.formWidgets
    widgets.first { $0.fieldName == "Name" }!.widgetStringValue = "Private Person"
    widgets.first { $0.fieldName == "Agree" }!.buttonWidgetState = .onState
    widgets.last { $0.fieldName == "Size" }!.buttonWidgetState = .onState
    form.insert(samplePDF(["Confidential page"]).page(at: 0)!, at: 1)
    form.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Hidden title"]
    let data = try PDFOutput(form).data
    let plain = PDFDocument(data: data)!
    func pixels(_ pdf: PDFDocument, _ i: Int) -> Data {
        let page = pdf.page(at: i)!, size = page.bounds(for: .mediaBox).size
        return page.thumbnail(of: NSSize(width: size.width * 2, height: size.height * 2), for: .mediaBox).tiffRepresentation!
    }

    // Accents typed as one character or two, letters that look alike, odd spaces, and characters outside the first plane.
    for password in ["simple", "with space ", "caf\u{E9}", "cafe\u{301}", "\u{FB01}sh\u{A0}\u{FF21}", "пароль", "パスワード", "漢字", "كلمة", "हिन्दी", "ไทยกำ", "\u{1F511}key",
                     "\u{2764}\u{FE0F}", "soft\u{AD}hyphen", String(repeating: "x", count: 200), String(repeating: "\u{E9}\u{1F511}", count: 40)] {
        let result = try locked(data, password: password)
        for word in ["Private", "Confidential", "Hidden", "Agree", "Small", "Large", "/Yes", "Perak", "Application"] {
            let bytes = Data(word.utf8), wide = word.data(using: .utf16BigEndian)!
            for form in [bytes, wide, Data(bytes.map { String(format: "%02X", $0) }.joined().utf8), Data(wide.map { String(format: "%02X", $0) }.joined().utf8)] {
                check(result.range(of: form) == nil, "\(word) can be read without the password")
            }
        }
        let forms = try passwordForms(password)
        for wrong in ["", "?" + password, "wrong"] {
            let pdf = PDFDocument(data: result)!
            check(pdf.isLocked && !pdf.unlock(withPassword: wrong) && pdf.isLocked && pdf.string?.isEmpty != false, "\(password) also opens with \(wrong)")
        }
        // The form other readers send reaches Core Graphics as it is.
        let raw = CGPDFDocument(CGDataProvider(data: result as CFData)!)!
        check(!raw.isUnlocked && raw.unlockWithPassword(forms.standard), "\(password) fails in readers that follow the standard")
        let pdf = PDFDocument(data: result)!
        check(pdf.isLocked && pdf.unlock(withPassword: password) && !pdf.isLocked, "\(password) does not open the file")
        check(pdf.allowsCopying && pdf.allowsPrinting && pdf.allowsDocumentAssembly && pdf.allowsDocumentChanges, "\(password) opens a limited file")
        check(pdf.pageCount == 2 && pdf.string == plain.string, "locking changed the text")
        check(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Hidden title", "locking lost the title")
        for i in 0..<2 {
            check(pdf.page(at: i)!.formValues == plain.page(at: i)!.formValues, "locking changed the form")
            check(pixels(pdf, i) == pixels(plain, i), "locking changed how page \(i + 1) looks")
        }
    }

    func refused(_ data: Data, _ password: String, as expected: LockProblem) {
        do {
            _ = try locked(data, password: password)
            check(false, "locked with \(password.debugDescription), expected \(expected)")
        } catch { check(error as? LockProblem == expected, "\(password.debugDescription) gave \(error), expected \(expected)") }
    }
    refused(data, "", as: .emptyPassword)
    refused(data, "\u{AD}\u{200B}", as: .emptyPassword)
    refused(data, "a\u{7}", as: .unusablePassword)
    refused(data, "a\u{202E}b", as: .unusablePassword)
    let once = try locked(data, password: "a")
    refused(once, "b", as: .alreadyLocked)
    refused(Data(), "a", as: .failed)
    refused(data.prefix(data.count / 2), "a", as: .failed)
    check(try! locked(data, password: "a") != once, "two copies share their random bytes")
    print("PASS: locked copies open only with the password, in each form readers send, and keep text, form and looks")
}
