import CoreLocation

extension API {
    func world() async throws -> World {
        try await get("/world")
    }

    func placeScene(_ id: Int) async throws -> PlaceScene {
        try await get("/places/\(id)/scene")
    }

    func places(near location: CLLocation?) async throws -> [Place] {
        let query = location.map { ["lat": "\($0.coordinate.latitude)", "lon": "\($0.coordinate.longitude)"] }

        return try await get("/places", query: query ?? [:])
    }

    func placeMap(_ id: Int) async throws -> Data {
        try await download("/places/\(id)/map")
    }
}
