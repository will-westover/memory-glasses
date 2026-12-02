import Foundation

struct Fact: Codable, Identifiable, Hashable {
    let id: Int
    let kind: String
    let at: Date
    let momentId: String
    let offsetSeconds: Double
    let text: String
    let image: String?
    var endSeconds: Double? = nil
    var audioUrl: String? = nil
    var speaker: String? = nil
    var people: [PersonTag]? = nil
    var place: SourcePlace? = nil
}

extension Fact {
    var route: RecordingRoute {
        RecordingRoute(id: momentId, startedAt: at.addingTimeInterval(-offsetSeconds), focus: offsetSeconds)
    }

    var isSpeech: Bool { kind == "speech" || kind == "said" }
}

struct SourcePlace: Codable, Hashable {
    let id: Int
    let name: String?
    let lat: Double?
    let lon: Double?

    var label: String { name ?? "Unnamed place" }
}

struct Answer: Codable {
    let answer: String
    let found: Bool
    let sources: [Fact]
    let seconds: Double
    let usd: Double
    var highlight: Int? = nil
    var layout: String? = nil
    var followUps: [String]? = nil

    var featuredSource: Fact? {
        guard let highlight, sources.indices.contains(highlight) else { return sources.first { $0.image != nil } }

        return sources[highlight]
    }
}

struct SearchHits: Decodable {
    let results: [Fact]
}
