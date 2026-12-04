import SwiftUI

struct LoadView<Value, Content: View, Placeholder: View>: View {
    let state: Loadable<Value>
    let retry: () async -> Void
    let placeholder: Placeholder
    let content: (Value) -> Content

    init(_ state: Loadable<Value>, retry: @escaping () async -> Void, @ViewBuilder placeholder: () -> Placeholder,
         @ViewBuilder content: @escaping (Value) -> Content) {
        self.state = state
        self.retry = retry
        self.placeholder = placeholder()
        self.content = content
    }

    var body: some View {
        switch state {
        case .loading:
            placeholder
        case .loaded(let value):
            content(value)
        case .failed(let message):
            ServerProblem(message: message, retry: retry)
        }
    }
}

extension LoadView where Placeholder == ProgressView<EmptyView, EmptyView> {
    init(_ state: Loadable<Value>, retry: @escaping () async -> Void, @ViewBuilder content: @escaping (Value) -> Content) {
        self.init(state, retry: retry, placeholder: { ProgressView() }, content: content)
    }
}
