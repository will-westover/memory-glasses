import Foundation

struct UploadStatus: Decodable, Identifiable {
    let id: UUID
    let receivedAt: Date
    let status: String
    let step: String?
    let error: String?
    let progress: Double?

    var processing: Bool { status != "ready" && status != "failed" }
}

struct UploadID: Decodable {
    let id: UUID
}

struct ReprocessEstimate: Decodable {
    let newFrames: Int
    let usd: Double?
}

struct FrameRate: Encodable {
    let framesPerMinute: Double
}
