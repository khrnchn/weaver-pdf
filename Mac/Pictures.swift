import PDFKit
import UniformTypeIdentifiers

// Read a picture upright and no larger than a page can show well. `size` is its size in points at its own resolution.
func readPicture(_ data: Data, longest: Int = 2400) -> (image: CGImage, size: CGSize)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: longest, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
    let pixels = CGFloat(max(facts[kCGImagePropertyPixelWidth] as? Int ?? 0, facts[kCGImagePropertyPixelHeight] as? Int ?? 0))
    let density = facts[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
    let points = pixels * 72 / (density >= 36 ? density : 72) / CGFloat(max(small.width, small.height))
    let size = CGSize(width: CGFloat(small.width) * points, height: CGFloat(small.height) * points)
    // PDFs store a JPEG as it is. Any other picture is stored without loss, which makes photos enormous.
    let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
    if [.jpeg, .heic, .heif].contains(type), let jpeg = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.85]),
       let provider = CGDataProvider(data: jpeg as CFData),
       let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
        return (image, size)
    }
    return (small, size)
}

extension Reader {
    @objc func addImage() {
        view.finishEditing()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addPicture(url)
    }

    func addPicture(_ url: URL, at point: NSPoint? = nil) {
        guard let data = try? Data(contentsOf: url), let picture = readPicture(data) else {
            warn("Could not read \(url.lastPathComponent) as an image.")
            return
        }
        let page = point.flatMap { view.page(for: $0, nearest: true) }
        insertPicture(picture.image, size: picture.size, row: page.flatMap { view.document?.index(for: $0) } ?? index, at: point)
    }

    var pastedPicture: (image: CGImage, size: CGSize)? {
        if let url = NSURL(from: clipboard) as URL?, url.isFileURL {
            guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true, let data = try? Data(contentsOf: url) else { return nil }
            return readPicture(data)
        }
        // Rich text can carry a picture of itself. Its words are more useful.
        guard clipboard.availableType(from: [.string]) == nil else { return nil }
        return [.png, .tiff].lazy.compactMap { self.clipboard.data(forType: $0) }.first.flatMap { readPicture($0) }
    }

    func insertPicture(_ picture: CGImage, size: CGSize, row: Int, at point: NSPoint?) {
        guard let page = view.document?.page(at: row) else { return }
        let box = page.bounds(for: .cropBox), sideways = page.rotation % 180 != 0
        var visible = view.convert(view.bounds, to: page).intersection(box)
        if visible.width * visible.height < box.width * box.height / 8 { visible = box }
        let across = sideways ? CGSize(width: size.height, height: size.width) : size
        let frame = weaver_picture(across.width, across.height, core_Cell(visible))
        guard blood_last_trap_code() == 0 else { return }
        var mark = newMark(.image, rect: CGRect(frame))
        mark.picture = picture
        mark.turn = (page.rotation % 360 + 360) % 360
        place(mark, row: row, page: page, visible: visible, point: point)
    }
}
