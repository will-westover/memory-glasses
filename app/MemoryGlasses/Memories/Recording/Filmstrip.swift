import SwiftUI

struct Filmstrip: View {
    let frames: [Frame]
    @Binding var index: Int
    var markers: [Int: Int] = [:]
    var range: ClosedRange<Double>? = nil
    var ticks: Set<Int> = []
    let inspect: (Frame) -> Void
    let ask: (Frame) -> Void

    var body: some View {
        ScrollViewReader { strip in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(frames.indices, id: \.self) { position in
                        FrameImage(path: frames[position].image, small: true)
                            .frame(width: 56, height: 42)
                            .clipShape(.rounded(Theme.smallRadius))
                            .overlay {
                                RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                                    .stroke(inRange(position) ? Theme.cited : Color.primary,
                                            lineWidth: position == index ? 2.5 : inRange(position) ? 2 : 0)
                            }
                            .overlay(alignment: .topLeading) {
                                if markers[position] != nil {
                                    Circle()
                                        .fill(Theme.cited)
                                        .frame(width: 9, height: 9)
                                        .offset(x: -2, y: -2)
                                }
                            }
                            .opacity(position == index || inRange(position) || markers[position] != nil ? 1 : 0.55)
                            .overlay(alignment: .leading) {
                                if ticks.contains(position) && position > 0 {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.7))
                                        .frame(width: 2, height: 50)
                                        .offset(x: -4)
                                }
                            }
                            .onTapGesture { withAnimation(.snappy) { index = position } }
                            .contextMenu {
                                Button { inspect(frames[position]) } label: {
                                    Label("What's in this photo", systemImage: "list.bullet")
                                }

                                Button { ask(frames[position]) } label: {
                                    Label("Ask about this", systemImage: "bubble.left.and.text.bubble.right")
                                }
                            }
                            .id(position)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 5)
            }
            .frame(height: 52)
            .onAppear { strip.scrollTo(index, anchor: .center) }
            .onChange(of: index) { withAnimation(.snappy) { strip.scrollTo(index, anchor: .center) } }
        }
    }

    private func inRange(_ position: Int) -> Bool {
        guard let range else { return false }

        return range.contains(frames[position].offsetSeconds)
    }
}
