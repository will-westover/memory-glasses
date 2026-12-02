import SwiftUI

struct Thumbnail: View {
    let path: String?
    let width: CGFloat
    let height: CGFloat
    var radius = Theme.smallRadius

    var body: some View {
        FrameImage(path: path, small: true)
            .frame(width: width, height: height)
            .clipShape(.rounded(radius))
    }
}
