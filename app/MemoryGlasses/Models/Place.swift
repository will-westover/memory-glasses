import Foundation

struct Place: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let hasMap: Bool

    var label: String { name ?? "Unnamed place" }
}

struct PlaceTag: Decodable, Hashable {
    let id: Int
    let name: String?
}

struct World: Decodable {
    let places: [WorldPlace]
    let moments: [WorldRecording]
}

struct WorldPlace: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let lat: Double
    let lon: Double
    let moments: Int
    let hasMap: Bool
    let rooms: [String]

    var label: String { name ?? "Unnamed place" }
}

struct WorldRecording: Decodable, Identifiable, Hashable {
    let id: String
    let source: String
    let startedAt: Date
    let lat: Double
    let lon: Double
    let place: PlaceTag?
    let cover: String?
}

struct PlaceScene: Decodable {
    let meshMoment: String?
    let moments: [SceneRecording]
}

struct SceneRecording: Decodable, Identifiable {
    let id: String
    let path: [[Double]]
    let frames: [Frame]
}
