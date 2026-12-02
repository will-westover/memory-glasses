import SwiftUI

struct RecordingHeader: View {
    let startedAt: Date
    let title: String?
    let place: String?
    let length: Double

    var body: some View {
        let when = startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        let facts = [when, place, spokenLength(length)].compactMap { $0 }

        VStack(alignment: .leading, spacing: 6) {
            Text(title ?? startedAt.formatted(.dateTime.weekday(.wide).hour().minute()))
                .font(.title3.weight(.semibold))

            Text(facts.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
