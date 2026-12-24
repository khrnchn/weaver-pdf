import PDFKit

extension Reader {
    @objc func addBlank() {
        view.finishEditing()
        let row = index
        guard let page = view.document?.page(at: row) else { return }
        var box = CGRect(origin: .zero, size: page.bounds(for: .cropBox).size)
        if page.rotation % 180 != 0 { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
        let data = NSMutableData()
        guard let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil) else { return }
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        var next = plan
        guard let blank = PDFDocument(data: data as Data), next.append(blank) else { return }
        // Moving fails when it is already in place, after the last page.
        _ = next.move(IndexSet(integer: next.pages.count - 1), to: row + 1)
        next.selection = row + 1
        commit(next)
    }

    @objc func addNumbers() {
        view.finishEditing()
        guard let document = view.document else { return }
        var next = plan
        for row in plan.pages.indices {
            guard let page = document.page(at: row) else { continue }
            var mark = Markup(kind: .text, rect: .zero, color: Self.palette[0], size: 10, text: "\(row + 1)", font: "Helvetica", numbers: true)
            mark.turn = (page.rotation % 360 + 360) % 360
            let size = mark.textSize(width: 200)
            mark.rect = CGRect(weaver_footer(core_Cell(page.bounds(for: .cropBox)), Int32(mark.turn), size.width, size.height))
            guard blood_last_trap_code() == 0 else { return }
            let id = plan.pages[row] / 4
            next.marks[id, default: []].removeAll(where: \.numbers)
            next.marks[id, default: []].append(mark)
        }
        commit(next)
        refresh()
    }
}
