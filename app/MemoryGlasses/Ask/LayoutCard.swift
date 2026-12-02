import MapKit
import SwiftUI

struct LayoutCard: View {
    let layout: String
    let sources: [Fact]

    var body: some View {
        switch layout {
        case "quote":
            let quotes = sources.filter(\.isSpeech).prefix(3)

            if !quotes.isEmpty {
                VStack(spacing: 10) {
                    ForEach(Array(quotes)) { QuoteCard(fact: $0) }
                }
            }
        case "people":
            let people = uniquePeople

            if !people.isEmpty {
                PeopleChips(people: people)
            }
        case "place":
            let places = uniquePlaces

            if !places.isEmpty {
                PlaceCard(places: places)
            }
        default:
            EmptyView()
        }
    }

    private var uniquePeople: [PersonTag] {
        var seen = Set<Int>()

        return sources.flatMap { $0.people ?? [] }.filter { seen.insert($0.id).inserted }
    }

    private var uniquePlaces: [SourcePlace] {
        var seen = Set<Int>()

        return sources.compactMap(\.place).filter { $0.lat != nil && $0.lon != nil && seen.insert($0.id).inserted }
    }
}

struct QuoteCard: View {
    let fact: Fact

    @State private var clip = ClipPlayer()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { Task { await toggle() } } label: {
                Image(systemName: clip.failed ? "speaker.slash" : clip.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .overlay { if clip.loading { ProgressView() } }
            }
            .buttonStyle(.plain)
            .disabled(clip.loading || clip.failed)
            .accessibilityLabel(clip.playing ? "Pause" : "Play what was said")

            VStack(alignment: .leading, spacing: 6) {
                Text("“\(fact.text)”")
                    .font(.callout)

                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .onDisappear { clip.stop() }
    }

    private var caption: String {
        let when = fact.at.formatted(.dateTime.weekday(.abbreviated).hour().minute())

        guard let speaker = fact.speaker, !speaker.isEmpty else { return when }

        return "\(speaker.count <= 2 ? "Speaker \(speaker)" : speaker) · \(when)"
    }

    private func toggle() async {
        if clip.playing {
            clip.pause()
        } else if clip.hasClip {
            await clip.resume()
        } else {
            await clip.start(load)
        }
    }

    private func load() async throws -> Data {
        if let url = fact.audioUrl {
            return try await API.current.download(url)
        }

        let start = max(0, fact.offsetSeconds - 1)

        return try await API.current.audio(recording: fact.momentId, from: start, to: (fact.endSeconds ?? fact.offsetSeconds + 8) + 1)
    }
}

struct PlaceCard: View {
    let places: [SourcePlace]

    var body: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            ForEach(places, id: \.id) { place in
                Marker(place.label, systemImage: "mappin",
                       coordinate: CLLocationCoordinate2D(latitude: place.lat ?? 0, longitude: place.lon ?? 0))
            }
        }
        .frame(height: 160)
        .clipShape(.rounded(Theme.largeRadius))
    }
}
