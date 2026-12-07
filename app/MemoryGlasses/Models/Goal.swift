import Foundation

struct Goal: Decodable, Identifiable, Hashable {
    let id: Int
    let text: String
    let on: Bool
    let checkedAt: Date?
    let kept: Int
    let missed: Int
    let moments: Int
    let lastAt: Date?

    var checking: Bool { checkedAt == nil }
}

struct GoalDetail: Decodable {
    let found: [GoalMoment]
}

struct GoalMoment: Decodable, Identifiable {
    let id: Int
    let recordingId: String
    let offsetSeconds: Double
    let start: Date
    let kept: Bool?
    let note: String
    let image: String?

    var fact: Fact {
        Fact(id: -id, kind: "frame", at: start, momentId: recordingId, offsetSeconds: offsetSeconds, text: note, image: image)
    }
}

struct GoalText: Encodable {
    let text: String
}

struct GoalSwitch: Encodable {
    let on: Bool
}
