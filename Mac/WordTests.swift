import PDFKit

// Draw a small form, make a Word file from it and read back what Word would.
func wordTests() throws {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 500, height: 680)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    func line(_ a: CGPoint, _ b: CGPoint) { context.move(to: a); context.addLine(to: b); context.strokePath() }
    func write(_ text: String, _ x: CGFloat, _ y: CGFloat, bold: Bool = false) {
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont(name: bold ? "Helvetica-Bold" : "Helvetica", size: 11)!])
    }
    context.beginPDFPage(nil)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    write("Fish & chips <menu>", 40, 620, bold: true)
    write("This paragraph is long enough to fill the whole line and then", 40, 590)
    write("carry on below it, so Word has to see it as one.", 40, 577)
    for x in [40.0, 200, 360] { line(CGPoint(x: x, y: 500), CGPoint(x: x, y: 550)) }
    for y in [500.0, 525, 550] { line(CGPoint(x: 40, y: y), CGPoint(x: 360, y: y)) }
    for (i, text) in ["Name", "Aisyah", "City", "Ipoh"].enumerated() { write(text, 46 + CGFloat(i % 2) * 160, 532 - CGFloat(i / 2) * 25) }
    context.stroke(CGRect(x: 40, y: 450, width: 10, height: 10))
    write("I agree", 58, 450)
    context.endPDFPage()
    context.beginPDFPage(nil)
    write("Second page", 40, 600)
    context.endPDFPage()
    NSGraphicsContext.current = nil
    context.closePDF()

    let file = try WordFile(data as Data)
    let directory = URL(fileURLWithPath: ".build").appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("form.docx")
    try file.write(to: output)
    do {
        try file.write(to: output)
        preconditionFailure("Replaced existing output")
    } catch is TextProblem {}

    func part(_ name: String) throws -> Data {
        let unzip = Process(), pipe = Pipe()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", output.path, name]
        unzip.standardOutput = pipe
        try unzip.run()
        let result = pipe.fileHandleForReading.readDataToEndOfFile()
        unzip.waitUntilExit()
        precondition(unzip.terminationStatus == 0)
        return result
    }
    let doc = try XMLDocument(data: try part("word/document.xml"))
    // Only words carry text.
    func texts(_ name: String) throws -> [String] { try doc.nodes(forXPath: "//*[local-name()='\(name)']").compactMap(\.stringValue) }
    let paragraphs = try texts("p")
    precondition(file.pictured == 0 && paragraphs.contains("Fish & chips <menu>") && paragraphs.contains("Second page"))
    precondition(paragraphs.contains("This paragraph is long enough to fill the whole line and then carry on below it, so Word has to see it as one."))
    let cells = try texts("tc")
    precondition(cells == ["Name", "Aisyah", "City", "Ipoh"])
    precondition(paragraphs.contains { $0.hasPrefix("☐") && $0.hasSuffix("I agree") })
    let sections = try doc.nodes(forXPath: "//*[local-name()='sectPr']"), bold = try doc.nodes(forXPath: "//*[local-name()='b']")
    precondition(sections.count == 2 && !bold.isEmpty)

    do {
        _ = try WordFile(data as Data) { $0 == 0 }
        preconditionFailure("Did not stop")
    } catch is CancellationError {}
    print("PASS: Word export")
}
