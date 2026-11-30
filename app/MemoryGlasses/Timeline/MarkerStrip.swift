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
                    Text("\(mark.number)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .frame(width: 15, height: 15)
                        .background(Color.yellow, in: Circle())
                        .offset(x: position(mark.offset, width: space.size.width))
                }
            }
            .frame(height: 16)
        }
        .frame(height: 16)
    }

    private func position(_ offset: Double, width: CGFloat) -> CGFloat {
        let share = duration > 0 ? min(max(offset / duration, 0), 1) : 0

        return share * (width - 15)
    }
}
