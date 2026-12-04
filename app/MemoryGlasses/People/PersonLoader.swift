import SwiftUI

struct PersonLoader: View {
    let id: Int

    @State private var person: Loadable<Person> = .loading

    var body: some View {
        LoadView(person, retry: load) { PersonView(person: $0, others: []) }
            .task { if person.value == nil { await load() } }
    }

    private func load() async {
        person = await person.reload { try await API.current.person(id) }
    }
}
