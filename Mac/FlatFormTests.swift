import PDFKit

// No form fields here, only drawing: a rule, underscores, a tick box and two ways to draw character boxes.
let flatForm = """
BT /F1 12 Tf 72 602 Td (Name) Tj 0 -40 Td (City ____________________) Tj ET
0.8 w 120 600 m 320 600 l S
72 500 14 14 re S
BT /F1 12 Tf 96 502 Td (I agree) Tj ET
\((0..<8).map { "\(72 + $0 * 18) 440 18 20 re S" }.joined(separator: "\n"))
72 390 108 20 re S
\((1..<6).map { "\(72 + $0 * 18) 390 m \(72 + $0 * 18) 410 l S" }.joined(separator: "\n"))
"""

extension Reader {
    func flatTest() {
        window.setContentSize(NSSize(width: 1040, height: 700))
        load(PDFDocument(data: plainPDF(flatForm))!, URL(fileURLWithPath: "Flat.pdf"))
        fit()
        settle()
        colors = [:]
        sizes = [:]
        textFont = "Helvetica"
        func type(_ text: String) {
            view.field!.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        func last() -> Markup { plan.marks[0]!.last! }
        // Lowest inked row of a text mark, which is its baseline for letters without tails.
        func baseline(_ rect: CGRect) -> CGFloat {
            let output = PDFDocument(data: try! PDFOutput(view.document!).data)!
            let image = withExtendedLifetime(output) { output.page(at: 0)!.pixels() }, blank = source!.page(at: 0)!.pixels()
            let rows = (Int((792 - rect.maxY) * 2)..<Int((792 - rect.minY + 4) * 2)).filter { y in
                (Int(rect.minX * 2)..<Int(rect.maxX * 2)).contains { x in
                    image.colorAt(x: x, y: y)!.redComponent < 0.5 && blank.colorAt(x: x, y: y)!.redComponent > 0.9
                }
            }
            return 792 - CGFloat(rows.last ?? 0) / 2
        }

        for (y, line) in [(CGFloat(608), CGFloat(600)), (566, 561)] {
            textTool()
            press(CGPoint(x: 150, y: y))
            type("Siti")
            view.finishEditing()
            let foot = baseline(last().rect)
            check(foot > line && foot < line + 4, "text sits at \(foot) for a line at \(line)")
            check(abs(last().rect.minX - 150) < 2, "snapping moved the text sideways to \(last().rect.minX)")
        }
        textTool()
        press(CGPoint(x: 400, y: 200))
        type("Free")
        view.finishEditing()
        check(abs(last().rect.midY - 200) < 2, "text away from any line moved to \(last().rect)")

        for (y, count, text) in [(CGFloat(450), 8, "24122026"), (400, 6, "901231")] {
            textTool()
            press(CGPoint(x: 80, y: y))
            check(view.editingMark?.cells == count, "found \(view.editingMark?.cells ?? 0) of \(count) character boxes")
            for character in text + "9" { view.field!.keyDown(with: key(String(character), code: 0, modifiers: [])) }
            check(view.field!.string == text, "\(count) boxes took \(view.field!.string)")
            settle()
            capture("flat-boxes-\(count)")
            view.finishEditing()
            let image = PDFDocument(data: try! PDFOutput(view.document!).data)!
            let shot = withExtendedLifetime(image) { image.page(at: 0)!.pixels() }
            for i in 0..<count {
                let middle = (72 + CGFloat(i) * 18 + 9) * 2
                let columns = (Int(middle - 15)..<Int(middle + 15)).filter { x in
                    (Int((792 - y - 7) * 2)..<Int((792 - y + 7) * 2)).contains { shot.colorAt(x: x, y: $0)!.redComponent < 0.5 }
                }
                check(!columns.isEmpty && abs(CGFloat(columns.first! + columns.last!) / 2 - middle) < 4, "character \(i + 1) of \(count) is at \(columns)")
            }
        }

        let marks = plan.marks[0]!.count
        tick()
        let spot = CGPoint(x: 76, y: 511)
        let place = view.convert(view.convert(spot, from: view.document!.page(at: 0)!), to: nil)
        view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: place, modifierFlags: [], timestamp: 0,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        let preview = view.stampPreview?.1.rect ?? .zero
        check(CGRect(x: 72, y: 500, width: 14, height: 14).contains(preview) && abs(preview.midX - 79) < 1 && abs(preview.midY - 507) < 1,
              "the tick previews at \(preview)")
        press(spot)
        check(last().rect == preview && tool == .tick, "the tick landed at \(last().rect)")
        cross()
        press(CGPoint(x: 300, y: 300))
        check(plan.marks[0]!.count == marks + 2 && last().kind == .check && abs(last().rect.midX - 300) < 1, "the cross landed at \(last().rect)")
        view.keyDown(with: key("\u{1b}", code: 53, modifiers: []))
        check(tool == .select, "Escape did not leave the cross tool")

        dateTool()
        press(CGPoint(x: 200, y: 608))
        let today = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
        check(last().text == today && last().cells == 0 && view.picked != nil, "the date reads \(last().text)")
        undo()
        deleteBoxes()
        dateTool()
        press(CGPoint(x: 80, y: 450))
        check(last().cells == 8 && last().text.count == 8 && last().text.allSatisfy(\.isNumber), "a date in boxes reads \(last().text)")
        settle()
        capture("flat-form")
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! PDFOutput(view.document!).data.write(to: URL(fileURLWithPath: ".build/Weaver-Flat-Check.pdf"))
        }
        let raw = String(decoding: try! PDFOutput(view.document!).data, as: UTF8.self)
        let streams = raw.components(separatedBy: "\nstream\n").dropLast().map { $0.components(separatedBy: " obj\n").last! }
        check(streams.count > 3 && streams.allSatisfy { $0.contains("/Length ") }, "an exported text box has a font without a length")
        let boxes = try! PageFile(PDFOutput(view.document!).data).objects.values.compactMap(\.head.dict).filter { $0["Subtype"]?.name == "FreeText" }
        let looks = boxes.map { String(decoding: $0["DA"]?.string ?? [], as: UTF8.self) }
        check(!looks.isEmpty && looks.allSatisfy { $0.hasPrefix("/Helvetica 1") && $0.hasSuffix(" rg") }, "text boxes name their fonts as \(looks)")
        while !history.isEmpty { undo() }
        print("PASS: flat forms snap text to lines, fit character boxes, center ticks and place dates")
    }

    private func deleteBoxes() {
        let box = plan.marks[0]!.first { $0.cells == 8 }!
        view.picked = Pick(row: 0, target: .mark(box.id))
        deletePicked()
    }
}
