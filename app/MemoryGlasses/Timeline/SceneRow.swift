import SwiftUI

struct SceneRow: View {
    let chapter: Chapter
    let open: Bool
    let focusedHere: Bool
    let lines: [SpokenLine]
    let jump: () -> Void
    let lineRow: (SpokenLine) -> SpokenLineRow

    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: jump) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(chapter.end - chapter.start < 1 ? clock(chapter.start) : "\(clock(chapter.start))–\(clock(chapter.end))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 78, alignment: .leading)

                    Text(chapter.label)
                        .font(.subheadline.weight(open ? .semibold : .regular))
                        .lineLimit(open ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text(KeywordMatch.emphasize(chapter.text, focusedHere ? router.focusWords : []))
                    .font(.subheadline)
                    .lineSpacing(3)

                ForEach(lines, id: \.self) { line in
                    lineRow(line)
                }
            }
        }
        .padding(12)
        .background(open ? (focusedHere ? Color.yellow.opacity(0.18) : Color(.secondarySystemBackground)) : .clear,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.snappy, value: open)
        .id("chapter-\(chapter.id)")
    }
}
