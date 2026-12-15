import CoreImage
import UIKit

/// Song covers. `Covers.url` gives a `ytcover://<videoId>?size=N` address;
/// the pipeline turns it into YouTube's thumbnail, cuts off the black bars
/// and makes it square (what `drift serve`'s /cover used to do).
enum Covers {
    static func url(_ id: String, size: Int = 1000) -> URL? {
        URL(string: "ytcover://\(id)?size=\(size)")
    }
}

/// Loads covers and Google CDN images, keeps decoded images in memory and
/// responses on disk.
final class ImagePipeline {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSURL, UIImage>()
    private let session: URLSession

    private init() {
        memory.countLimit = 300
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    func cached(_ url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        let loaded: UIImage?
        if url.scheme == "ytcover" {
            loaded = await cover(url)
        } else {
            loaded = await fetch(url).flatMap(UIImage.init(data:))
        }
        guard let image = loaded else { return nil }
        let prepared = await image.byPreparingForDisplay() ?? image
        memory.setObject(prepared, forKey: url as NSURL)
        return prepared
    }

    private func fetch(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private func cover(_ url: URL) async -> UIImage? {
        guard let id = url.host else { return nil }
        let size = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "size" }?.value.flatMap(Int.init) ?? 1000
        // small sizes don't need the 1280px original
        let names = size > 480 ? ["maxresdefault", "sddefault", "hqdefault"] : ["hqdefault"]
        for name in names {
            guard let src = URL(string: "https://i.ytimg.com/vi/\(id)/\(name).jpg"),
                  let data = await fetch(src), let image = UIImage(data: data) else { continue }
            return await Task.detached(priority: .utility) {
                image.squareCover(size: CGFloat(min(max(size, 64), 1000)))
            }.value
        }
        return nil
    }
}

extension UIImage {
    /// Trims black letterbox bars, then crops the middle square and scales it to `size` px.
    func squareCover(size: CGFloat) -> UIImage {
        guard let cg = cgImage else { return self }
        let w = cg.width, h = cg.height
        guard w >= 16, h >= 16 else { return self }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return self }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let barMax: UInt8 = 24
        func dark(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return pixels[i] <= barMax && pixels[i + 1] <= barMax && pixels[i + 2] <= barMax
        }
        func darkRow(_ y: Int) -> Bool { (0..<w).allSatisfy { dark($0, y) } }
        var top = 0
        while top < h, darkRow(top) { top += 1 }
        var rect = CGRect(x: 0, y: 0, width: w, height: h)
        if top < h {
            var bottom = 0
            while bottom < h - top, darkRow(h - 1 - bottom) { bottom += 1 }
            let y0 = top, y1 = h - bottom
            func darkCol(_ x: Int) -> Bool { (y0..<y1).allSatisfy { dark(x, $0) } }
            var left = 0
            while left < w, darkCol(left) { left += 1 }
            var right = 0
            while right < w - left, darkCol(w - 1 - right) { right += 1 }
            let inset = { (bar: Int) in bar > 0 ? bar + 2 : 0 }
            let (t, b, l, r) = (inset(top), inset(bottom), inset(left), inset(right))
            let nw = w - l - r, nh = h - t - b
            // if that eats half the picture it's just a dark cover: keep it whole
            if nw > 0, nh > 0, nw * 2 >= w, nh * 2 >= h {
                rect = CGRect(x: l, y: t, width: nw, height: nh)
            }
        }
        let side = min(rect.width, rect.height)
        let square = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side).integral
        guard let cropped = cg.cropping(to: square) else { return self }
        let out = min(size, side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: 0, width: out, height: out))
        }
    }

    /// Average colour of the image, darkened so white text stays readable on it.
    func backdropColor() -> UIColor? {
        guard let input = CIImage(image: self) else { return nil }
        let extent = CIVector(cgRect: input.extent)
        guard let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input, kCIInputExtentKey: extent]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        context.render(output, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        let scale: CGFloat = 0.55
        return UIColor(red: CGFloat(pixel[0]) / 255 * scale,
                       green: CGFloat(pixel[1]) / 255 * scale,
                       blue: CGFloat(pixel[2]) / 255 * scale,
                       alpha: 1)
    }
}
