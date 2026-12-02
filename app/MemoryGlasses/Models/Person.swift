import Foundation

struct Person: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let faces: Int
    let firstSeen: Date
    let lastSeen: Date
    let face: String?

    var label: String { name ?? "Unnamed person" }
}

struct PersonTag: Codable, Hashable {
    let id: Int
    let name: String?
    let face: String?

    var label: String { name ?? "Unnamed person" }
}

struct NameUpdate: Encodable {
    let name: String?
}

struct MergeRequest: Encodable {
    let into: Int
}

struct PersonDetail: Decodable {
    let photos: [PersonPhoto]
    let recordings: [PersonRecording]
}

struct PersonPhoto: Decodable, Identifiable {
    let id: Int
    let at: Date
    let momentId: String
    let offsetSeconds: Double
    let image: String?

    var fact: Fact {
        Fact(id: -id, kind: "frame", at: at, momentId: momentId, offsetSeconds: offsetSeconds, text: "", image: image)
    }
}

struct PersonRecording: Decodable, Identifiable {
    let id: String
    let title: String?
    let startedAt: Date
    let durationSeconds: Double

    var fact: Fact {
        Fact(id: -abs(id.hashValue), kind: "recording", at: startedAt, momentId: id, offsetSeconds: 0, text: title ?? "", image: nil)
    }
}
