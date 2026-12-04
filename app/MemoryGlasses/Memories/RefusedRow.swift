import SwiftUI

struct RefusedRow: View {
    let recording: RefusedRecording
    let discard: () async -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.red)
                .frame(width: 56, height: 56)
                .background(Color(.tertiarySystemFill), in: .rounded(Theme.mediumRadius))

            VStack(alignment: .leading, spacing: 3) {
                Text("Upload refused")
                    .font(.body.weight(.medium))

                Text(recording.reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button("Discard", role: .destructive) { Task { await discard() } }
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}
