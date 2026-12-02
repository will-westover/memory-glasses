import SwiftUI

enum Theme {
    static let smallRadius: CGFloat = 8
    static let mediumRadius: CGFloat = 12
    static let largeRadius: CGFloat = 18
    static let photoRatio: CGFloat = 4 / 3
    static let gutter: CGFloat = 20
    static let cited = Color.yellow
    static let highlight = Color.blue.opacity(0.22)
}

extension Shape where Self == RoundedRectangle {
    static func rounded(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

extension View {
    func card(radius: CGFloat = Theme.largeRadius) -> some View {
        background(Color(.secondarySystemBackground), in: .rounded(radius))
    }
}
