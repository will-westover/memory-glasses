import Foundation

extension API {
    func settings() async throws -> GlassesSettings {
        try await get("/settings")
    }

    func save(_ settings: GlassesSettings) async throws -> GlassesSettings {
        try await put("/settings", body: settings)
    }

    func glassesStatus() async throws -> GlassesStatus {
        try await get("/glasses/status")
    }

    func latestFirmware() async throws -> FirmwareRelease {
        try await get("/glasses/firmware")
    }

    func look(at photo: String) async throws -> [String] {
        let reply: LookReply = try await post("/glasses/look", body: PhotoToLook(photo: photo))

        return reply.nudge
    }

    func endGlassesRecording(_ id: String) async throws {
        try await post("/glasses/recordings/\(id)/end")
    }

    func sendLocations(_ trail: Trail) async throws {
        try await post("/locations", body: trail)
    }

    func stats() async throws -> Stats {
        try await get("/stats")
    }
}

struct PhotoToLook: Encodable {
    let photo: String
}

struct LookReply: Decodable {
    let nudge: [String]
}
