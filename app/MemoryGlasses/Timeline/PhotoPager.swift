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

struct PhotoContents: View {
    let frame: Frame

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(frame.summary)
                }

                if !frame.objects.isEmpty {
                    Section("Things") {
                        ForEach(frame.objects, id: \.self) { object in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(object.name)
                                Text(object.location)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !frame.texts.isEmpty {
                    Section("Text") {
                        ForEach(frame.texts, id: \.self) { seen in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("“\(seen.text)”")
                                Text(seen.surface)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("In this photo")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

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
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(inRange(position) ? Color.yellow : Color.primary,
                                            lineWidth: position == index ? 2.5 : inRange(position) ? 2 : 0)
                            }
                            .overlay(alignment: .topLeading) {
                                if let number = markers[position] {
                                    Text("\(number)")
                                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                                        .foregroundStyle(.black)
                                        .frame(width: 16, height: 16)
                                        .background(Color.yellow, in: Circle())
                                        .offset(x: -3, y: -3)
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
                .padding(.horizontal, 20)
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

extension FrameContext: Identifiable {
    init(_ frame: Frame) {
        self.init(id: frame.id, image: frame.image, at: frame.at, summary: frame.summary)
    }
}

struct FrameChat: View {
    let context: FrameContext

    @Environment(ConversationStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var path = NavigationPath()
    @State private var chat: UUID?
    @State private var problem: String?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let chat {
                    ChatView(id: chat, newChat: { Task { await begin() } })
                } else if let problem {
                    ServerProblem(message: problem, retry: begin)
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(\.openSource) { [router] in router.open($0) }
        .onChange(of: router.focusChangeCount) { dismiss() }
        .task { if chat == nil { await begin() } }
    }

    private func begin() async {
        if let started = await store.start(about: context) {
            chat = started
            problem = nil
        } else {
            problem = store.problem ?? "Couldn't start a chat."
        }
    }
}
