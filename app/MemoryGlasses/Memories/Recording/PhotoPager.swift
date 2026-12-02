import SwiftUI

struct PhotoPager: View {
    let frames: [Frame]
    @Binding var index: Int
    var markers: [Int: Int] = [:]
    var range: ClosedRange<Double>? = nil
    var ticks: Set<Int> = []

    @State private var asking: FrameContext?
    @State private var inspecting: Frame?

    var body: some View {
        VStack(spacing: 14) {
            TabView(selection: $index) {
                ForEach(frames.indices, id: \.self) { position in
                    FrameImage(path: frames[position].image)
                        .clipShape(.rounded(Theme.largeRadius))
                        .overlay(alignment: .bottomLeading) {
                            Badge(clock(frames[position].offsetSeconds), monospaced: true)
                                .padding(10)
                        }
                        .contentShape(.contextMenuPreview, .rounded(Theme.largeRadius))
                        .contextMenu {
                            Button { inspecting = frames[position] } label: {
                                Label("What's in this photo", systemImage: "list.bullet")
                            }

                            Button { asking = FrameContext(frames[position]) } label: {
                                Label("Ask about this", systemImage: "bubble.left.and.text.bubble.right")
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                        .tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .aspectRatio(Theme.photoRatio, contentMode: .fit)

            Filmstrip(frames: frames, index: $index, markers: markers, range: range, ticks: ticks,
                      inspect: { inspecting = $0 }, ask: { asking = FrameContext($0) })
        }
        .sheet(item: $asking) { ChatSheet(context: $0) }
        .sheet(item: $inspecting) { PhotoContents(frame: $0) }
    }
}
