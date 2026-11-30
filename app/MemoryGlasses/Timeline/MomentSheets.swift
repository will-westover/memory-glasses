import SwiftUI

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
            .navigationTitle("Process photos")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
