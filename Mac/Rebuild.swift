import NaturalLanguage
import PDFKit
import Vision

private struct ScanWord {
    var text: String
    var line: Int
    var box: CGRect         // In pixels from the top left.
    var ink = CGRect.zero
    var weight = 0.0        // How many pixels of ink. None means the word belongs to a picture.
}

private struct Traced {
    var level = [[Double]](), upright = [[Double]](), boxes = [[Double]](), pictures = [[Double]](), bands = [[Double]](), words = [[Double]]()
}

private func trace(_ gray: CGContext, _ point: Double, _ words: [ScanWord] = []) throws -> Traced {
    let areas = words.map { core_trace_Word(x: $0.box.minX, y: $0.box.minY, width: $0.box.width, height: $0.box.height) }
    var count: UInt64 = 0
    let bytes = weaver_trace(gray.data!.assumingMemoryBound(to: UInt8.self), gray.width * gray.height, UInt64(gray.width), UInt64(gray.height), point, areas, areas.count, &count)
    guard blood_last_trap_code() == 0, let bytes else { throw FileProblem.verification }
    let data = Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
    return data.withUnsafeBytes { raw in
        var at = 48
        let parts = zip(0..<6, [3, 3, 5, 4, 4, 5]).map { part, size in
            (0..<Int(raw.load(fromByteOffset: part * 8, as: UInt64.self))).map { _ in
                defer { at += size * 8 }
                return (0..<size).map { raw.load(fromByteOffset: at + $0 * 8, as: Double.self) }
            }
        }
        return Traced(level: parts[0], upright: parts[1], boxes: parts[2], pictures: parts[3], bands: parts[4], words: parts[5])
    }
}

private func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

extension PDFPage {
    // The same page made of text, lines and pictures instead of one large picture, or nil if it shows hardly any words.
    // Call this on a page nothing else is using, since it draws off the main thread.
    func rebuiltScan() throws -> Data? {
        let start = rotation
        for turn in [0, 90, 180, 270] {
            rotation = (start + turn) % 360
            // Vision skips sideways text.
            if let data = try rebuilt() { return data.isEmpty ? nil : data }
        }
        return nil
    }

    // Nil if there are no words this way up, and empty if it is not worth trying another.
    private func rebuilt() throws -> Data? {
        let box = bounds(for: .cropBox), turned = rotation % 180 != 0
        // Photos of paper can say they are meters wide, so those count as A4.
        let long = max(box.width, box.height), shrink = long > 1300 ? 842 / long : 1
        let size = CGSize(width: (turned ? box.height : box.width) * shrink, height: (turned ? box.width : box.height) * shrink)
        let point = 200.0 / 72, wide = Int(size.width * point), high = Int(size.height * point)
        guard wide >= 200, high >= 200 else { return nil }
        guard let color = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let gray = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw FileProblem.verification }
        let sheet = CGRect(x: 0, y: 0, width: wide, height: high)
        displaysAnnotations = false
        func render(_ skew: Double) {
            color.saveGState()
            color.setFillColor(.white)
            color.fill(sheet)
            color.translateBy(x: sheet.midX, y: sheet.midY)
            color.rotate(by: skew * .pi / 180)
            color.translateBy(x: -sheet.midX, y: -sheet.midY)
            color.scaleBy(x: point * shrink, y: point * shrink)
            draw(with: .cropBox, to: color)
            color.restoreGState()
            gray.draw(color.makeImage()!, in: sheet)
        }
        render(0)
        let skew = weaver_skew(gray.data!.assumingMemoryBound(to: UInt8.self), wide * high, UInt64(wide), UInt64(high), point)
        guard blood_last_trap_code() == 0 else { throw FileProblem.verification }
        if abs(skew) > 0.07 { render(skew) }

        // Lines and boxes read as letters, so take them out first.
        let first = try trace(gray, point)
        let clean = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        clean.draw(gray.makeImage()!, in: sheet)
        clean.setFillColor(gray: 1, alpha: 1)
        func flipped(_ area: CGRect) -> CGRect { CGRect(x: area.minX, y: CGFloat(high) - area.maxY, width: area.width, height: area.height) }
        for b in first.boxes {
            let out = b[4] * 3 * point      // A tick can stick out.
            clean.fill(flipped(CGRect(x: b[0] - 2, y: b[1] - 2 - out, width: b[2] - b[0] + 8 + out, height: b[3] - b[1] + 8 + out)))
        }
        for l in first.level where l[2] - l[1] > 60 * point { clean.fill(flipped(CGRect(x: l[1], y: l[0] - 3, width: l[2] - l[1], height: 6))) }
        for l in first.upright where l[2] - l[1] > 50 * point { clean.fill(flipped(CGRect(x: l[0] - 3, y: l[1], width: 6, height: l[2] - l[1]))) }

