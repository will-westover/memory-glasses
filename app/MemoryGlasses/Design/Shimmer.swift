import SwiftUI

struct Shimmer: View {
    @State private var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            LinearGradient(colors: [.clear, Color.primary.opacity(0.06), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: space.size.width * 0.8)
                .offset(x: moving ? space.size.width : -space.size.width * 0.8)
        }
        .onAppear {
            guard !reduceMotion else { return }

            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { moving = true }
        }
        .allowsHitTesting(false)
    }
}
