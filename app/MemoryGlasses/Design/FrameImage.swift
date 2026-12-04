import SwiftUI

struct FrameImage: View {
    let path: String?
    var small = false

    @State private var image: UIImage?
    @State private var failed = false

    private static let cache = NSCache<NSString, UIImage>()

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
            .task(id: path) { await load() }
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

    private func load() async {
        guard let path, let wanted else { return }

        if let cached = Self.cache.object(forKey: wanted as NSString) {
            image = cached
            return
        }

        failed = false

        if let kept = await ImageStore.read(wanted), let loaded = UIImage(data: kept) {
            Self.cache.setObject(loaded, forKey: wanted as NSString)
            image = loaded
            return
        }

        if !small, path.hasPrefix("/images/"), image == nil {
            let preview = Self.smallKey(path)
            var quick = Self.cache.object(forKey: preview as NSString)

            if quick == nil, let data = await Self.fetch(preview, of: path) {
                quick = UIImage(data: data)
            }

            if let quick, image == nil { image = quick }
        }

        let fetched = await Self.fetch(wanted, of: path)
        let data = fetched != nil || wanted == path ? fetched : await Self.fetch(path, of: path)

        guard let data, let loaded = UIImage(data: data) else {
            if !Task.isCancelled { failed = true }
            return
        }

        Self.cache.setObject(loaded, forKey: wanted as NSString)
        await ImageStore.write(data, for: wanted)
        withAnimation(.easeOut(duration: 0.2)) { image = loaded }
    }
}
