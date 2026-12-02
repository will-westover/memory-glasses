import SwiftUI

struct PersonRecordings: View {
    let recordings: [PersonRecording]

    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recordings")
                .font(.headline)
                .padding(.bottom, 6)

            ForEach(Array(recordings.enumerated()), id: \.element.id) { index, recording in
                Button { router.openSearch(recordings.map(\.fact), at: index, query: "") } label: {
                    HStack {
                        Text(recording.title ?? "Recording")
                            .lineLimit(1)

                        Spacer()

                        Text(whenLast(recording.startedAt))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if recording.id != recordings.last?.id {
                    Divider()
                }
            }
        }
        .padding(.horizontal)
    }
}
