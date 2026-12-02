import Foundation

struct RecordingSummary: Decodable, Identifiable, Hashable {
    let id: String
    let source: String
    let startedAt: Date
    let durationSeconds: Double
    let place: String?
    let cover: String?
    var title: String? = nil
}

struct RecordingRoute: Hashable {
    let id: String
    let startedAt: Date
    var focus: Double? = nil
}

struct RecordingDetail: Decodable {
    let id: String
    let frames: [Frame]
    let transcript: [SpokenLine]
    let hasVideo: Bool
    let framesPerMinute: Double?
    let hasMesh: Bool
    let place: PlaceTag?
    var title: String? = nil
    var overview: String? = nil
    var activities: [Activity]? = nil
}

struct Activity: Decodable, Identifiable, Hashable {
    let id: Int
    let start: Double
    let end: Double
    let title: String?
    let summary: String
    let highlight: String?
}

struct Frame: Decodable, Identifiable {
    let id: Int
    let at: Date
    let offsetSeconds: Double
    let image: String?
    let summary: String
    let objects: [SeenObject]
    let texts: [SeenText]
    let people: [PersonTag]
    let position: Position?
    let room: String?
}

struct SeenObject: Decodable, Hashable {
    let name: String
    let location: String
}

struct SeenText: Decodable, Hashable {
    let text: String
    let surface: String
}

struct Position: Decodable, Hashable {
    let x: Double
    let y: Double
    let z: Double
    let yaw: Double
}

struct WalkedPath: Decodable {
    let points: [[Double]]
}

extension [Frame] {
    func nearest(to offset: Double) -> Int? {
        indices.min { abs(self[$0].offsetSeconds - offset) < abs(self[$1].offsetSeconds - offset) }
    }
}
