import SwiftUI

struct SourceCard: View {
    let fact: Fact
    var small = false
    let open: (Fact) -> Void

    var body: some View {
        Button { open(fact) } label: {
            sized {
                ZStack(alignment: .bottomLeading) {
                    if fact.image != nil {
                        FrameImage(path: fact.image, small: small)
                    } else {
                        Rectangle()
                            .fill(Color(.secondarySystemBackground))
                            .overlay(alignment: .topLeading) {
                                Text(fact.isSpeech ? "“\(fact.text)”" : fact.text)
                                    .font(small ? .caption : .body)
                                    .lineLimit(small ? 4 : 6)
                                    .multilineTextAlignment(.leading)
                                    .padding(small ? 10 : 16)
                            }
                    }

                    Badge(fact.at.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                        .padding(small ? 6 : 10)
                }
            }
            .clipShape(.rounded(small ? Theme.mediumRadius : Theme.largeRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fact.text)
    }

    @ViewBuilder
    private func sized(_ content: () -> some View) -> some View {
        if small {
            content()
                .frame(width: 128, height: 96)
        } else {
            content()
                .frame(maxWidth: .infinity)
                .aspectRatio(Theme.photoRatio, contentMode: .fit)
        }
    }
}
