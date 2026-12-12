import ImageIO
import SwiftUI
import UIKit

/// A row's picture. Replaces `AsyncImage`, which keeps no decoded image (so
/// scrolling back down a list fetched and decoded every picture again) and
/// decodes the paper's full-size photo, often 1000+ pixels across, to show it
/// at 64 points. Here the picture is shrunk to the size it is shown at, off
/// the main thread, and kept in memory. The bytes still come through
/// `URLCache` (see `QuioscHTTP.configureImageCache`).
struct Thumbnail: View {
    let url: URL
    let side: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    init(url: URL, side: CGFloat = 64) {
        self.url = url
        self.side = side
        // Already decoded: show it in the first frame, with no placeholder flash.
        _image = State(initialValue: ThumbnailCache.shared.cached(url))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.secondary.opacity(0.1)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: url) {
            if let cached = ThumbnailCache.shared.cached(url) {
                if image !== cached { image = cached }
                return
            }
            image = nil
            image = await ThumbnailCache.shared.load(url, pixels: side * displayScale)
        }
    }
}

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        // A 192 × 192 picture is about 150 KB decoded; this is about 60 MB at most.
        cache.countLimit = 400
        return cache
    }()

    func cached(_ url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    /// `pixels`: the shorter side wanted, in pixels.
    func load(_ url: URL, pixels: CGFloat) async -> UIImage? {
        guard let loaded = try? await URLSession.shared.data(from: url) else { return nil }
        let data = loaded.0
        if let http = loaded.1 as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
        let image = await Task.detached(priority: .utility) {
            Self.downsample(data, shortSide: pixels)
        }.value
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    /// Decodes only as many pixels as are shown. ImageIO sizes a thumbnail by
    /// its longer side, so that is scaled up to keep the shorter side sharp
    /// once the square crops it.
    static func downsample(_ data: Data, shortSide: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        var longSide = shortSide
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           w > 0, h > 0 {
            longSide = shortSide * CGFloat(min(max(w, h) / min(w, h), 4))
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(longSide.rounded(.up))),
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
