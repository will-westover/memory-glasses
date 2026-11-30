import SwiftUI

struct TranscriptSection: View {
    let lines: [SpokenLine]
    let title: String
    @Binding var isExpanded: Bool
    let lineRow: (SpokenLine) -> SpokenLineRow

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(lines, id: \.self) { line in
                    lineRow(line)
                }
            }
            .padding(.top, 10)
        } label: {
            Label(title, systemImage: "waveform")
                .font(.subheadline.weight(.medium))
        }
    }
}
