import SwiftUI

struct ChatSheet: View {
    var context: FrameContext? = nil
    var question: String? = nil

    @Environment(ChatStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var chat: UUID?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Group {
                if let chat {
                    ChatView(id: chat, newChat: { Task { await begin() } })
                } else if let problem {
                    ServerProblem(message: problem, retry: begin)
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(\.chatInSheet, true)
        .onChange(of: router.focusChangeCount) { dismiss() }
        .task { if chat == nil { await begin() } }
    }

    private func begin() async {
        guard let started = await store.start(about: context) else {
            problem = store.problem ?? "Couldn't start a chat."
            return
        }

        chat = started
        problem = nil

        if let question {
            Task { await store.ask(question, in: started) }
        }
    }
}
