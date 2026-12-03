import AppKit
import WebKit

extension WebEditor {
    private func snapshotBitmap(_ config: WKSnapshotConfiguration) throws -> NSBitmapImageRep {
        var pending: Result<NSImage, Error>?
        view.takeSnapshot(with: config) { image, error in
            pending = image.map(Result.success) ?? .failure(error ?? ProbeError("WKWebView returned no snapshot"))
        }
        try wait("WKWebView snapshot") { pending != nil }
        guard let bitmap = try pending?.get().tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) else {
            throw ProbeError("Cannot read snapshot pixels")
        }
        return bitmap
    }

    func snapshot(to path: String, allowBlank: Bool) throws -> String {
        _ = try evaluate("await document.fonts.ready;")
        let config = WKSnapshotConfiguration()
        config.rect = view.bounds
        config.snapshotWidth = NSNumber(value: Double(view.bounds.width))
        let width = Int(view.bounds.width) * 2
        let height = Int(view.bounds.height) * 2
        var bitmap = try snapshotBitmap(config)
        if bitmap.pixelsWide != width || bitmap.pixelsHigh != height {
            // snapshotWidth is in points, and WebKit applies the backing scale.
            let scale = Double(bitmap.pixelsWide) / view.bounds.width
            config.snapshotWidth = NSNumber(value: Double(width) / scale)
            bitmap = try snapshotBitmap(config)
        }
        guard bitmap.pixelsWide == width, bitmap.pixelsHigh == height else {
            throw ProbeError("WKWebView could not produce a \(width)×\(height) snapshot")
        }
        guard let image = bitmap.cgImage else { throw ProbeError("Cannot read snapshot pixels") }
        let colors = try distinctColors(in: image, limit: 3)
        guard allowBlank || colors > 2 else {
            throw ProbeError("Blank snapshot: distinctColors=\(colors). Use --allow-blank if this is intentional.")
        }
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw ProbeError("Cannot encode snapshot as PNG")
        }
        try png.write(to: URL(fileURLWithPath: path), options: .atomic)
        let colorCount = colors == 3 ? ">=3" : "=\(colors)"
        return "\(path) \(width)x\(height) distinctColors\(colorCount)"
    }
}
