import SwiftUI

struct PersonChat: View {
    let question: String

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
        .environment(\.openSource) { [router] in router.open($0) }
        .onChange(of: router.focusChangeCount) { dismiss() }
        .task { if chat == nil { await begin() } }
    }

    private func begin() async {
        guard let started = await store.start() else {
            problem = store.problem ?? "Couldn't start a chat."
            return
        }

        chat = started
        problem = nil
        Task { await store.ask(question, in: started) }
    }
}

struct FrameChat: View {
    let context: FrameContext

    @Environment(ChatStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var path = NavigationPath()
    @State private var chat: UUID?
    @State private var problem: String?

    var body: some View {
        NavigationStack(path: $path) {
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
        .environment(\.openSource) { [router] in router.open($0) }
        .onChange(of: router.focusChangeCount) { dismiss() }
        .task { if chat == nil { await begin() } }
    }

    private func begin() async {
        if let started = await store.start(about: context) {
            chat = started
            problem = nil
        } else {
            problem = store.problem ?? "Couldn't start a chat."
        }
    }
}
