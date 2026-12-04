import Foundation
import Observation

@MainActor
@Observable
final class PeopleStore {
    private(set) var people: Loadable<[Person]> = .loading
    private var more = false

    var known: [Person] { people.value ?? [] }

    func others(than person: Person) -> [Person] {
        known.filter { $0.id != person.id }
    }

    func appear() async {
        if people.value == nil { await load() }
    }

    func load() async {
        people = await people.reload { try await API.current.people() }
        more = !known.isEmpty
    }

    func loadMore() async {
        guard more, let next = try? await API.current.people(from: known.count) else { return }

        let ids = Set(known.map(\.id))
        let fresh = next.filter { !ids.contains($0.id) }
        people.update { $0 += fresh }
        more = !fresh.isEmpty
    }
}
