import SceneKit
import SwiftUI

struct RoomView: View {
    let recordingId: String
    let frames: [Frame]
    let path: [[Double]]
    let pick: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var scene: Loadable<SCNScene> = .loading

    var body: some View {
        NavigationStack {
            LoadView(scene, retry: load, placeholder: { ProgressView("Loading the room…") }) { scene in
                RoomScene(scene: scene) { _, index in
                    pick(index)
                    dismiss()
                }
                .ignoresSafeArea(edges: .bottom)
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
        scene = await scene.reload {
            let mesh = try await RoomScene.mesh(of: recordingId)

            return try RoomScene.build(mesh: mesh, layers: [SceneLayer(path: path, frames: frames, color: .systemOrange)])
        }
    }
}
