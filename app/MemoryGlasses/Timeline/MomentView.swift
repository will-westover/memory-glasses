import SwiftUI

struct MomentView: View {
    let link: MomentRoute

    @Environment(Router.self) private var router

    @State private var detail: MomentDetail?
    @State private var problem: String?
    @State private var showTranscript = false
    @State private var showingMap = false
    @State private var addingPhotos = false
    @State private var index = 0
    @State private var playingFrom: Double?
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
        .navigationTitle(link.startedAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail, detail.hasMesh || path.count > 1 || detail.hasVideo {
                ToolbarItem(placement: .topBarTrailing) {
                    MomentMoreMenu(hasMesh: detail.hasMesh, hasPath: path.count > 1, hasVideo: detail.hasVideo,
                                   showRoom: { showingRoom = true }, showMap: { showingMap = true },
                                   addPhotos: { addingPhotos = true })
                }
            }
        }
        .sheet(isPresented: $showingMap) {
            if let detail {
                WhereYouWentSheet(path: path, frames: detail.frames, placeName: detail.place?.name, index: $index)
            }
        }
        .sheet(isPresented: $addingPhotos) {
            if let detail {
                AddPhotosSheet(momentId: link.id, currentRate: detail.framesPerMinute ?? 30) {
                    addingPhotos = false
                    await load()
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: Binding(get: { playingFrom != nil }, set: { if !$0 { playingFrom = nil } })) {
            MomentVideo(momentId: link.id, start: playingFrom ?? 0)
        }
        .fullScreenCover(isPresented: $showingRoom) {
            RoomView(momentId: link.id, frames: detail?.frames ?? [], path: path) { picked in index = picked }
        }
    }

    private func content(_ detail: MomentDetail) -> some View {
        let chapters = chapters(of: detail)
        let offset = currentOffset(detail)

        return VStack(alignment: .leading, spacing: 28) {
            MomentHeader(startedAt: link.startedAt, title: detail.title, place: detail.place?.name,
                         length: length(detail, chapters))
                .padding(.horizontal, 20)

            if !detail.frames.isEmpty {
                let frame = detail.frames[min(index, detail.frames.count - 1)]

                VStack(alignment: .leading, spacing: 14) {
                    PhotoPager(frames: detail.frames, index: $index, markers: markers(detail), range: focusRange,
                               ticks: ticks(chapters, in: detail.frames),
                               play: detail.hasVideo ? { playingFrom = $0 } : nil)

                    if let focused, focused.isSpeech {
                        QuoteCard(fact: focused)
                            .padding(.horizontal, 20)
                    }

                    FrameCaption(frame: frame, emphasis: emphasisWords(at: frame.offsetSeconds))
                        .padding(.horizontal, 20)
                }
            }

            VStack(alignment: .leading, spacing: 28) {
                if !chapters.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Scenes")

                        ForEach(chapters) { chapter in
                            SceneRow(chapter: chapter,
                                     open: chapterContaining(offset, in: chapters)?.id == chapter.id || focused?.id == chapter.id,
                                     focusedHere: focused?.id == chapter.id,
                                     lines: detail.transcript.sentences.filter { chapterContaining($0.start, in: chapters)?.id == chapter.id },
                                     jump: { jump(to: chapter, in: detail.frames) },
                                     lineRow: { lineRow($0, hasVideo: detail.hasVideo) })
                        }
                    }
                }

                let outside = detail.transcript.sentences.filter { chapterContaining($0.start, in: chapters) == nil }

                if !outside.isEmpty {
                    TranscriptSection(lines: outside, title: chapters.isEmpty ? "What was said" : "Also said",
                                      isExpanded: $showTranscript, lineRow: { lineRow($0, hasVideo: detail.hasVideo) })
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func lineRow(_ line: SpokenLine, hasVideo: Bool) -> SpokenLineRow {
        SpokenLineRow(line: line, spoken: isFocusedLine(line), people: people,
                      play: hasVideo ? { playingFrom = $0 } : nil,
                      nameSpeaker: { await nameSpeaker(of: line, $0) })
    }

    private func chapters(of detail: MomentDetail) -> [Chapter] {
        if let chapters = detail.chapters, !chapters.isEmpty { return chapters }

        let summaries = detail.summaries.sorted { $0.offsetSeconds < $1.offsetSeconds }

        return summaries.indices.map { position in
            let summary = summaries[position]
            let next = position + 1 < summaries.count ? summaries[position + 1].offsetSeconds : nil
            let end = next ?? summary.endSeconds ?? summary.offsetSeconds + 60

            return Chapter(id: summary.id, start: summary.offsetSeconds, end: end, title: nil, text: summary.text)
        }
    }

    private func chapterContaining(_ offset: Double, in chapters: [Chapter]) -> Chapter? {
        chapters.last { $0.start <= offset }
    }

    private func length(_ detail: MomentDetail, _ chapters: [Chapter]) -> Double {
        max(detail.frames.last?.offsetSeconds ?? 0, detail.transcript.last?.end ?? 0, chapters.last?.end ?? 0)
    }

    private func currentOffset(_ detail: MomentDetail) -> Double {
        if !detail.frames.isEmpty { return detail.frames[min(index, detail.frames.count - 1)].offsetSeconds }

        return focused?.offsetSeconds ?? 0
    }

    private func ticks(_ chapters: [Chapter], in frames: [Frame]) -> Set<Int> {
        Set(chapters.compactMap { chapter in frames.firstIndex { $0.offsetSeconds >= chapter.start } })
    }

    private func jump(to chapter: Chapter, in frames: [Frame]) {
        guard let position = frames.firstIndex(where: { $0.offsetSeconds >= chapter.start })
                ?? nearest(chapter.start, in: frames) else { return }

        withAnimation(.snappy) { index = position }
    }

    private var focused: Fact? {
        guard let fact = router.focus, fact.momentId == link.id else { return nil }

        return fact
    }

    private var focusRange: ClosedRange<Double>? {
        guard let focused, focused.kind == "summary" || focused.isSpeech else { return nil }

        let end = focused.endSeconds ?? focused.offsetSeconds + (focused.kind == "summary" ? 60 : 8)

        return focused.offsetSeconds...max(end, focused.offsetSeconds)
    }

    private func emphasisWords(at offset: Double) -> Set<String> {
        guard let focused else { return [] }

        if let focusRange, focusRange.contains(offset) { return router.focusWords }

        return abs(focused.offsetSeconds - offset) < 1 ? router.focusWords : []
    }

    private func isFocusedLine(_ line: SpokenLine) -> Bool {
        guard let focused, focused.isSpeech, let focusRange else { return false }

        return line.end >= focusRange.lowerBound && line.start <= focusRange.upperBound
    }

    private func markers(_ detail: MomentDetail) -> [Int: Int] {
        var result: [Int: Int] = [:]

        for (number, fact) in router.citedSources(in: link.id) {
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

        let chapters = chapters(of: detail)

        if focused.isSpeech, let line = detail.transcript.first(where: isFocusedLine) {
            if chapterContaining(line.start, in: chapters) == nil { showTranscript = true }

            scroll(scroller, to: "line-\(line.start)")
        } else if focused.kind == "summary" {
            if let chapter = chapters.first(where: { $0.id == focused.id }) ?? chapterContaining(focused.offsetSeconds, in: chapters) {
                scroll(scroller, to: "chapter-\(chapter.id)")
            }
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
            async let walked: WalkedPath? = try? API.current.get("/moments/\(link.id)/path")
            async let known: [Person]? = try? API.current.get("/people")
            let loaded: MomentDetail = try await API.current.get("/moments/\(link.id)")

            if let focus = link.focus {
                index = loaded.frames.indices.min {
                    abs(loaded.frames[$0].offsetSeconds - focus) < abs(loaded.frames[$1].offsetSeconds - focus)
                } ?? 0
            }

            detail = loaded
            path = await walked?.points ?? []
            people = await known ?? people
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
