import Foundation

enum ImageStore {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        return folder
    }()

    static func file(for path: String) -> URL {
        folder.appendingPathComponent(path.map { $0.isLetter || $0.isNumber || $0 == "." ? String($0) : "_" }.joined())
    }

    static func read(_ path: String) async -> Data? {
        await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file(for: path)) }.value
    }

    static func write(_ data: Data, for path: String) async {
        await Task.detached(priority: .utility) { try? data.write(to: file(for: path), options: .atomic) }.value
    }
}
