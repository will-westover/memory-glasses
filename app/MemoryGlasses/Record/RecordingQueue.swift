import Foundation

struct WaitingRecording: Codable {
    let video: String
    let extras: [String: String]
    let framesPerMinute: Double
    let placeId: Int?
    var links: DirectUploadLinks?
    var linksAt: Date?
}

actor RecordingQueue {
    static let shared = RecordingQueue()
    static let linkSeconds = 50.0 * 60

    private let folder: URL
    private var running: [String: Task<Void, Error>] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func keep(video: URL, extras: [(field: String, url: URL)], framesPerMinute: Double, placeId: Int?) throws -> String {
        let name = UUID().uuidString
        let kept = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)

        try FileManager.default.moveItem(at: video, to: kept.appendingPathComponent(video.lastPathComponent))

        var files: [String: String] = [:]

        for (field, url) in extras {
            if (try? FileManager.default.moveItem(at: url, to: kept.appendingPathComponent(url.lastPathComponent))) != nil {
                files[field] = url.lastPathComponent
            }
        }

        let waiting = WaitingRecording(video: video.lastPathComponent, extras: files, framesPerMinute: framesPerMinute, placeId: placeId)
        try save(waiting, in: kept)

        return name
    }

    func send(_ name: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if let task = running[name] {
            return try await task.value
        }

        let task = Task { try await upload(name, progress: progress) }
        running[name] = task
        defer { running[name] = nil }

        try await task.value
    }

    func sendWaiting() async {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []

        for name in names.sorted() {
            try? await send(name)
        }
    }

    private func upload(_ name: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        let kept = folder.appendingPathComponent(name, isDirectory: true)
        let manifest = kept.appendingPathComponent("recording.json")

        guard let data = try? Data(contentsOf: manifest),
              var waiting = try? JSONDecoder().decode(WaitingRecording.self, from: data) else { return }

        let api = API.current
        let video = kept.appendingPathComponent(waiting.video)
        let extras = waiting.extras.map { (field: $0.key, url: kept.appendingPathComponent($0.value)) }

        if let links = waiting.links, let at = waiting.linksAt, Date.now.timeIntervalSince(at) < Self.linkSeconds {
            if await alreadyArrived(links.id, api: api) {
                try? FileManager.default.removeItem(at: kept)
                return
            }
        } else {
            waiting.links = try await api.startUpload(video: video, framesPerMinute: waiting.framesPerMinute,
                                                      placeId: waiting.placeId, extras: extras.map(\.field))
            waiting.linksAt = .now
            try save(waiting, in: kept)
        }

        guard let links = waiting.links else { return }

        try await api.uploadDirectly(links, video: video, extras: extras, progress: progress)
        try? FileManager.default.removeItem(at: kept)
    }

    private func alreadyArrived(_ id: UUID, api: API) async -> Bool {
        let uploads: [UploadStatus]? = try? await api.get("/uploads")

        return uploads?.contains { $0.id == id && $0.status != "uploading" } ?? false
    }

    private func save(_ waiting: WaitingRecording, in kept: URL) throws {
        try JSONEncoder().encode(waiting).write(to: kept.appendingPathComponent("recording.json"), options: .atomic)
    }
}
