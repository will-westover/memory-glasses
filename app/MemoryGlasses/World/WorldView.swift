import MapKit
import SwiftUI

struct WorldView: View {
    @State private var store = WorldStore()
    @State private var camera: MapCameraPosition = .automatic
    @State private var selectedPlace: WorldPlace?
    @State private var selectedRecording: RecordingRoute?

    var body: some View {
        NavigationStack {
            LoadView(store.world, retry: store.load) { content($0) }
            .navigationTitle("World")
            .navigationDestination(for: WorldPlace.self) { PlaceView(place: $0) }
            .navigationDestination(for: RecordingRoute.self) { RecordingView(route: $0) }
            .navigationDestination(item: $selectedPlace) { PlaceView(place: $0) }
            .navigationDestination(item: $selectedRecording) { RecordingView(route: $0) }
            .task { await store.load() }
        }
    }

    @ViewBuilder
    private func content(_ world: World) -> some View {
        if store.isEmpty {
            ContentUnavailableView("Nowhere yet", systemImage: "map",
                                   description: Text("Recordings with a location appear here."))
        } else {
            List {
                Section {
                    map(world)
                        .frame(height: 300)
                        .clipShape(.rounded(Theme.largeRadius))
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                }

                if !store.visited.isEmpty {
                    Section {
                        ForEach(store.visited) { place in
                            if place.hasMap {
                                NavigationLink(value: place) { placeRow(place) }
                            } else {
                                placeRow(place)
                            }
                        }
                    } header: {
                        SectionTitle("Places").textCase(nil)
                    }
                }

                if !store.unplaced.isEmpty {
                    Section {
                        ForEach(store.unplaced) { recording in
                            NavigationLink(value: RecordingRoute(id: recording.id, startedAt: recording.startedAt)) {
                                Label(recording.startedAt.formatted(.dateTime.weekday(.abbreviated).month().day().hour().minute()),
                                      systemImage: sourceIcon(recording.source).symbol)
                            }
                        }

                        if store.more {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .listRowSeparator(.hidden)
                                .task(id: store.unplaced.count) { await store.loadMore() }
                        }
                    } header: {
                        SectionTitle("Other recordings").textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await store.load() }
        }
    }

    private func placeRow(_ place: WorldPlace) -> some View {
        let rooms = place.rooms.filter { $0.lowercased() != place.label.lowercased() }

        return VStack(alignment: .leading, spacing: 2) {
            Text(place.label).font(.body.weight(.medium))
            Text(rooms.isEmpty ? recordingCount(place.moments) : rooms.joined(separator: ", "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private func map(_ world: World) -> some View {
        Map(position: $camera) {
            ForEach(world.places) { place in
                Annotation(place.label, coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)) {
                    Button { if place.hasMap { selectedPlace = place } } label: {
                        Image(systemName: "mappin")
                            .font(.caption)
                            .foregroundStyle(Color(.systemBackground))
                            .frame(width: 30, height: 30)
                            .background(Color.primary, in: Circle())
                    }
                }
            }

            ForEach(store.pinned) { recording in
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: recording.lat, longitude: recording.lon)) {
                    Button { selectedRecording = RecordingRoute(id: recording.id, startedAt: recording.startedAt) } label: {
                        FrameImage(path: recording.cover, small: true)
                            .frame(width: 30, height: 30)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    }
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}
