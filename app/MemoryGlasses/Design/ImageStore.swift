import Foundation
import ImageIO
import UIKit

actor ImageStore {
    static let shared = ImageStore()
    static let budget = 200 << 20

    private let folder: URL
    private var used: Int?

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func read(_ key: String) -> Data? {
        let file = file(for: key)

        guard let data = try? Data(contentsOf: file) else { return nil }

        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)

        return data
    }

    func write(_ data: Data, for key: String) {
        try? data.write(to: file(for: key), options: .atomic)

        let total = (used ?? kept().reduce(0) { $0 + $1.size }) + data.count
        used = total

        if total > Self.budget { trim() }
    }

    private func trim() {
        let oldestFirst = kept().sorted { $0.touched < $1.touched }
        var total = oldestFirst.reduce(0) { $0 + $1.size }

        for entry in oldestFirst where total > Self.budget * 3 / 4 {
            try? FileManager.default.removeItem(at: entry.file)
            total -= entry.size
        }

        used = total
    }

    private func kept() -> [(file: URL, size: Int, touched: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []

        return files.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }

            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }

    private func file(for key: String) -> URL {
        folder.appendingPathComponent(key.map { $0.isLetter || $0.isNumber || $0 == "." ? String($0) : "_" }.joined())
    }
}

final class DecodedImage: Sendable {
    let image: UIImage
    let complete: Bool
    let cost: Int

    init(_ image: CGImage, scale: CGFloat, complete: Bool) {
        self.image = UIImage(cgImage: image, scale: scale, orientation: .up)
        self.complete = complete
        cost = image.bytesPerRow * image.height
    }

    func covers(_ size: CGSize) -> Bool {
        complete || (image.size.width >= size.width.rounded(.down) && image.size.height >= size.height.rounded(.down))
    }
}

enum ImageDecoder {
    static func decode(_ data: Data, toFill size: CGSize, scale: CGFloat) -> DecodedImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary

        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              pixelWidth > 0, pixelHeight > 0 else { return nil }

        let turned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let width = CGFloat(turned ? pixelHeight : pixelWidth)
        let height = CGFloat(turned ? pixelWidth : pixelHeight)
        let fill = max(size.width / width, size.height / height) * scale
        let longest = max(width, height)
        let wanted = min(longest, (longest * fill).rounded(.up))

        let thumbnail = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(wanted, 1),
        ] as CFDictionary

        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail) else { return nil }

        return DecodedImage(image, scale: scale, complete: wanted >= longest)
    }
}
