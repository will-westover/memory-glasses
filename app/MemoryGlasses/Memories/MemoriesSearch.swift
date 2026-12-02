import SwiftUI

struct MemoriesSearch: View {
    let query: String
    let results: [Fact]
    let recordings: [RecordingSummary]
    let searching: Bool

    @Environment(Router.self) private var router

    var body: some View {
        if results.isEmpty {
            if searching {
                ProgressView()
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else {
            List {
                ForEach(groups, id: \.recordingId) { group in
                    Section {
                        ForEach(group.hits, id: \.fact.id) { hit in
                            Button { router.openSearch(results, at: hit.position, query: query) } label: {
                                HitRow(fact: hit.fact, marked: KeywordMatch.sharedKeywords(source: hit.fact.text, context: query))
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        header(group)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private struct HitGroup {
        let recordingId: String
        let hits: [(position: Int, fact: Fact)]
    }

    private var groups: [HitGroup] {
        var order: [String] = []
        var hits: [String: [(position: Int, fact: Fact)]] = [:]

        for (position, fact) in results.enumerated() {
            if hits[fact.momentId] == nil { order.append(fact.momentId) }

            hits[fact.momentId, default: []].append((position, fact))
        }

        return order.map { HitGroup(recordingId: $0, hits: hits[$0] ?? []) }
    }

    private func header(_ group: HitGroup) -> some View {
        let recording = recordings.first { $0.id == group.recordingId }
        let start = recording?.startedAt ?? group.hits[0].fact.route.startedAt

        return VStack(alignment: .leading, spacing: 6) {
            Text(start.formatted(.dateTime.weekday(.wide).month().day().hour().minute()))
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(nil)

            if let recording {
                MarkerStrip(duration: recording.durationSeconds,
                            marks: group.hits.map { ($0.position + 1, $0.fact.offsetSeconds) })
            }
        }
    }
}

struct HitRow: View {
    let fact: Fact
    let marked: Set<String>

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            FrameImage(path: fact.image, small: true)
                .frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(fact.at.formatted(date: .omitted, time: .shortened))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)

                Text(KeywordMatch.emphasize(fact.text, marked))
                    .font(.subheadline)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.vertical, 2)
    }
}

struct MarkerStrip: View {
    let duration: Double
    let marks: [(number: Int, offset: Double)]

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: 4)

                ForEach(marks, id: \.number) { mark in
                    Circle()
                        .fill(Color.yellow)
                        .frame(width: 9, height: 9)
                        .offset(x: position(mark.offset, width: space.size.width))
                }
            }
            .frame(height: 10)
        }
        .frame(height: 10)
    }

    private func position(_ offset: Double, width: CGFloat) -> CGFloat {
        let share = duration > 0 ? min(max(offset / duration, 0), 1) : 0

        return share * (width - 9)
    }
}
