import Foundation

extension API {
    func chats(matching text: String, before: Date? = nil) async throws -> [ChatSummary] {
        var query: [String: String] = [:]
        query["q"] = text.isEmpty ? nil : text
        query["before"] = before.map(API.timestamp)

        return try await get("/conversations", query: query)
    }

    func chat(_ id: UUID) async throws -> ChatDetail {
        try await get("/conversations/\(id)")
    }

    func startChat() async throws -> ChatDetail {
        try await post("/conversations")
    }

    func deleteChat(_ id: UUID) async throws {
        try await delete("/conversations/\(id)")
    }

    func askStream(_ question: ChatQuestion, in id: UUID) async throws -> ServerEvents {
        try await events("/conversations/\(id)/ask/stream", body: question)
    }

    func suggestions() async throws -> Suggestions {
        try await get("/suggestions")
    }
}
