import SwiftUI

struct MarkerStrip: View {
    let duration: Double
    let marks: [(number: Int, offset: Double)]

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: 4)

                ForEach(marks, id: \.number) { mark in
                    Circle()
                        .fill(Color.yellow)
                        .frame(width: 9, height: 9)
                        .offset(x: position(mark.offset, width: space.size.width))
                }
            }
            .frame(height: 10)
        }
        .frame(height: 10)
    }

    private func position(_ offset: Double, width: CGFloat) -> CGFloat {
        let share = duration > 0 ? min(max(offset / duration, 0), 1) : 0

        return share * (width - 9)
    }
}
