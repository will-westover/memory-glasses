import Foundation

extension API {
    func recordings(before: Date? = nil) async throws -> [RecordingSummary] {
        try await get("/moments", query: before.map { ["before": API.timestamp($0)] } ?? [:])
    }

    func recording(_ id: String) async throws -> RecordingDetail {
        try await get("/moments/\(id)")
    }

    func walkedPath(_ id: String) async throws -> WalkedPath {
        try await get("/moments/\(id)/path")
    }

    func videoURL(_ id: String) async throws -> URL {
        let link: VideoLink = try await get("/moments/\(id)/video/link")

        guard let url = URL(string: link.url) else { throw APIError.badAddress }

        return url
    }

    func audio(recording: String, from start: Double, to end: Double) async throws -> Data {
        try await download("/moments/\(recording)/audio", query: ["start": "\(start)", "end": "\(end)"])
    }

    func mesh(_ id: String) async throws -> Data {
        try await download("/moments/\(id)/mesh")
    }

    func search(_ text: String, limit: Int = 40) async throws -> SearchHits {
        try await get("/search", query: ["q": text, "limit": "\(limit)"])
    }

    func reprocessEstimate(_ id: String, framesPerMinute: Double) async throws -> ReprocessEstimate {
        try await get("/moments/\(id)/reprocess-estimate", query: ["frames_per_minute": "\(Int(framesPerMinute))"])
    }

    func reprocess(_ id: String, framesPerMinute: Double) async throws -> UploadID {
        try await post("/moments/\(id)/reprocess", body: FrameRate(framesPerMinute: framesPerMinute))
    }
}

struct VideoLink: Decodable {
    let url: String
}
