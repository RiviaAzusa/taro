import CoreGraphics
import Foundation
import ImageIO

func pngImage(at url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          CGImageSourceGetType(source) == "public.png" as CFString,
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw ProbeError("Cannot decode PNG: \(url.path)")
    }
    return image
}

func distinctColors(in image: CGImage, limit: Int = .max) throws -> Int {
    // Normalize palette, grayscale and alpha PNGs into the same premultiplied
    // sRGB format. Hidden RGB in fully transparent pixels does not count.
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let data = context.data else {
        throw ProbeError("Cannot allocate a pixel buffer")
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    var colors = Set<UInt32>()
    for y in 0..<image.height {
        let row = data.advanced(by: y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
        for x in 0..<image.width {
            colors.insert(row[x])
            if colors.count == limit { return limit }
        }
    }
    return colors.count
}
