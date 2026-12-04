import Foundation
import Observation

@MainActor
@Observable
final class WorldStore {
    static let page = 50

    private(set) var world: Loadable<World> = .loading
    private(set) var visited: [WorldPlace] = []
    private(set) var pinned: [WorldRecording] = []
    private(set) var unplaced: [WorldRecording] = []
    private(set) var more = false
    private var loadingMore = false

    var isEmpty: Bool { visited.isEmpty && unplaced.isEmpty }

    func load() async {
        world = await world.reload { try await API.current.world(limit: Self.page) }

        guard let loaded = world.value else { return }

        visited = loaded.places.filter { $0.moments > 0 }
        pinned = loaded.moments
        unplaced = loaded.moments
        more = loaded.moments.count == Self.page
    }

    func loadMore() async {
        guard more, !loadingMore, let oldest = unplaced.last?.startedAt else { return }

        loadingMore = true
        defer { loadingMore = false }

        guard let next = try? await API.current.world(before: oldest, limit: Self.page) else { return }

        let known = Set(unplaced.map(\.id))
        unplaced += next.moments.filter { !known.contains($0.id) }
        more = next.moments.count == Self.page
    }
}