        // The color of the darkest fifth of an area, or of the lightest.
        func tint(_ area: CGRect, _ light: Bool) -> (Double, Double, Double)? {
            let area = area.integral.intersection(sheet), pixels = color.data!.assumingMemoryBound(to: UInt8.self)
            guard !area.isEmpty else { return nil }
            var found = [(Int, Int)]()
            for y in Int(area.minY)..<Int(area.maxY) { for x in Int(area.minX)..<Int(area.maxX) {
                let at = y * color.bytesPerRow + x * 4
                found.append((Int(pixels[at]) + Int(pixels[at + 1]) + Int(pixels[at + 2]), at))
            } }
            found.sort { light ? $0.0 > $1.0 : $0.0 < $1.0 }
            let part = found.prefix(max(1, found.count / 5))
            func mean(_ k: Int) -> Double { Double(part.reduce(0) { $0 + Int(pixels[$1.1 + k]) }) / Double(part.count) / 255 }
            return (mean(0), mean(1), mean(2))
        }

        // The middle shade of a band, which has fewer letters than color.
        func shade(_ area: CGRect) -> (Double, Double, Double) {
            let area = area.integral.intersection(sheet), pixels = color.data!.assumingMemoryBound(to: UInt8.self)
            var parts = [[Double]](repeating: [], count: 3)
            for y in stride(from: Int(area.minY), to: Int(area.maxY), by: 2) { for x in stride(from: Int(area.minX), to: Int(area.maxX), by: 3) {
                for k in 0..<3 { parts[k].append(Double(pixels[y * color.bytesPerRow + x * 4 + k]) / 255) }
            } }
            return (median(parts[0]), median(parts[1]), median(parts[2]))
        }

