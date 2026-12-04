import SwiftUI

struct RecordingView: View {
    let route: RecordingRoute

    @Environment(Router.self) private var router
    @Environment(PeopleStore.self) private var people

    @State private var model: RecordingModel
    @State private var addingPhotos = false
    @State private var asking: FrameContext?
    @State private var inspecting: Frame?
    @State private var showingRoom = false
    @State private var problem: String?

    init(route: RecordingRoute) {
        self.route = route
        _model = State(initialValue: RecordingModel(route: route))
    }

    var body: some View {
        LoadView(model.detail, retry: model.load) { detail in
            ScrollViewReader { scroller in
                ScrollView {
                    content(detail)
                        .padding(.vertical, 12)
                }
                .onChange(of: router.focusChangeCount) { applyFocus(scroller) }
                .onAppear { applyFocus(scroller) }
                .onChange(of: model.spokenLine(detail)) { _, line in
                    if let line { withAnimation(.easeInOut) { scroller.scrollTo("line-\(line)", anchor: .center) } }
                }
            }
        }
        .problemToast($problem)
        .safeAreaInset(edge: .top) {
            if router.trail != nil { TrailPill() }
        }
        .navigationTitle(route.startedAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail = model.detail.value, detail.hasMesh || detail.hasVideo {
                ToolbarItem(placement: .topBarTrailing) {
                    RecordingMenu(hasMesh: detail.hasMesh, hasVideo: detail.hasVideo,
                                  showRoom: { showingRoom = true },
                                  addPhotos: { addingPhotos = true })
                }
            }
        }
        .sheet(isPresented: $addingPhotos) {
            if let detail = model.detail.value {
                AddPhotosSheet(recordingId: route.id, currentRate: detail.framesPerMinute ?? 30) {
                    addingPhotos = false
                    await model.load()
                }
            }
        }
        .task { await model.load() }
        .task { await people.appear() }
        .onDisappear { model.playback.stop() }
        .onChange(of: model.playback.seconds) { model.follow(model.playback.seconds) }
        .onChange(of: model.index) { model.seekToPhoto() }
        .sheet(item: $asking) { ChatSheet(context: $0) }
        .sheet(item: $inspecting) { PhotoContents(frame: $0) }
        .fullScreenCover(isPresented: $showingRoom) {
            RoomView(recordingId: route.id, frames: model.detail.value?.frames ?? [], path: model.path) { model.index = $0 }
        }
    }

    private func content(_ detail: RecordingDetail) -> some View {
        let activity = model.activity(at: model.currentOffset(detail, focused: focused))

        return VStack(alignment: .leading, spacing: 28) {
            RecordingHeader(startedAt: route.startedAt, title: detail.title, place: detail.place?.name,
                            length: model.length(detail))
                .padding(.horizontal, Theme.gutter)

            VStack(alignment: .leading, spacing: 14) {
                photos(detail)

                if let focused, focused.isSpeech {
                    QuoteCard(fact: focused)
                        .padding(.horizontal, Theme.gutter)
                }

                Group {
                    if let activity {
                        ActivitySummary(activity: activity)
                    } else if let overview = detail.overview {
                        Text(overview)
                            .lineSpacing(3)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .animation(.easeInOut(duration: 0.35), value: activity?.id)
            }

            if !detail.transcript.isEmpty {
                TranscriptSection(lines: detail.transcript.sentences, playing: model.playback.playing,
                                  toggle: detail.hasVideo ? { model.togglePlaying(detail.transcript.sentences) } : nil,
                                  lineRow: { lineRow($0, hasVideo: detail.hasVideo) })
                    .padding(.horizontal, Theme.gutter)
            }
        }
    }

    @ViewBuilder
    private func photos(_ detail: RecordingDetail) -> some View {
        if detail.hasVideo {
            RecordingPlayer(playback: model.playback)

            if !detail.frames.isEmpty {
                Filmstrip(frames: detail.frames, index: $model.index, markers: markers(detail), range: focusRange,
                          ticks: model.ticks(in: detail.frames),
                          inspect: { inspecting = $0 }, ask: { asking = FrameContext($0) })
            }
        } else if !detail.frames.isEmpty {
            PhotoPager(frames: detail.frames, index: $model.index, markers: markers(detail), range: focusRange,
                       ticks: model.ticks(in: detail.frames))
        }
    }

    private func lineRow(_ line: SpokenLine, hasVideo: Bool) -> SpokenLineRow {
        let playback = model.playback

        return SpokenLineRow(line: line, spoken: isFocusedLine(line), now: playback.playing ? playback.seconds : nil,
                             play: hasVideo ? { playback.seek($0, play: true) } : nil,
                             nameSpeaker: { person in await $problem.attempt { try await model.nameSpeaker(of: line, person) } })
    }

    private var focused: Fact? {
        guard let fact = router.focus, fact.momentId == route.id else { return nil }

        return fact
    }

    private var focusRange: ClosedRange<Double>? {
        guard let focused else { return nil }

        let end = focused.endSeconds ?? (focused.isSpeech ? focused.offsetSeconds + 8 : focused.offsetSeconds)

        return end > focused.offsetSeconds ? focused.offsetSeconds...end : nil
    }

    private func isFocusedLine(_ line: SpokenLine) -> Bool {
        guard let focused, focused.isSpeech, let focusRange else { return false }

        return line.end >= focusRange.lowerBound && line.start <= focusRange.upperBound
    }

    private func markers(_ detail: RecordingDetail) -> [Int: Int] {
        var result: [Int: Int] = [:]

        for (number, fact) in router.citedSources(in: route.id) {
            if let position = detail.frames.nearest(to: fact.offsetSeconds), result[position] == nil {
                result[position] = number
            }
        }

        return result
    }

    private func applyFocus(_ scroller: ScrollViewProxy) {
        guard let focused, let detail = model.detail.value else { return }

        if let position = detail.frames.nearest(to: focused.offsetSeconds) {
            withAnimation(.snappy) { model.index = position }
        }

        if focused.isSpeech, let line = detail.transcript.first(where: isFocusedLine) {
            scroll(scroller, to: "line-\(line.start)")
        }
    }

    private func scroll(_ scroller: ScrollViewProxy, to target: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.snappy) { scroller.scrollTo(target, anchor: .center) }
        }
    }
}
