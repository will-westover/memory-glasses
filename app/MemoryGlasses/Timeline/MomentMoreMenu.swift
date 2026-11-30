import SwiftUI

struct MomentMoreMenu: View {
    let hasMesh: Bool
    let hasPath: Bool
    let hasVideo: Bool
    let showRoom: () -> Void
    let showMap: () -> Void
    let addPhotos: () -> Void

    var body: some View {
        Menu {
            if hasMesh {
                Button(action: showRoom) { Label("View in 3D", systemImage: "cube.transparent") }
            }

            if hasPath {
                Button(action: showMap) { Label("Where you went", systemImage: "map") }
            }

            if hasVideo {
                Button(action: addPhotos) { Label("Add photos", systemImage: "photo.stack") }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More")
    }
}
