import SwiftUI

struct AnswerView: View {
    let answer: Answer
    var question = ""
    var latest = false
    var ask: (String) -> Void = { _ in }

    @Environment(Router.self) private var router

    private var openSource: (Fact) -> Void {
        { [router, answer, question] fact in router.open(fact, answer: answer, question: question) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !answer.found {
                Label("Not in your recordings", systemImage: "circle.dashed")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let featured = answer.featuredSource {
                FeaturedSourceCard(fact: featured)
            }

            CitedText(text: answer.answer, sources: answer.sources, open: openSource)

            LayoutCard(layout: answer.layout ?? "text", sources: answer.sources)

            if !remainingSources.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(remainingSources) { SourceChip(fact: $0) }
                    }
                }
                .scrollClipDisabled()
            }

            if latest, let followUps = answer.followUps, !followUps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(followUps, id: \.self) { question in
                            Button { ask(question) } label: {
                                Text(question)
                                    .font(.subheadline)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .overlay(Capsule().stroke(Color(.separator)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
        .environment(\.openSource, openSource)
    }

    private var remainingSources: [Fact] {
        answer.sources.filter { $0 != answer.featuredSource }.sorted { $0.at < $1.at }
    }

}
