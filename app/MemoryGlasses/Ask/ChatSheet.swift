import SwiftUI

struct ChatSheet: View {
    var context: FrameContext? = nil
    var question: String? = nil

    @Environment(ChatStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var chat: Loadable<UUID> = .loading

    var body: some View {
        NavigationStack {
            LoadView(chat, retry: begin) { chat in
                ChatView(id: chat, newChat: { Task { await begin() } })
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(\.chatInSheet, true)
        .onChange(of: router.focusChangeCount) { dismiss() }
        .task { if chat.value == nil { await begin() } }
    }

    private func begin() async {
        chat = await chat.reload { try await store.start(about: context) }

        if let question, let started = chat.value {
            Task { await store.ask(question, in: started) }
        }
    }
}
