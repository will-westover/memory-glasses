import Foundation

func settled(_ text: String, after delay: Duration = .milliseconds(300)) async -> Bool {
    if !text.isEmpty {
        try? await Task.sleep(for: delay)
    }

    return !Task.isCancelled
}
