import MapKit
import SwiftUI

struct WorldView: View {
    @State private var world: World?
    @State private var problem: String?
    @State private var camera: MapCameraPosition = .automatic
    @State private var selectedPlace: WorldPlace?
    @State private var selectedRecording: RecordingRoute?

    var body: some View {
        NavigationStack {
            Group {
                if let world {
                    content(world)
                } else if let problem {
                    ServerProblem(message: problem, retry: load)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("World")
            .navigationDestination(for: WorldPlace.self) { PlaceView(place: $0) }
            .navigationDestination(for: RecordingRoute.self) { RecordingView(route: $0) }
            .navigationDestination(item: $selectedPlace) { PlaceView(place: $0) }
            .navigationDestination(item: $selectedRecording) { RecordingView(route: $0) }
            .task { await load() }
        }
    }

    @ViewBuilder
    private func content(_ world: World) -> some View {
        if world.moments.isEmpty {
            ContentUnavailableView("Nowhere yet", systemImage: "map",
                                   description: Text("Recordings with a location appear here."))
        } else {
            List {
                Section {
                    map(world)
                        .frame(height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                }

                let places = world.places.filter { $0.moments > 0 }

                if !places.isEmpty {
                    Section {
                        ForEach(places) { place in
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

                Section {
                    ForEach(world.moments.filter { $0.place == nil }) { recording in
                        NavigationLink(value: RecordingRoute(id: recording.id, startedAt: recording.startedAt)) {
                            Label(recording.startedAt.formatted(.dateTime.weekday(.abbreviated).month().day().hour().minute()),
                                  systemImage: sourceIcon(recording.source).symbol)
                        }
                    }
                } header: {
                    SectionTitle("Other recordings").textCase(nil)
                }
            }
            .listStyle(.plain)
            .refreshable { await load() }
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

            ForEach(world.moments.filter { $0.place == nil }) { recording in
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

    private func load() async {
        do {
            world = try await API.current.get("/world")
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
