import SwiftUI

struct ProblemToast: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, Theme.gutter)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { self.message = nil }
                        .task(id: message) {
                            try? await Task.sleep(for: .seconds(4))
                            self.message = nil
                        }
                }
            }
            .animation(.snappy, value: message)
    }
}

extension View {
    func problemToast(_ message: Binding<String?>) -> some View {
        modifier(ProblemToast(message: message))
    }
}

extension Binding where Value == String? {
    @MainActor
    func attempt(_ action: () async throws -> Void) async {
        do {
            try await action()
        } catch {
            if !error.isCancellation { wrappedValue = error.localizedDescription }
        }
    }
}
