import SwiftUI

struct TranscriptSection: View {
    let lines: [SpokenLine]
    let playing: Bool
    let toggle: (() -> Void)?
    let lineRow: (SpokenLine) -> SpokenLineRow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("What was said", systemImage: "waveform")
                    .font(.subheadline.weight(.medium))

                Spacer()

                if let toggle {
                    Button(action: toggle) {
                        Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(playing ? "Pause" : "Play what was said")
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(lines, id: \.self) { line in
                    lineRow(line)
                }
            }
        }
    }
}
