import SwiftUI

struct FaceImage: View {
    let path: String?
    var size: CGFloat = 48

    var body: some View {
        FrameImage(path: path)
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}
