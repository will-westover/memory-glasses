import SwiftUI

struct PeopleChips: View {
    let people: [PersonTag]

    var body: some View {
        if !people.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(people, id: \.self) { person in
                        NavigationLink {
                            PersonLoader(id: person.id)
                        } label: {
                            HStack(spacing: 8) {
                                FaceImage(path: person.face, size: 28)

                                Text(person.name ?? "Unnamed person")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(person.name == nil ? .secondary : .primary)
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 12)
                            .padding(.vertical, 4)
                            .background(Color(.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

struct PersonLoader: View {
    let id: Int

    @State private var person: Person?
    @State private var problem: String?

    var body: some View {
        Group {
            if let person {
                PersonView(person: person, others: [])
            } else if let problem {
                ServerProblem(message: problem, retry: load)
            } else {
                ProgressView()
            }
        }
        .task { if person == nil { await load() } }
    }

    private func load() async {
        do {
            person = try await API.current.get("/people/\(id)")
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
