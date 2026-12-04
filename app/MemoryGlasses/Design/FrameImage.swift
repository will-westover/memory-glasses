import SwiftUI

struct FrameImage: View {
    let path: String?
    var small = false

    @Environment(\.displayScale) private var displayScale

    @State private var image: UIImage?
    @State private var failed = false
    @State private var size: CGSize = .zero

    private static let cache: NSCache<NSString, DecodedImage> = {
        let cache = NSCache<NSString, DecodedImage>()
        cache.totalCostLimit = 64 << 20

        return cache
    }()

    var body: some View {
        Rectangle()
            .fill(Color(.tertiarySystemFill))
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("Photo didn't load")
                } else if path != nil {
                    Shimmer()
                }
            }
            .clipped()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .task(id: Wanted(path: path, size: size)) { await load() }
    }

    private struct Wanted: Equatable {
        let path: String?
        let size: CGSize
    }

    private var wanted: String? {
        guard let path else { return nil }

        return small && path.hasPrefix("/images/") ? Self.smallKey(path) : path
    }

    private static func smallKey(_ path: String) -> String {
        path + "?size=small"
    }

    private static func fetch(_ key: String, of path: String) async -> Data? {
        let query = key == path ? [:] : ["size": "small"]

        return try? await API.current.download(path, query: query)
    }

    private func decode(_ data: Data) async -> DecodedImage? {
        let size = size
        let scale = displayScale

        return await Task.detached(priority: .userInitiated) { ImageDecoder.decode(data, toFill: size, scale: scale) }.value
    }

    private func remember(_ decoded: DecodedImage, as key: String) {
        Self.cache.setObject(decoded, forKey: key as NSString, cost: decoded.cost)
    }

    private func load() async {
        guard let path, let wanted, size.width > 0, size.height > 0 else { return }

        if let cached = Self.cache.object(forKey: wanted as NSString), cached.covers(size) {
            image = cached.image
            return
        }

        failed = false

        if let kept = await ImageStore.shared.read(wanted), let decoded = await decode(kept) {
            remember(decoded, as: wanted)
            image = decoded.image
            return
        }

        if !small, path.hasPrefix("/images/"), image == nil {
            let preview = Self.smallKey(path)
            var quick = Self.cache.object(forKey: preview as NSString)?.image

            if quick == nil, let data = await Self.fetch(preview, of: path) {
                quick = await decode(data)?.image
            }

            if let quick, image == nil { image = quick }
        }

        let fetched = await Self.fetch(wanted, of: path)
        let data = fetched != nil || wanted == path ? fetched : await Self.fetch(path, of: path)

        guard let data, let decoded = await decode(data) else {
            if !Task.isCancelled { failed = true }
            return
        }

        remember(decoded, as: wanted)
        await ImageStore.shared.write(data, for: wanted)
        withAnimation(.easeOut(duration: 0.2)) { image = decoded.image }
    }
}
