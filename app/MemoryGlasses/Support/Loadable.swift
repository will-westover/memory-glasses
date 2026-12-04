import Foundation

enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? {
        guard case .loaded(let value) = self else { return nil }

        return value
    }

    func reload(_ fetch: () async throws -> Value) async -> Loadable {
        do {
            return .loaded(try await fetch())
        } catch {
            guard !error.isCancellation, value == nil else { return self }

            return .failed(error.localizedDescription)
        }
    }

    mutating func update(_ change: (inout Value) -> Void) {
        guard case .loaded(var value) = self else { return }

        change(&value)
        self = .loaded(value)
    }
}
