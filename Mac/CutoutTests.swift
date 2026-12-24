import AppKit
import ImageIO

extension Reader {
    func cutoutTest() {
        func cut(_ data: Data) -> NSBitmapImageRep? { cutOut(data).map { NSBitmapImageRep(cgImage: $0) } }
        let stroke = CGMutablePath()
        stroke.move(to: CGPoint(x: 400, y: 400))
        stroke.addCurve(to: CGPoint(x: 800, y: 400), control1: CGPoint(x: 600, y: 900), control2: CGPoint(x: 600, y: 0))
        let box = stroke.copy(strokingWithWidth: 9, lineCap: .butt, lineJoin: .miter, miterLimit: 10).boundingBoxOfPath
        // A page in light that fades to the right, with a hard shadow, noise, blue rules and a dark table on the left.
        func photo(ink: NSColor?, orientation: Int = 1) -> Data {
            let width = 1200, height = 900
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(srgbRed: 0.95, green: 0.88, blue: 0.74, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.65, blue: 0.8, alpha: 1))
            context.setLineWidth(2)
            for y in stride(from: 40, to: height, by: 70) {
                context.move(to: CGPoint(x: 0, y: y))
                context.addLine(to: CGPoint(x: width, y: y + 15))
            }
            context.strokePath()
            if let ink {
                context.setStrokeColor(ink.cgColor)
                context.setLineWidth(9)
                context.addPath(stroke)
                context.strokePath()
            }
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.13, blue: 0.08, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 90, height: height))
            let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
            var seed: UInt32 = 9
            for y in 0..<height {
                for x in 0..<width {
                    let light = (1 - 0.4 * Double(x) / 1200) * (x + y > 1050 ? 0.65 : 1)
                    seed = 1664525 &* seed &+ 1013904223
                    for c in 0..<3 {
                        let at = (y * width + x) * 4 + c
                        pixels[at] = UInt8(min(255, max(0, Double(pixels[at]) * light + Double(seed >> 24) / 25 - 5)))
                    }
                }
            }
            let data = NSMutableData()
            let file = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.7, kCGImagePropertyOrientation: orientation] as CFDictionary)
            CGImageDestinationFinalize(file)
            return data as Data
        }
        let pen = NSColor(srgbRed: 0.12, green: 0.2, blue: 0.6, alpha: 1)
        guard let ink = cut(photo(ink: pen)) else { return check(false, "no signature was found in a photo of one") }
        check(abs(CGFloat(ink.pixelsWide) - box.width) < 4 && abs(CGFloat(ink.pixelsHigh) - box.height) < 4,
              "the signature is cropped to \(ink.pixelsWide) by \(ink.pixelsHigh), not \(box.size)")
        var solid = 0, empty = 0
        for y in 0..<ink.pixelsHigh {
            for x in 0..<ink.pixelsWide {
                let color = ink.colorAt(x: x, y: y)!
                if color.alphaComponent == 0 { empty += 1 }
                if color.alphaComponent < 0.95 { continue }
                solid += 1
                check(color.blueComponent > color.redComponent + 0.2, "blue ink became \(color)")
            }
        }
        let total = ink.pixelsWide * ink.pixelsHigh
        check(solid > total / 20 && solid + empty > total * 9 / 10, "\(solid) solid and \(empty) clear of \(total) pixels")
        let turned = cut(photo(ink: pen, orientation: 6))
        check(turned.map { abs($0.pixelsWide - ink.pixelsHigh) < 4 && abs($0.pixelsHigh - ink.pixelsWide) < 4 } == true,
              "a turned photo is cropped to \(turned?.pixelsWide ?? 0) by \(turned?.pixelsHigh ?? 0)")
        check(cutOut(photo(ink: nil)) == nil && cutOut(Data("not a picture".utf8)) == nil, "a signature was found where there is none")

        // A picture that is transparent already is only cropped, so cutting it again changes nothing.
        let again = cut(ink.representation(using: .png, properties: [:])!)
        check(again?.pixelsWide == ink.pixelsWide && again?.pixelsHigh == ink.pixelsHigh, "a transparent picture was cropped again")
        for (x, y) in [(0, 0), (ink.pixelsWide / 2, ink.pixelsHigh / 2), (ink.pixelsWide / 4, ink.pixelsHigh / 8)] {
            check(abs(again!.colorAt(x: x, y: y)!.alphaComponent - ink.colorAt(x: x, y: y)!.alphaComponent) < 0.01, "a transparent picture changed")
        }
        print("PASS: a photographed signature is cut out of shadow, rules and table, and blank paper is refused")
    }
}
