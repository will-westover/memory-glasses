import SwiftUI

struct RecordingView: View {
    let route: RecordingRoute

    @Environment(Router.self) private var router

    @State private var detail: RecordingDetail?
    @State private var problem: String?
    @State private var addingPhotos = false
    @State private var index = 0
    @State private var indexFromPlayback: Int?
    @State private var playback = RecordingPlayback()
    @State private var asking: FrameContext?
    @State private var inspecting: Frame?
    @State private var path: [[Double]] = []
    @State private var showingRoom = false
    @State private var people: [Person] = []

    var body: some View {
        Group {
            if let detail {
                ScrollViewReader { scroller in
                    ScrollView {
                        content(detail)
                            .padding(.vertical, 12)
                    }
                    .onChange(of: router.focusChangeCount) { applyFocus(scroller) }
                    .onAppear { applyFocus(scroller) }
                    .onChange(of: spokenLine(detail)) { _, line in
                        if let line { withAnimation(.easeInOut) { scroller.scrollTo("line-\(line)", anchor: .center) } }
                    }
                }
            } else if let problem {
                ServerProblem(message: problem, retry: load)
            } else {
                ProgressView()
            }
        }
        .safeAreaInset(edge: .top) {
            if router.trail != nil { TrailPill() }
        }
        .navigationTitle(route.startedAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail, detail.hasMesh || detail.hasVideo {
                ToolbarItem(placement: .topBarTrailing) {
                    RecordingMenu(hasMesh: detail.hasMesh, hasVideo: detail.hasVideo,
                                   showRoom: { showingRoom = true },
                                   addPhotos: { addingPhotos = true })
                }
            }
        }
        .sheet(isPresented: $addingPhotos) {
            if let detail {
                AddPhotosSheet(recordingId: route.id, currentRate: detail.framesPerMinute ?? 30) {
                    addingPhotos = false
                    await load()
                }
            }
        }
        .task { await load() }
        .onDisappear { playback.stop() }
        .onChange(of: playback.seconds) { follow(playback.seconds) }
        .onChange(of: index) { seekToPhoto() }
        .sheet(item: $asking) { FrameChat(context: $0) }
        .sheet(item: $inspecting) { PhotoContents(frame: $0) }
        .fullScreenCover(isPresented: $showingRoom) {
            RoomView(recordingId: route.id, frames: detail?.frames ?? [], path: path) { picked in index = picked }
        }
    }

