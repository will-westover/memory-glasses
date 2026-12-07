import Foundation

extension API {
    func goals() async throws -> [Goal] {
        try await get("/goals")
    }

    func goal(_ id: Int) async throws -> GoalDetail {
        try await get("/goals/\(id)")
    }

    func addGoal(_ text: String) async throws -> Goal {
        try await post("/goals", body: GoalText(text: text))
    }

    func changeGoal(_ id: Int, to text: String) async throws -> Goal {
        try await put("/goals/\(id)", body: GoalText(text: text))
    }

    func turnGoal(_ id: Int, on: Bool) async throws -> Goal {
        try await put("/goals/\(id)/on", body: GoalSwitch(on: on))
    }

    func deleteGoal(_ id: Int) async throws {
        try await delete("/goals/\(id)")
    }
}
