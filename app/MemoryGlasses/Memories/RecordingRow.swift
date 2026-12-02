import SwiftUI

struct RecordingRow: View {
    let recording: RecordingSummary

    var body: some View {
        HStack(spacing: 14) {
            FrameImage(path: recording.cover, small: true)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(recording.title ?? recording.startedAt.formatted(date: .omitted, time: .shortened))
                        .font(.body.weight(.medium))
                        .lineLimit(1)

                    Image(systemName: sourceIcon(recording.source).symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(sourceIcon(recording.source).label)
                }

                Text(details)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var details: String {
        let time = recording.title == nil ? nil : recording.startedAt.formatted(date: .omitted, time: .shortened)
        let parts = [time, recording.place, spokenLength(recording.durationSeconds)]

        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}