        // Forms in Malaysia often repeat their labels in Chinese. Reading for that as well loses blanks between other
        // words, so only lines with Chinese in them come from there.
        let requests = [["en-US"], ["zh-Hans", "en-US"]].map { languages in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            // Correction swaps names and Malay words for English ones.
            request.usesLanguageCorrection = false
            request.recognitionLanguages = languages
            return request
        }
        try VNImageRequestHandler(cgImage: clean.makeImage()!).perform(requests)
        func chinese(_ line: VNRecognizedTextObservation) -> Int {
            line.topCandidates(1).first?.string.unicodeScalars.filter { (0x3400...0x9FFF).contains($0.value) }.count ?? 0
        }
        var readings = requests[0].results ?? []
        let other = (requests[1].results ?? []).filter { chinese($0) > 1 }
        if other.map(chinese).reduce(0, +) > 5 {
            readings.removeAll { line in other.contains { $0.boundingBox.insetBy(dx: 0, dy: $0.boundingBox.height * 0.2).contains(CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)) } }
            readings += other
        }
        // It does read words that are upside down.
        let letters = readings.reduce((0, 0)) { sum, line in
            let count = line.topCandidates(1).first?.string.count ?? 0
            return line.topRight.x < line.topLeft.x ? (sum.0, sum.1 + count) : (sum.0 + count, sum.1)
        }
        if letters.1 > letters.0 { return nil }
        var words = [ScanWord]()
        for (line, found) in readings.enumerated() {
            // What cannot be read stays a picture, and so does what stands at an angle.
            guard let best = found.topCandidates(1).first, best.confidence >= 0.3,
                  abs(found.topRight.y - found.topLeft.y) * CGFloat(high) < max(6, abs(found.topRight.x - found.topLeft.x) * CGFloat(wide) * 0.05) else { continue }
            for part in best.string.split(separator: " ") {
                guard let place = try? best.boundingBox(for: part.startIndex..<part.endIndex)?.boundingBox else { continue }
                let area = CGRect(x: place.minX * CGFloat(wide), y: (1 - place.maxY) * CGFloat(high), width: place.width * CGFloat(wide), height: place.height * CGFloat(high))
                // What is left of a box can look like a dot, and large colored letters are a logo.
                if !part.contains(where: { $0.isLetter || $0.isNumber }), first.boxes.contains(where: { CGRect(x: $0[0] - 9, y: $0[1] - 9, width: $0[2] - $0[0] + 18, height: $0[3] - $0[1] + 18).intersects(area) }) { continue }
                if area.height > 20 * point, let tint = tint(area, false), max(tint.0, tint.1, tint.2) - min(tint.0, tint.1, tint.2) > 0.25 { continue }
                words.append(ScanWord(text: String(part), line: line, box: area))
            }
        }
        // The lines of a grid can read as one large word over the real ones.
        words = words.filter { word in words.filter { $0.line != word.line && word.box.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }.count < 2 }
        guard words.reduce(0, { $0 + $1.text.count }) >= 20 else { return nil }
        // Vision is just as sure when it reads Arabic or Russian as Latin letters, but the result is no language it knows.
        let language = NLLanguageRecognizer(), known = ["en", "ms", "id", "zh-Hans", "zh-Hant", "fr", "de", "es", "pt", "it", "nl", "da", "nb", "sv"]
        language.processString(words.map(\.text).joined(separator: " "))
        if let (guess, chance) = language.languageHypotheses(withMaximum: 1).first, chance > 0.5, !known.contains(guess.rawValue) { return Data() }
        let found = try trace(gray, point, words)
        for (i, w) in found.words.enumerated() {
            words[i].ink = CGRect(x: w[0], y: w[1], width: w[2] - w[0], height: w[3] - w[1])
            words[i].weight = w[4]
        }

        // The family whose words are as wide for their height as the ones on the page.
        func shape(_ text: String, _ name: String) -> CGRect {
            CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: name, size: 100)!])), .useGlyphPathBounds)
        }
        let read = words.filter { $0.weight > 0 }
        guard !read.isEmpty else { return nil }
        let families = [("Helvetica", "Helvetica-Bold"), ("Times-Roman", "Times-Bold")]
        let misfits = families.map { family in
            median(read.filter { $0.text.count > 3 }.map { word in
                let natural = shape(word.text, family.0)
                return abs(log(word.ink.width / natural.width * natural.height / word.ink.height))
            })
        }
        let family = families[misfits[1] < misfits[0] * 0.93 ? 1 : 0]

        // Bold words fill more of the box around them than regular ones would.
        let square = CGContext(data: nil, width: 900, height: 60, bitsPerComponent: 8, bytesPerRow: 900, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        func filled(_ word: ScanWord) -> Double {
            let text = String(word.text.prefix(30)), natural = shape(text, family.0), whole = shape(word.text, family.0)
            square.setFillColor(gray: 0, alpha: 1)
            square.fill(CGRect(x: 0, y: 0, width: 900, height: 60))
            square.textPosition = CGPoint(x: 4, y: 16)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: family.0, size: 40)!, .foregroundColor: NSColor.white])), square)
            let regular = UnsafeRawBufferPointer(start: square.data, count: 54000).reduce(0) { $0 + Double($1) } / 255 / (natural.width * natural.height * 0.16)
            // The blur of a scan makes small letters look thicker than large ones.
            let blur = 0.8 + 9 * whole.height / (word.ink.height * 73)
            return word.weight / (word.ink.width * word.ink.height) / max(regular, 0.01) * min(1, whole.width / max(natural.width, 1)) / blur
        }
        struct Line { var words: [ScanWord], bold = [Bool](), shapes = [CGRect](), size = 0.0, base = 0.0, color = NSColor.black }
        var lines = Dictionary(grouping: read, by: \.line).sorted { $0.key < $1.key }.map { Line(words: $0.value) }
        let fills = lines.map { $0.words.map(filled) }
        // Up to half of a form can be bold.
        let every = zip(lines, fills).flatMap { line, fill in zip(line.words, fill).flatMap { Array(repeating: $1, count: $0.text.count) } }.sorted()
        let usual = every[every.count * 35 / 100]
        for i in lines.indices {
            let own = fills[i], words = lines[i].words, letters = words.map { min(Double($0.text.count), 6) }
            // One word alone says little, so its neighbors count too, and a short line is all one or the other.
            let whole = zip(own, letters).map(*).reduce(0, +) / letters.reduce(0, +)
            lines[i].bold = own.indices.map { k in
                let near = max(0, k - 1)...min(own.count - 1, k + 1)
                let around = near.map { own[$0] * letters[$0] }.reduce(0, +) / near.map { letters[$0] }.reduce(0, +)
                let found = (own[k] * letters[k] + around * 3) / (letters[k] + 3)
                return (own.count < 5 || abs(found / usual - 1.13) < 0.05 ? whole : found) > usual * 1.13
            }
            let shapes = zip(words, lines[i].bold).map { shape($0.text, $1 ? family.1 : family.0) }
            let across = words.map(\.ink.width).reduce(0, +) / shapes.map(\.width).reduce(0, +)
            let clear = words.indices.filter { words[$0].text.contains { $0.isLetter || $0.isNumber } }
            let up = median(clear.map { words[$0].ink.height / shapes[$0].height })
            let size = words.reduce(0) { $0 + $1.text.count } > 5 || clear.isEmpty ? across : up
            lines[i].shapes = shapes
            lines[i].size = size * 100 / point
            lines[i].base = median((clear.isEmpty ? Array(words.indices) : clear).map { words[$0].ink.maxY + shapes[$0].minY * size })
        }
        let bands = found.bands.map { b in
            let area = CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1])
            return (area: area, shade: shade(area))
        }
        // Lines that are nearly the same size are the same size, starting from what most letters have.
        var left = Array(lines.indices)
        while !left.isEmpty {
            func near(_ i: Int) -> [Int] { left.filter { abs(lines[$0].size / lines[i].size - 1) < 0.07 } }
            let group = left.map(near).max { a, b in
                a.reduce(0) { $0 + lines[$1].words.reduce(0) { $0 + $1.text.count } } < b.reduce(0) { $0 + lines[$1].words.reduce(0) { $0 + $1.text.count } }
            }!
            let size = median(group.flatMap { i in Array(repeating: lines[i].size, count: lines[i].words.reduce(0) { $0 + $1.text.count }) })
            for i in group { lines[i].size = max(4, (size * 2).rounded() / 2) }
            left.removeAll { group.contains($0) }
        }
        // Lines side by side stand on one line.
        var row = [Int]()
        for i in lines.indices.sorted(by: { lines[$0].base < lines[$1].base }) + [-1] {
            if i >= 0, let first = row.first, lines[i].base < lines[first].base + 1.2 * point { row.append(i); continue }
            let base = median(row.map { lines[$0].base })
            for k in row { lines[k].base = base }
            row = [i]
        }
        for i in lines.indices {
            let area = lines[i].words.map(\.ink).reduce(CGRect.null) { $0.union($1) }
            var light = false
            if let band = bands.first(where: { $0.area.contains(CGPoint(x: area.midX, y: area.midY)) })?.shade, let dark = tint(area, false), let bright = tint(area, true) {
                light = bright.0 + bright.1 + bright.2 - band.0 - band.1 - band.2 > band.0 + band.1 + band.2 - dark.0 - dark.1 - dark.2
            }
            if let c = tint(area, light), light || max(c.0, c.1, c.2) - min(c.0, c.1, c.2) > 0.25 { lines[i].color = NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1) }
            if light, let c = tint(area, true), min(c.0, c.1, c.2) > 0.6 { lines[i].color = .white }
        }

        let output = NSMutableData()
        var paper = CGRect(origin: .zero, size: size)
        guard let page = CGContext(consumer: CGDataConsumer(data: output)!, mediaBox: &paper, nil) else { throw FileProblem.verification }
        page.beginPDFPage(nil)
        // Pictures lose the words that become text.
        for word in read {
            let c = bands.first { $0.area.contains(CGPoint(x: word.box.midX, y: word.box.midY)) }?.shade ?? (1, 1, 1)
            color.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
            color.fill(flipped(word.box.insetBy(dx: -point, dy: -point)))
        }
        let rest = color.makeImage()!
        page.scaleBy(x: 1 / point, y: 1 / point)
        for (area, c) in bands {
            page.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
            page.fill(flipped(area))
        }
        for p in found.pictures {
            let area = CGRect(x: p[0], y: p[1], width: p[2] - p[0], height: p[3] - p[1])
            if let part = rest.cropping(to: area) { page.draw(part, in: flipped(area)) }
        }
        page.setFillColor(.black)
        page.setLineWidth(point / 2)
        func stroke(_ from: CGPoint, _ to: CGPoint) {
            page.move(to: CGPoint(x: from.x, y: CGFloat(high) - from.y))
            page.addLine(to: CGPoint(x: to.x, y: CGFloat(high) - to.y))
            page.strokePath()
        }
        for l in found.level { stroke(CGPoint(x: l[1], y: l[0]), CGPoint(x: l[2], y: l[0])) }
        for l in found.upright { stroke(CGPoint(x: l[0], y: l[1]), CGPoint(x: l[0], y: l[2])) }
        for b in found.boxes {
            // Without its shadow, so a column of boxes does not look like a table.
            let side = min(b[2] - b[0], b[3] - b[1]) * 0.8
            let area = flipped(CGRect(x: (b[0] + b[2] - side) / 2, y: (b[1] + b[3] - side) / 2, width: side, height: side))
            page.stroke(area)
            if b[4] == 1 {
                page.textMatrix = .identity
                page.textPosition = CGPoint(x: area.midX - side * 0.33, y: area.midY - side * 0.36)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "X", attributes: [.font: NSFont(name: "Helvetica", size: side)!])), page)
            }
        }
        for line in lines {
            let size = line.size * point / 100
            for (k, (word, natural)) in zip(line.words, line.shapes).enumerated() {
                let font = NSFont(name: line.bold[k] ? family.1 : family.0, size: 100)!
                let text = CTLineCreateWithAttributedString(NSAttributedString(string: word.text + " ", attributes: [.font: font, .foregroundColor: line.color]))
                let stretch = min(2, max(0.5, word.ink.width / max(natural.width, 1) / size))
                page.saveGState()
                page.translateBy(x: word.ink.minX - natural.minX * size * stretch, y: CGFloat(high) - line.base)
                page.scaleBy(x: size * stretch, y: size)
                page.textMatrix = .identity
                page.textPosition = .zero
                CTLineDraw(text, page)
                page.restoreGState()
            }
        }
        page.endPDFPage()
        page.closePDF()
        return output as Data
    }

    // The font, size and baseline that make new words look like the line a scan shows at `area`. `serif` asks for Times.
    func scannedLook(_ text: String, at area: CGRect, serif: Bool) -> (font: String, size: CGFloat, ink: CGRect, base: CGFloat)? {
        guard rotation % 360 == 0, let page = copy() as? PDFPage else { return nil }
        page.displaysAnnotations = false
        let crop = bounds(for: .cropBox), place = area.insetBy(dx: -3, dy: -area.height * 0.3), point = 4.0
        let wide = Int(place.width * point), high = Int(place.height * point)
        guard wide > 0, high > 0, wide * high < 40_000_000 else { return nil }
        func measure(_ tall: Double, _ draw: (CGContext) -> Void) -> core_trace_Inked? {
            guard let gray = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(),
                                       bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            gray.setFillColor(gray: 1, alpha: 1)
            gray.fill(CGRect(x: 0, y: 0, width: wide, height: high))
            gray.scaleBy(x: point, y: point)
            draw(gray)
            var found = core_trace_Inked()
            weaver_line(gray.data!.assumingMemoryBound(to: UInt8.self), wide * high, UInt64(wide), UInt64(high), point, tall * point, &found)
            return blood_last_trap_code() == 0 && found.amount > 0 ? found : nil
        }
        func scan(_ context: CGContext) {
            context.translateBy(x: crop.minX - place.minX, y: crop.minY - place.minY)
            page.draw(with: .cropBox, to: context)
        }
        guard let whole = measure(1, scan) else { return nil }
        let ink = CGRect(x: place.minX + whole.left / point, y: place.maxY - whole.bottom / point, width: (whole.right - whole.left) / point, height: (whole.bottom - whole.top) / point)
        func fit(_ name: String) -> (line: CTLine, natural: CGRect, size: CGFloat, tall: CGFloat)? {
            let font = NSFont(name: name, size: 100)!, line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            let natural = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard natural.width > 0, natural.height > 0 else { return nil }
            // Specks make a line look taller, and one spread to the margin looks wider.
            let size = min(ink.height / natural.height, ink.width / natural.width)
            return (line, natural, size, font.xHeight * size)
        }
        let names = serif ? ["Times-Roman", "Times-Bold"] : ["Helvetica", "Helvetica-Bold"]
        guard let plain = fit(names[0]), let bold = fit(names[1]) else { return nil }
        let up = place.height * 0.35
        guard let seen = measure(plain.tall, scan), let drawn = measure(plain.tall, { context in
            context.scaleBy(x: plain.size, y: plain.size)
            context.textPosition = CGPoint(x: 3 / plain.size - plain.natural.minX, y: up / plain.size)
            CTLineDraw(plain.line, context)
        }) else { return nil }
        let heavy = seen.amount > drawn.amount * 1.13, size = ((heavy ? bold : plain).size * 200).rounded() / 2
        guard (4...72).contains(size) else { return nil }
        return (names[heavy ? 1 : 0], size, ink, place.minY + up + (drawn.base - seen.base) / point)
    }
}
