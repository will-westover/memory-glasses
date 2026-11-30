import SwiftUI

struct FrameCaption: View {
    let frame: Frame
    let emphasis: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PeopleChips(people: frame.people)

            Text(KeywordMatch.emphasize(frame.short ?? firstSentence(frame.summary), emphasis))
                .font(.body)
                .lineSpacing(2)
        }
    }

    private func firstSentence(_ text: String) -> String {
        guard let end = text.firstIndex(where: { ".!?".contains($0) }) else { return text }

        return String(text[...end])
    }
}
