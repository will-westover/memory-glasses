import SwiftUI

struct WhereYouWentSheet: View {
    let path: [[Double]]
    let frames: [Frame]
    let placeName: String?
    @Binding var index: Int

    var body: some View {
        NavigationStack {
            PathMap(points: path, frames: frames, index: $index)
                .padding()
                .navigationTitle(placeName.map { "Where you went in \($0)" } ?? "Where you went")
                .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

struct AddPhotosSheet: View {
    let momentId: String
    let currentRate: Double
    let onReprocessed: () async -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                AddFramesControl(momentId: momentId, currentRate: currentRate, onReprocessed: onReprocessed)
                    .padding(20)
            }
            .navigationTitle("Add photos")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
