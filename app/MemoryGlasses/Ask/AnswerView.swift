import SwiftUI

struct AnswerView: View {
    let answer: Answer
    var question = ""
    var latest = false
    var ask: (String) -> Void = { _ in }

    @Environment(Router.self) private var router
    @Environment(\.chatInSheet) private var inSheet

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !answer.found {
                Label("Not in your recordings", systemImage: "circle.dashed")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let featured = answer.featuredSource {
                SourceCard(fact: featured, open: openSource)
            }

            CitedText(text: answer.answer, sources: answer.sources, open: openSource)

            LayoutCard(layout: answer.layout ?? "text", sources: answer.sources)

            if !remainingSources.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(remainingSources) { SourceCard(fact: $0, small: true, open: openSource) }
                    }
                }
                .scrollClipDisabled()
            }

            if latest, let followUps = answer.followUps, !followUps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(followUps, id: \.self) { question in
                            Button(question) { ask(question) }
                                .buttonStyle(.outline)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private var remainingSources: [Fact] {
        answer.sources.filter { $0 != answer.featuredSource }.sorted { $0.at < $1.at }
    }

    private func openSource(_ fact: Fact) {
        router.open(fact, answer: answer, question: question, fromChat: !inSheet)
    }
}
