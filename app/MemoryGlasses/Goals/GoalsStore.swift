import Foundation
import Observation

@MainActor
@Observable
final class GoalsStore {
    private(set) var goals: Loadable<[Goal]> = .loading

    var checking: Bool { goals.value?.contains(where: \.checking) ?? false }

    func goal(_ id: Int) -> Goal? {
        goals.value?.first { $0.id == id }
    }

    func load() async {
        goals = await goals.reload { try await API.current.goals() }
    }

    func watchWhileChecking() async {
        while checking && !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4))
            await load()
        }
    }

    func add(_ text: String) async throws {
        let goal = try await API.current.addGoal(text)
        goals.update { $0.insert(goal, at: 0) }
    }

    func change(_ goal: Goal, to text: String) async throws {
        let changed = try await API.current.changeGoal(goal.id, to: text)
        goals.update { goals in
            if let index = goals.firstIndex(where: { $0.id == goal.id }) { goals[index] = changed }
        }
    }

    func turn(_ goal: Goal, on: Bool) async throws {
        let turned = try await API.current.turnGoal(goal.id, on: on)
        goals.update { goals in
            if let index = goals.firstIndex(where: { $0.id == goal.id }) { goals[index] = turned }
        }
    }

    func delete(_ goal: Goal) async throws {
        try await API.current.deleteGoal(goal.id)
        goals.update { $0.removeAll { $0.id == goal.id } }
    }
}
