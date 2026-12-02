import SceneKit
import SwiftUI

struct RoomView: View {
    let recordingId: String
    let frames: [Frame]
    let path: [[Double]]
    let pick: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var scene: SCNScene?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Group {
                if let scene {
                    RoomScene(scene: scene) { _, index in
                        pick(index)
                        dismiss()
                    }
                    .ignoresSafeArea(edges: .bottom)
                } else if let problem {
                    ContentUnavailableView("Couldn't load the room", systemImage: "cube.transparent",
                                           description: Text(problem))
                } else {
                    ProgressView("Loading the room…")
                }
            }
            .navigationTitle("Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Drag to turn, pinch to zoom, tap a photo to open it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let data = try await API.current.download("/moments/\(recordingId)/mesh")
            let file = FileManager.default.temporaryDirectory.appending(path: "room-\(recordingId).obj")
            try data.write(to: file)

            scene = try RoomScene.build(mesh: file, layers: [SceneLayer(path: path, frames: frames, color: .systemOrange)])
        } catch {
            problem = error.localizedDescription
        }
    }
}
