import SceneKit
import SwiftUI

struct PlaceView: View {
    static let roomColors: [UIColor] = [.systemOrange, .systemBlue, .systemGreen, .systemPink, .systemPurple, .systemTeal,
                                    .systemYellow, .systemIndigo]

    let place: WorldPlace

    @State private var built: Loadable<BuiltPlace> = .loading
    @State private var openedFrame: Fact?

    var body: some View {
        LoadView(built, retry: load, placeholder: { ProgressView("Building the place…") }) { built in
            VStack(spacing: 0) {
                RoomScene(scene: built.scene) { layer, index in open(layer, index, in: built.rooms) }

                legend(built.rooms)
            }
        }
        .navigationTitle(place.label)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedFrame) { PhotoView(fact: $0) }
        .task { await load() }
    }

    private func legend(_ rooms: [PlacedRoom]) -> some View {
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

    private func open(_ layer: Int, _ index: Int, in rooms: [PlacedRoom]) {
        guard rooms.indices.contains(layer), rooms[layer].frames.indices.contains(index) else { return }

        let (recording, frame) = rooms[layer].frames[index]

        openedFrame = Fact(id: -frame.id, kind: "frame", at: frame.at, momentId: recording.id, offsetSeconds: frame.offsetSeconds,
                      text: frame.summary, image: frame.image)
    }

    private func load() async {
        built = await built.reload {
            let loaded = try await API.current.placeScene(place.id)
            var mesh: URL?

            if let meshMoment = loaded.meshMoment {
                mesh = try await RoomScene.mesh(of: meshMoment)
            }

            var grouped: [PlacedRoom] = []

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

            return BuiltPlace(scene: try RoomScene.build(mesh: mesh, layers: roomLayers + paths), rooms: grouped)
        }
    }
}

typealias PlacedRoom = (name: String, frames: [(recording: SceneRecording, frame: Frame)])

struct BuiltPlace {
    let scene: SCNScene
    let rooms: [PlacedRoom]
}
