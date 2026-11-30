import SwiftUI

struct PeopleView: View {
    @State private var people: [Person] = []
    @State private var problem: String?
    @State private var loaded = false
    @State private var more = false

    var body: some View {
        Group {
            if let problem {
                ServerProblem(message: problem, retry: load)
            } else if !loaded {
                ProgressView()
            } else if people.isEmpty {
                ContentUnavailableView("No faces yet", systemImage: "person.crop.circle",
                                       description: Text("Run the faces step on a recording."))
            } else {
                List(people) { person in
                    NavigationLink {
                        PersonView(person: person, others: people.filter { $0.id != person.id })
                    } label: {
                        PersonRow(person: person)
                    }
                    .task { if person.id == people.last?.id { await loadMore() } }
                }
                .listStyle(.plain)
                .refreshable { await load() }
            }
        }
        .navigationTitle("People")
        .task { await load() }
    }

    private func load() async {
        do {
            people = try await API.current.get("/people")
            more = !people.isEmpty
            problem = nil
        } catch {
            problem = error.localizedDescription
        }

        loaded = true
    }

    private func loadMore() async {
        guard more, let next: [Person] = try? await API.current.get("/people?offset=\(people.count)") else { return }

        let fresh = next.filter { found in !people.contains { $0.id == found.id } }
        people += fresh
        more = !fresh.isEmpty
    }
}
