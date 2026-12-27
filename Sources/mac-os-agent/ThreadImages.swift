import AppKit
import ImageIO
import MacOSAgentCore
import SwiftUI

extension EnvironmentValues {
    /// Reads the bytes of an image the conversation shows, for its thumbnail. Nil when they are gone.
    @Entry var imageData: (ImageAttachment) -> Data? = { _ in nil }
}

/// Small images drawn from attached images' bytes, made once per image and size and kept, so a
/// conversation with images does not read, hash, and decode a 2,048 pixel PNG on every redraw.
@MainActor
enum ImageThumbnails {
    private static let cache = NSCache<NSString, NSImage>()

    /// A thumbnail whose long edge is `points` at the screen's scale, or nil when the bytes are
    /// gone or cannot be read. `data` is asked only when no thumbnail is kept, so a kept one costs
    /// no file read. An image's id is the hash of its bytes, so a kept thumbnail is never stale.
    /// A missing image is not kept: pasting the same picture again writes its file back under the
    /// same name, and its thumbnails should then show it. Asking again costs a failed file open.
    static func image(for attachment: ImageAttachment, points: CGFloat, data: () -> Data?) -> NSImage? {
        let key = "\(attachment.id)-\(Int(points))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = data() else { return nil }
        let pixels = Int(points * 2)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let thumbnail = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2))
        cache.setObject(thumbnail, forKey: key)
        return thumbnail
    }

    /// The whole image, for the larger view a click opens.
    static func fullImage(data: Data) -> NSImage? {
        NSImage(data: data)
    }
}


extension ImageThumbnails {
    /// What VoiceOver says for an image, such as "Image, 1280 by 800".
    static func spokenText(_ attachment: ImageAttachment) -> String {
        "Image, \(attachment.width) by \(attachment.height)"
    }
}
