import SwiftUI

struct FeaturedSourceCard: View {
    let fact: Fact

    @Environment(\.openSource) private var openSource

    var body: some View {
        Button { openSource(fact) } label: {
            ZStack(alignment: .bottomLeading) {
                if fact.image != nil {
                    FrameImage(path: fact.image)
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemBackground))
                        .overlay(alignment: .topLeading) {
                            Text(fact.isSpeech ? "“\(fact.text)”" : fact.text)
                                .font(.body)
                                .lineLimit(6)
                                .multilineTextAlignment(.leading)
                                .padding(16)
                        }
                }

                SourceStamp(fact: fact)
                    .padding(10)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fact.text)
    }
}

struct SourceChip: View {
    let fact: Fact

    @Environment(\.openSource) private var openSource

    var body: some View {
        Button { openSource(fact) } label: {
            ZStack(alignment: .bottomLeading) {
                if fact.image != nil {
                    FrameImage(path: fact.image, small: true)
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemBackground))
                        .overlay(alignment: .topLeading) {
                            Text(fact.isSpeech ? "“\(fact.text)”" : fact.text)
                                .font(.caption)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                                .padding(10)
                        }
                }

                SourceStamp(fact: fact)
                    .padding(6)
            }
            .frame(width: 128, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fact.text)
    }
}

struct SourceStamp: View {
    let fact: Fact

    var body: some View {
        Text(fact.at.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.ultraThinMaterial, in: Capsule())
    }
}
