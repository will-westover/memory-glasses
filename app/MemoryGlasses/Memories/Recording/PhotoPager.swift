import SwiftUI

struct PhotoPager: View {
    let frames: [Frame]
    @Binding var index: Int
    var markers: [Int: Int] = [:]
    var range: ClosedRange<Double>? = nil
    var ticks: Set<Int> = []
    var play: ((Double) -> Void)? = nil

    @State private var asking: FrameContext?
    @State private var inspecting: Frame?

    var body: some View {
        VStack(spacing: 14) {
            TabView(selection: $index) {
                ForEach(frames.indices, id: \.self) { position in
                    FrameImage(path: frames[position].image)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            Text(clock(frames[position].offsetSeconds))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(10)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if let play {
                                Button { play(frames[position].offsetSeconds) } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .frame(width: 40, height: 40)
                                        .background(.ultraThinMaterial, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .padding(10)
                                .accessibilityLabel("Play from here")
                            }
                        }
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contextMenu {
                            Button { inspecting = frames[position] } label: {
                                Label("What's in this photo", systemImage: "list.bullet")
                            }

                            Button { asking = FrameContext(frames[position]) } label: {
                                Label("Ask about this", systemImage: "bubble.left.and.text.bubble.right")
                            }
                        }
                        .padding(.horizontal, 20)
                        .tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .aspectRatio(4 / 3, contentMode: .fit)

            Filmstrip(frames: frames, index: $index, markers: markers, range: range, ticks: ticks,
                      inspect: { inspecting = $0 }, ask: { asking = FrameContext($0) })
        }
        .sheet(item: $asking) { FrameChat(context: $0) }
        .sheet(item: $inspecting) { PhotoContents(frame: $0) }
    }
}
