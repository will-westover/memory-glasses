import SwiftUI

struct SpokenLineRow: View {
    let line: SpokenLine
    let spoken: Bool
    let people: [Person]
    let play: ((Double) -> Void)?
    let nameSpeaker: (Int?) async -> Void

    @Environment(Router.self) private var router

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let play {
                Button { play(line.start) } label: {
                    Image(systemName: "play.circle")
                        .font(.subheadline)
                }
                .accessibilityLabel("Play from \(clock(line.start))")
            }

            Text(clock(line.start))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                if let speaker = line.speaker {
                    Text(speaker)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(KeywordMatch.emphasize(line.text, spoken ? router.focusWords : []))
                    .font(.subheadline)
            }
        }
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
}
