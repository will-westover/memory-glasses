import SwiftUI

struct MomentMoreMenu: View {
    let hasMesh: Bool
    let hasVideo: Bool
    let showRoom: () -> Void
    let addPhotos: () -> Void

    var body: some View {
        Menu {
            if hasMesh {
                Button(action: showRoom) { Label("View in 3D", systemImage: "cube.transparent") }
            }

            if hasVideo {
                Button(action: addPhotos) { Label("Process photos", systemImage: "photo.stack") }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More")
    }
}
