import Foundation

struct WaitingRecording: Codable {
    let video: String
    let extras: [String: String]
    let framesPerMinute: Double
    let placeId: Int?
    var links: DirectUploadLinks?
    var linksAt: Date?
    var refusal: String?
    var keptAt: Date?
}

struct RefusedRecording: Identifiable {
    let id: String
    let keptAt: Date?
    let reason: String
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

        let waiting = WaitingRecording(video: video.lastPathComponent, extras: files, framesPerMinute: framesPerMinute,
                                       placeId: placeId, keptAt: .now)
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
        for name in names() where manifest(name)?.refusal == nil {
            try? await send(name)
        }
    }

    func refused() -> [RefusedRecording] {
        names().compactMap { name in
            guard let waiting = manifest(name), let reason = waiting.refusal else { return nil }

            return RefusedRecording(id: name, keptAt: waiting.keptAt, reason: reason)
        }
    }

    func discard(_ name: String) throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent(name, isDirectory: true))
    }

    private func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func manifest(_ name: String) -> WaitingRecording? {
        let file = folder.appendingPathComponent(name, isDirectory: true).appendingPathComponent("recording.json")

        guard let data = try? Data(contentsOf: file) else { return nil }

        return try? JSONDecoder().decode(WaitingRecording.self, from: data)
    }

    private func upload(_ name: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            try await transfer(name, from: folder.appendingPathComponent(name, isDirectory: true), progress: progress)
        } catch let error as APIError where error.isRefusal {
            if var waiting = manifest(name) {
                waiting.refusal = error.localizedDescription
                try? save(waiting, in: folder.appendingPathComponent(name, isDirectory: true))
            }

            throw error
        }
    }

    private func transfer(_ name: String, from kept: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard var waiting = manifest(name), waiting.refusal == nil else { return }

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
        let uploads = try? await api.uploads()

        return uploads?.contains { $0.id == id && $0.status != "uploading" } ?? false
    }

    private func save(_ waiting: WaitingRecording, in kept: URL) throws {
        try JSONEncoder().encode(waiting).write(to: kept.appendingPathComponent("recording.json"), options: .atomic)
    }
}
