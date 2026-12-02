import SwiftUI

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
