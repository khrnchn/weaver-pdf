import AppKit
import ImageIO

// The ink of a photographed signature on a transparent background, cropped to it. Nil when no signature is found.
func cutOut(_ data: Data) -> CGImage? {
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 2000]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let photo = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: photo.width, height: photo.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = context.data else { return nil }
    context.draw(photo, in: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
    var crop = core_Cell()
    let found = weaver_cutout(pixels.assumingMemoryBound(to: UInt8.self), context.bytesPerRow * context.height,
                              UInt64(context.bytesPerRow), UInt64(context.width), UInt64(context.height), &crop)
    guard blood_last_trap_code() == 0, found == 1 else { return nil }
    return context.makeImage()?.cropping(to: CGRect(crop))
}
