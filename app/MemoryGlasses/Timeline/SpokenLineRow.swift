import SwiftUI

struct SpokenLineRow: View {
    let line: SpokenLine
    let spoken: Bool
    let now: Double?
    let people: [Person]
    let play: ((Double) -> Void)?
    let nameSpeaker: (Int?) async -> Void

    @Environment(Router.self) private var router

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(clock(line.start))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                if let speaker = line.speaker {
                    Text(speaker)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(now == nil || isCurrent ? Color.primary : Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { play?(line.start) }
        .contextMenu {
            if !line.ids.isEmpty {
                Menu("Who said this?") {
                    ForEach(people) { person in
                        Button(person.label) { Task { await nameSpeaker(person.id) } }
                    }

                    Button("Not sure") { Task { await nameSpeaker(nil) } }
                }
            }
        }
        .padding(spoken ? 8 : 0)
        .background(spoken ? Color.yellow.opacity(0.18) : .clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .id("line-\(line.start)")
    }

    private var isCurrent: Bool {
        guard let now else { return false }

        return now >= line.start && now < max(line.end, line.start + 0.5)
    }

    private var text: AttributedString {
        guard let now, isCurrent else { return KeywordMatch.emphasize(line.text, spoken ? router.focusWords : []) }

        var result = AttributedString(line.text)

        if let range = SpokenWords.current(in: line, at: now), let found = Range(range, in: result) {
            result[found].backgroundColor = Color.blue.opacity(0.22)
        }

        return result
    }
}

enum SpokenWords {
    static func current(in line: SpokenLine, at now: Double) -> Range<String.Index>? {
        let words = line.text.split(separator: " ")
        let total = words.reduce(0) { $0 + $1.count + 1 }

        guard total > 0, line.end > line.start else { return words.first.map { $0.startIndex..<$0.endIndex } }

        let reached = Double(total) * min(max((now - line.start) / (line.end - line.start), 0), 1)
        var counted = 0

        for word in words {
            counted += word.count + 1

            if Double(counted) >= reached { return word.startIndex..<word.endIndex }
        }

        return words.last.map { $0.startIndex..<$0.endIndex }
    }
}
