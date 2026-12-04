import SwiftUI

struct PeopleView: View {
    @Environment(PeopleStore.self) private var store

    var body: some View {
        LoadView(store.people, retry: store.load) { people in
            if people.isEmpty {
                ContentUnavailableView("No people yet", systemImage: "person.crop.circle",
                                       description: Text("People you see appear here."))
            } else {
                List(people) { person in
                    NavigationLink {
                        PersonView(person: person)
                    } label: {
                        PersonRow(person: person)
                    }
                    .task { if person.id == people.last?.id { await store.loadMore() } }
                }
                .listStyle(.plain)
                .refreshable { await store.load() }
            }
        }
        .navigationTitle("People")
        .task { await store.load() }
    }
}
