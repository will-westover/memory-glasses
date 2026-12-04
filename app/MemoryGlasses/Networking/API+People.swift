import Foundation

extension API {
    func people(from offset: Int = 0) async throws -> [Person] {
        try await get("/people", query: offset > 0 ? ["offset": "\(offset)"] : [:])
    }

    func person(_ id: Int) async throws -> Person {
        try await get("/people/\(id)")
    }

    func personDetail(_ id: Int) async throws -> PersonDetail {
        try await get("/people/\(id)")
    }

    func name(person id: Int, _ name: String?) async throws {
        try await put("/people/\(id)", body: NameUpdate(name: name))
    }

    func merge(person id: Int, into other: Int) async throws {
        try await post("/people/\(id)/merge", body: MergeRequest(into: other))
    }

    func forget(person id: Int) async throws {
        try await delete("/people/\(id)")
    }

    func nameSpeaker(of lines: [Int], as person: Int?) async throws {
        try await post("/transcript/speaker", body: SpeakerChoice(lineIds: lines, personId: person))
    }
}
