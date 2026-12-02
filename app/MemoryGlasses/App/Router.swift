import SwiftUI

enum AppTab: Hashable {
    case ask, memories, world, glasses
}

struct SourceTrail: Equatable {
    let sources: [Fact]
    let words: [Int: Set<String>]
    let fromSearch: Bool
    var index: Int

    var current: Fact { sources[index] }
}

@Observable
final class Router {
    var tab: AppTab = .ask
    var trail: SourceTrail?
    var memoriesPath = NavigationPath()
    var focusChangeCount = 0

    var focus: Fact? { trail?.current }

    var focusWords: Set<String> {
        guard let trail else { return [] }

        return trail.words[trail.index] ?? []
    }

    func open(_ fact: Fact, answer: Answer? = nil, question: String = "") {
        let sources = answer?.sources ?? [fact]
        let index = sources.firstIndex(of: fact) ?? 0
        let words = Dictionary(uniqueKeysWithValues: sources.indices.map { position in
            (position, KeywordMatch.sharedKeywords(source: sources[position].text,
                                        context: KeywordMatch.sentencesCiting(position + 1, in: answer?.answer ?? "") + " " + question))
        })

        show(SourceTrail(sources: sources, words: words, fromSearch: false, index: index))
    }

    func openSearch(_ results: [Fact], at index: Int, query: String) {
        let words = Dictionary(uniqueKeysWithValues: results.indices.map { position in
            (position, KeywordMatch.sharedKeywords(source: results[position].text, context: query))
        })

        show(SourceTrail(sources: results, words: words, fromSearch: true, index: index))
    }

    func stepSource(by change: Int) {
        guard var trail, trail.sources.indices.contains(trail.index + change) else { return }

        trail.index += change
        show(trail)
    }

    func backToChat() {
        trail = nil
        memoriesPath = NavigationPath()
        tab = .ask
    }

    func clearTrail() {
        trail = nil
    }

    func citedSources(in recordingId: String) -> [(number: Int, fact: Fact)] {
        guard let trail else { return [] }

        return trail.sources.enumerated().filter { $0.element.momentId == recordingId }.map { ($0.offset + 1, $0.element) }
    }

    private func show(_ next: SourceTrail) {
        let previous = trail?.current.momentId

        trail = next
        focusChangeCount += 1
        tab = .memories

        if previous != next.current.momentId || memoriesPath.isEmpty {
            memoriesPath = NavigationPath([next.current.route])
        }
    }
}

private struct OpenSourceKey: EnvironmentKey {
    static let defaultValue: (Fact) -> Void = { _ in }
}

extension EnvironmentValues {
    var openSource: (Fact) -> Void {
        get { self[OpenSourceKey.self] }
        set { self[OpenSourceKey.self] = newValue }
    }
}
