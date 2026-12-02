import SceneKit
import SwiftUI

struct PlaceView: View {
    static let roomColors: [UIColor] = [.systemOrange, .systemBlue, .systemGreen, .systemPink, .systemPurple, .systemTeal,
                                    .systemYellow, .systemIndigo]

    let place: WorldPlace

    @State private var scene: SCNScene?
    @State private var rooms: [(name: String, frames: [(recording: SceneRecording, frame: Frame)])] = []
    @State private var problem: String?
    @State private var openedFrame: Fact?

    var body: some View {
        VStack(spacing: 0) {
            if let scene {
                RoomScene(scene: scene) { layer, index in open(layer, index) }

                legend
            } else if let problem {
                ContentUnavailableView("Couldn't load the place", systemImage: "cube.transparent", description: Text(problem))
            } else {
                ProgressView("Building the place…")
                    .frame(maxHeight: .infinity)
            }
        }
        .navigationTitle(place.label)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedFrame) { PhotoView(fact: $0) }
        .task { await load() }
    }

    private var legend: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(Array(rooms.enumerated()), id: \.offset) { position, room in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(Self.roomColors[position % Self.roomColors.count]))
                            .frame(width: 10, height: 10)

                        Text(room.name)
                            .font(.caption)
                    }
                }
            }
            .padding(16)
        }
        .background(.bar)
    }

    private func open(_ layer: Int, _ index: Int) {
        guard rooms.indices.contains(layer), rooms[layer].frames.indices.contains(index) else { return }

        let (recording, frame) = rooms[layer].frames[index]

        openedFrame = Fact(id: -frame.id, kind: "frame", at: frame.at, momentId: recording.id, offsetSeconds: frame.offsetSeconds,
                      text: frame.summary, image: frame.image)
    }

    private func load() async {
        do {
            let loaded: PlaceScene = try await API.current.get("/places/\(place.id)/scene")
            var mesh: URL?

            if let meshMoment = loaded.meshMoment {
                let file = FileManager.default.temporaryDirectory.appending(path: "room-\(meshMoment).obj")

                if !FileManager.default.fileExists(atPath: file.path) {
                    try await API.current.download("/moments/\(meshMoment)/mesh").write(to: file)
                }

                mesh = file
            }

            var grouped: [(name: String, frames: [(recording: SceneRecording, frame: Frame)])] = []

            for recording in loaded.moments {
                for frame in recording.frames {
                    let name = frame.room ?? "Somewhere else"

                    if let index = grouped.firstIndex(where: { $0.name == name }) {
                        grouped[index].frames.append((recording, frame))
                    } else {
                        grouped.append((name, [(recording, frame)]))
                    }
                }
            }

            let roomLayers = grouped.enumerated().map { position, room in
                SceneLayer(path: [], frames: room.frames.map(\.frame), color: Self.roomColors[position % Self.roomColors.count])
            }
            let paths = loaded.moments.map { SceneLayer(path: $0.path, frames: [], color: .systemGray) }

            scene = try RoomScene.build(mesh: mesh, layers: roomLayers + paths)
            rooms = grouped
        } catch {
            problem = error.localizedDescription
        }
    }
}
