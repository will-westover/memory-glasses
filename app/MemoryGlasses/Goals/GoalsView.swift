import SwiftUI

struct GoalsView: View {
    @State private var store = GoalsStore()
    @State private var adding = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            LoadView(store.goals, retry: store.load) { goals in
                if goals.isEmpty {
                    ContentUnavailableView {
                        Label("No goals yet", systemImage: "target")
                    } description: {
                        Text("Write something you want to do or change. You'll see each time it came up.")
                    } actions: {
                        Button("Add a goal") { adding = true }
                            .buttonStyle(.outline)
                    }
                } else {
                    List {
                        ForEach(goals) { goal in
                            NavigationLink { GoalView(id: goal.id) } label: { GoalRow(goal: goal) }
                        }
                        .onDelete { offsets in
                            for goal in offsets.map({ goals[$0] }) { Task { await delete(goal) } }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await store.load() }
                }
            }
            .navigationTitle("Goals")
            .toolbar {
                Button("Add goal", systemImage: "plus") { adding = true }
            }
            .sheet(isPresented: $adding) {
                GoalEditor(title: "New goal") { try await store.add($0) }
            }
            .problemToast($problem)
            .task { await store.load() }
            .task(id: store.checking) { await store.watchWhileChecking() }
        }
        .environment(store)
    }

    private func delete(_ goal: Goal) async {
        do {
            try await store.delete(goal)
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct GoalRow: View {
    let goal: Goal

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(goal.text)
                .font(.body.weight(.medium))
                .lineLimit(3)

            if goal.checking {
                Label("Checking your recordings", systemImage: "hourglass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var summary: String {
        guard goal.moments > 0 else { return "Hasn't come up yet" }

        let times = goal.moments == 1 ? "Came up once" : "Came up \(goal.moments) times"
        let last = goal.lastAt.map { " · last \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""

        return times + last
    }
}

struct GoalEditor: View {
    let title: String
    var text = ""
    let save: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var saving = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("When I'm in the kitchen, remind me to do the dishes", text: $draft, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focused)
                } footer: {
                    Text("Say it the way you'd tell a friend. It's checked against every recording.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await submit() } }
                        .disabled(trimmed.isEmpty || trimmed == text || saving)
                }
            }
            .problemToast($problem)
            .onAppear {
                draft = text
                focused = true
            }
        }
        .presentationDetents([.medium])
    }

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func submit() async {
        saving = true
        defer { saving = false }

        do {
            try await save(trimmed)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
