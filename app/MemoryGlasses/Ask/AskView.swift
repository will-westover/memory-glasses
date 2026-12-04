import SwiftUI

struct AskView: View {
    @Environment(ChatStore.self) private var store

    @State private var path = NavigationPath()
    @State private var search = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack(path: $path) {
            let groups = store.groups()

            chatList(groups)
                .searchable(text: $search, prompt: "Search chats")
                .problemToast($problem)
                .navigationTitle("Ask")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: newChat) { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("New chat")
                    }
                }
                .navigationDestination(for: UUID.self) { id in
                    ChatView(id: id, newChat: newChat)
                }
                .task(id: search) {
                    guard await settled(search) else { return }

                    await store.search(search)
                }
        }
    }

    private func chatList(_ groups: [ChatGroup]) -> some View {
        LoadView(store.summaries, retry: store.refresh, placeholder: { PlaceholderRows(count: 8, image: false) }) { _ in
            if groups.isEmpty {
                emptyList
            } else {
                list(groups)
            }
        }
    }

    private func list(_ groups: [ChatGroup]) -> some View {
        List {
            ForEach(groups) { group in
                Section {
                    GroupHeader(group.title)

                    ForEach(group.chats) { chat in
                        NavigationLink(value: chat.id) { ChatRow(chat: chat) }
                            .task { if chat.id == groups.last?.chats.last?.id { await store.loadMore() } }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { group.chats[$0].id }
                        Task { await $problem.attempt { try await store.delete(ids) } }
                    }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await store.refresh() }
    }

    @ViewBuilder
    private var emptyList: some View {
        if search.isEmpty {
            ContentUnavailableView {
                Label("No chats yet", systemImage: "bubble.left.and.text.bubble.right")
            } description: {
                Text("Ask about anything you saw or heard.")
            } actions: {
                Button("New chat", action: newChat)
                    .buttonStyle(FilledButton())
            }
        } else {
            ContentUnavailableView.search(text: search)
        }
    }

    private func newChat() {
        Task {
            await $problem.attempt {
                path = NavigationPath([try await store.start()])
            }
        }
    }
}

struct ChatRow: View {
    let chat: ChatSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(chat.label)
                .font(.body.weight(.medium))
                .lineLimit(1)

            Text(chat.preview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}