    private func content(_ detail: RecordingDetail) -> some View {
        let activities = detail.activities ?? []

        return VStack(alignment: .leading, spacing: 28) {
            RecordingHeader(startedAt: route.startedAt, title: detail.title, place: detail.place?.name,
                         length: length(detail, activities))
                .padding(.horizontal, Theme.gutter)

            VStack(alignment: .leading, spacing: 14) {
                if detail.hasVideo {
                    RecordingPlayer(playback: playback)

                    if !detail.frames.isEmpty {
                        Filmstrip(frames: detail.frames, index: $index, markers: markers(detail), range: focusRange,
                                  ticks: ticks(activities, in: detail.frames),
                                  inspect: { inspecting = $0 }, ask: { asking = FrameContext($0) })
                    }
                } else if !detail.frames.isEmpty {
                    PhotoPager(frames: detail.frames, index: $index, markers: markers(detail), range: focusRange,
                               ticks: ticks(activities, in: detail.frames))
                }

                if let focused, focused.isSpeech {
                    QuoteCard(fact: focused)
                        .padding(.horizontal, Theme.gutter)
                }

                Group {
                    if let activity = activityAt(currentOffset(detail), in: activities) {
                        ActivitySummary(activity: activity)
                    } else if let overview = detail.overview {
                        Text(overview)
                            .lineSpacing(3)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .animation(.easeInOut(duration: 0.35), value: activityAt(currentOffset(detail), in: activities)?.id)
            }

            if !detail.transcript.isEmpty {
                TranscriptSection(lines: detail.transcript.sentences, playing: playback.playing,
                                  toggle: detail.hasVideo ? { togglePlaying(detail.transcript.sentences) } : nil,
                                  lineRow: { lineRow($0, hasVideo: detail.hasVideo) })
                    .padding(.horizontal, Theme.gutter)
            }
        }
    }

    private func lineRow(_ line: SpokenLine, hasVideo: Bool) -> SpokenLineRow {
        SpokenLineRow(line: line, spoken: isFocusedLine(line), now: playback.playing ? playback.seconds : nil, people: people,
                      play: hasVideo ? { playback.seek($0, play: true) } : nil,
                      nameSpeaker: { await nameSpeaker(of: line, $0) })
    }

    private func spokenLine(_ detail: RecordingDetail) -> Double? {
        guard playback.playing else { return nil }

        return detail.transcript.sentences.last { $0.start <= playback.seconds && playback.seconds < $0.end + 1 }?.start
    }

    private func togglePlaying(_ lines: [SpokenLine]) {
        if playback.playing {
            playback.stop()
            return
        }

        let inside = lines.contains { playback.seconds >= $0.start - 0.5 && playback.seconds < $0.end }
        let next = lines.first { $0.start >= playback.seconds }

        if inside {
            playback.play()
        } else {
            playback.seek(next?.start ?? lines.first?.start ?? 0, play: true)
        }
    }

    private func activityAt(_ offset: Double, in activities: [Activity]) -> Activity? {
        let covering = activities.filter { $0.start - 0.5 <= offset && offset <= $0.end + 0.5 }

        return covering.min { $0.end - $0.start < $1.end - $1.start }
            ?? activities.last { $0.start <= offset } ?? activities.first
    }

    private func follow(_ seconds: Double) {
        guard let detail, let position = nearest(seconds, in: detail.frames), position != index else { return }

        indexFromPlayback = position
        index = position
    }

    private func seekToPhoto() {
        guard index != indexFromPlayback else {
            indexFromPlayback = nil
            return
        }

        indexFromPlayback = nil

        guard let detail, detail.hasVideo, index < detail.frames.count else { return }

        let offset = detail.frames[index].offsetSeconds

        if abs(offset - playback.seconds) > 2 { playback.seek(offset) }
    }

    private func length(_ detail: RecordingDetail, _ activities: [Activity]) -> Double {
        max(detail.frames.last?.offsetSeconds ?? 0, detail.transcript.last?.end ?? 0, activities.last?.end ?? 0, playback.duration)
    }

    private func currentOffset(_ detail: RecordingDetail) -> Double {
        if !detail.frames.isEmpty { return detail.frames[min(index, detail.frames.count - 1)].offsetSeconds }

        return detail.hasVideo ? playback.seconds : focused?.offsetSeconds ?? 0
    }

    private func ticks(_ activities: [Activity], in frames: [Frame]) -> Set<Int> {
        Set(activities.dropFirst().compactMap { activity in frames.firstIndex { $0.offsetSeconds >= activity.start } })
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
            if let position = nearest(fact.offsetSeconds, in: detail.frames), result[position] == nil {
                result[position] = number
            }
        }

        return result
    }

    private func nearest(_ offset: Double, in frames: [Frame]) -> Int? {
        frames.indices.min { abs(frames[$0].offsetSeconds - offset) < abs(frames[$1].offsetSeconds - offset) }
    }

    private func applyFocus(_ scroller: ScrollViewProxy) {
        guard let focused, let detail else { return }

        if let position = nearest(focused.offsetSeconds, in: detail.frames) {
            withAnimation(.snappy) { index = position }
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

    private func nameSpeaker(of line: SpokenLine, _ personId: Int?) async {
        let _: EmptyReply? = try? await API.current.send("/transcript/speaker", method: "POST",
                                                          body: SpeakerChoice(lineIds: line.ids, personId: personId))
        await load()
    }

    private func load() async {
        do {
            async let walked: WalkedPath? = try? API.current.get("/moments/\(route.id)/path")
            async let known: [Person]? = try? API.current.get("/people")
            let loaded: RecordingDetail = try await API.current.get("/moments/\(route.id)")

            if let focus = route.focus {
                index = loaded.frames.indices.min {
                    abs(loaded.frames[$0].offsetSeconds - focus) < abs(loaded.frames[$1].offsetSeconds - focus)
                } ?? 0
            }

            detail = loaded

            if loaded.hasVideo {
                await playback.load(route.id, at: loaded.frames.indices.contains(index) ? loaded.frames[index].offsetSeconds : 0)
            }

            path = await walked?.points ?? []
            people = await known ?? people
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
