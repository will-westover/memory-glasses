import Foundation

struct UploadStatus: Decodable, Identifiable {
    let id: UUID
    let receivedAt: Date
    let status: String
    let step: String?
    let momentId: String?
    let error: String?
}

struct UploadID: Decodable {
    let id: UUID
}

struct ReprocessEstimate: Decodable {
    let frames: Int
    let newFrames: Int
    let keptCaptions: Int
    let usd: Double?
}

struct FrameRate: Encodable {
    let framesPerMinute: Double
}
