import SwiftUI

struct GoalView: View {
    let id: Int

    @Environment(GoalsStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var detail: Loadable<GoalDetail> = .loading
    @State private var editing = false
    @State private var confirmingDelete = false
    @State private var problem: String?

    var body: some View {
        List {
            if let goal = store.goal(id) {
                Section {
                    Text(goal.text)
                        .font(.title3.weight(.semibold))
                        .listRowSeparator(.hidden)
                }
            }

            LoadView(detail, retry: load) {
                PlaceholderRows()
            } content: { detail in
                if store.goal(id)?.checking == true {
                    Text("Checking…")
                        .foregroundStyle(.secondary)
                } else if detail.found.isEmpty {
                    Text("Not yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(detail.found.enumerated()), id: \.element.id) { index, moment in
                        Button {
                            router.openSearch(detail.found.map(\.fact), at: index, query: "")
                        } label: {
                            GoalMomentRow(moment: moment)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Edit", systemImage: "pencil") { editing = true }

                if let goal = store.goal(id) {
                    Button(goal.on ? "Turn off" : "Turn on", systemImage: goal.on ? "pause.circle" : "play.circle") {
                        Task { await turn(goal, on: !goal.on) }
                    }
                }

                Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
            }
        }
        .sheet(isPresented: $editing) {
            if let goal = store.goal(id) {
                GoalEditor(title: "Edit goal", text: goal.text) { try await store.change(goal, to: $0) }
            }
        }
        .confirmationDialog("Delete this goal?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        }
        .problemToast($problem)
        .refreshable { await load() }
        .task(id: store.goal(id)?.checkedAt) { await load() }
    }

    private func load() async {
        detail = await detail.reload { try await API.current.goal(id) }
    }

    private func turn(_ goal: Goal, on: Bool) async {
        do {
            try await store.turn(goal, on: on)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func delete() async {
        guard let goal = store.goal(id) else { return }

        do {
            try await store.delete(goal)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct GoalMomentRow: View {
    let moment: GoalMoment

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Thumbnail(path: moment.image, width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if let kept = moment.kept {
                        Image(systemName: kept ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(kept ? .green : .orange)
                            .accessibilityLabel(kept ? "Kept" : "Missed")
                    }

                    Text(moment.start.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)

                Text(moment.note)
                    .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}
