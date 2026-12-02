import SwiftUI

struct PersonPhotoStrip: View {
    let photos: [PersonPhoto]

    @Environment(Router.self) private var router

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    Button {
                        router.openSearch(photos.map(\.fact), at: index, query: "")
                    } label: {
                        Thumbnail(path: photo.image, width: 128, height: 96, radius: Theme.mediumRadius)
                            .overlay(alignment: .bottomLeading) {
                                Badge(whenLast(photo.at))
                                    .padding(6)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
        .scrollClipDisabled()
    }
}
