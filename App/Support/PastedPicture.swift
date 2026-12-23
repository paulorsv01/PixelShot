import AppKit
import PixelKit

extension NSPasteboard {
    /// An image that was copied, or an image file copied in the Finder, with its pixels per point.
    var picture: (image: CGImage, scale: CGFloat)? {
        // Files come first because the Finder also copies their icon as an image.
        let files = readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let copied = files.lazy.compactMap { try? Data(contentsOf: $0) } + [PasteboardType.png, .tiff].lazy.compactMap { self.data(forType: $0) }
        return copied.compactMap { data in ImageFile.decode(data).map { ($0, ImageFile.scale(of: data)) } }.first
    }
}
