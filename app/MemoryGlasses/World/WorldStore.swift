import Foundation
import Observation

@MainActor
@Observable
final class WorldStore {
    private(set) var world: Loadable<World> = .loading
    private(set) var visited: [WorldPlace] = []
    private(set) var unplaced: [WorldRecording] = []

    func load() async {
        world = await world.reload { try await API.current.world() }

        guard let loaded = world.value else { return }

        visited = loaded.places.filter { $0.moments > 0 }
        unplaced = loaded.moments.filter { $0.place == nil }
    }
}
