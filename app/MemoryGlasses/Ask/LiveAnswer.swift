import SwiftUI

struct LiveAnswer: View {
    let steps: [LiveStep]
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if steps.isEmpty && text.isEmpty {
                Thinking()
            }

            ForEach(steps) { step in
                StepLine(step: step, current: step.id == steps.last?.id && text.isEmpty)
            }

            if !text.isEmpty {
                CitedText(text: text, sources: [])
            }
        }
    }
}

struct StepLine: View {
    let step: LiveStep
    let current: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .symbolEffect(.pulse, isActive: current)
                    .frame(width: 18)

                Text(step.text)
                    .lineLimit(2)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            if !step.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(step.images, id: \.self) { image in
                            FrameImage(path: image, small: true)
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(.leading, 26)
                }
                .scrollClipDisabled()
                .transition(.opacity)
            }
        }
    }

    private var symbol: String {
        switch step.kind {
        case "search": "magnifyingglass"
        case "timeline": "clock"
        case "nearby": "scope"
        case "answer": "text.bubble"
        case "when": "calendar"
        case "thing", "entity": "cube"
        default: "sparkle"
        }
    }
}

struct Thinking: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle")
                .symbolEffect(.pulse)

            Text("Searching your memories")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}
