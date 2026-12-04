import Foundation
import Observation

@MainActor
@Observable
final class RecordingModel {
    let route: RecordingRoute

    private(set) var detail: Loadable<RecordingDetail> = .loading
    private(set) var path: [[Double]] = []
    private(set) var sentences: [SpokenLine] = []
    private(set) var ticks: Set<Int> = []
    private(set) var markers: [Int: Int] = [:]
    private(set) var activity: Activity?
    private(set) var currentLine: Double?
    private(set) var spokenLine: Double?
    var index = 0
    let playback = RecordingPlayback()

    @ObservationIgnored private var indexFromPlayback: Int?
    @ObservationIgnored private var timeline = FrameTimeline([])
    @ObservationIgnored private var cited: [(number: Int, fact: Fact)] = []

    init(route: RecordingRoute) {
        self.route = route
        playback.onTick = { [weak self] seconds in self?.follow(seconds) }
    }

    var activities: [Activity] { detail.value?.activities ?? [] }

    func load() async {
        async let walked = try? API.current.walkedPath(route.id)

        detail = await detail.reload {
            let loaded = try await API.current.recording(route.id)

            prepare(loaded)

            if let focus = route.focus {
                index = timeline.nearest(to: focus) ?? 0
            }

            return loaded
        }

        refreshActivity()

        if let loaded = detail.value, loaded.hasVideo {
            await playback.load(route.id, at: loaded.frames.indices.contains(index) ? loaded.frames[index].offsetSeconds : 0)
        }

        path = await walked?.points ?? path
    }

    private func prepare(_ loaded: RecordingDetail) {
        timeline = FrameTimeline(loaded.frames)
        sentences = loaded.transcript.sentences
        ticks = Set((loaded.activities ?? []).dropFirst().compactMap { timeline.first(atOrAfter: $0.start) })
        placeMarkers()
    }

    func nearestFrame(to offset: Double) -> Int? {
        timeline.nearest(to: offset)
    }

    func cite(_ sources: [(number: Int, fact: Fact)]) {
        cited = sources
        placeMarkers()
    }

    private func placeMarkers() {
        var result: [Int: Int] = [:]

        for (number, fact) in cited {
            if let position = timeline.nearest(to: fact.offsetSeconds), result[position] == nil {
                result[position] = number
            }
        }

        if result != markers { markers = result }
    }

    func nameSpeaker(of line: SpokenLine, _ personId: Int?) async throws {
        try await API.current.nameSpeaker(of: line.ids, as: personId)
        await load()
    }

    private func follow(_ seconds: Double) {
        let line = sentences.lastIndex(startingBy: seconds).map { sentences[$0] }
        let current = line.flatMap { seconds < max($0.end, $0.start + 0.5) ? $0.start : nil }
        let spoken = playback.playing ? line.flatMap { seconds < $0.end + 1 ? $0.start : nil } : nil

        if current != currentLine { currentLine = current }
        if spoken != spokenLine { spokenLine = spoken }

        if let position = timeline.nearest(to: seconds), position != index {
            indexFromPlayback = position
            index = position
        }

        refreshActivity()
    }

    func seekToPhoto() {
        refreshActivity()

        guard index != indexFromPlayback else {
            indexFromPlayback = nil
            return
        }

        indexFromPlayback = nil

        guard let detail = detail.value, detail.hasVideo, index < detail.frames.count else { return }

        let offset = detail.frames[index].offsetSeconds

        if abs(offset - playback.seconds) > 2 { playback.seek(offset) }
    }

    func togglePlaying() {
        if playback.playing {
            playback.stop()
            return
        }

        let seconds = playback.seconds
        let inside = sentences.contains { seconds >= $0.start - 0.5 && seconds < $0.end }
        let next = sentences.first { $0.start >= seconds }

        if inside {
            playback.play()
        } else {
            playback.seek(next?.start ?? sentences.first?.start ?? 0, play: true)
        }
    }

    private func refreshActivity() {
        guard let detail = detail.value else { return }

        let offset: Double

        if !detail.frames.isEmpty {
            offset = detail.frames[min(index, detail.frames.count - 1)].offsetSeconds
        } else if detail.hasVideo {
            offset = playback.seconds
        } else {
            offset = route.focus ?? 0
        }

        let found = activity(at: offset)

        if found != activity { activity = found }
    }

    private func activity(at offset: Double) -> Activity? {
        let covering = activities.filter { $0.start - 0.5 <= offset && offset <= $0.end + 0.5 }

        return covering.min { $0.end - $0.start < $1.end - $1.start }
            ?? activities.last { $0.start <= offset } ?? activities.first
    }

    func length(_ detail: RecordingDetail) -> Double {
        max(detail.frames.last?.offsetSeconds ?? 0, detail.transcript.last?.end ?? 0, activities.last?.end ?? 0, playback.duration)
    }
}

struct FrameTimeline {
    private let offsets: [Double]
    private let positions: [Int]

    init(_ frames: [Frame]) {
        let sorted = frames.indices.sorted { frames[$0].offsetSeconds < frames[$1].offsetSeconds }

        offsets = sorted.map { frames[$0].offsetSeconds }
        positions = sorted
    }

    func nearest(to offset: Double) -> Int? {
        guard !offsets.isEmpty else { return nil }

        let after = offsets.partitionPoint { $0 < offset }

        if after == offsets.count { return positions[after - 1] }
        if after == 0 { return positions[0] }

        return offset - offsets[after - 1] <= offsets[after] - offset ? positions[after - 1] : positions[after]
    }

    func first(atOrAfter offset: Double) -> Int? {
        let after = offsets.partitionPoint { $0 < offset }

        return after < offsets.count ? positions[after] : nil
    }
}

extension Array {
    func partitionPoint(_ belongsBefore: (Element) -> Bool) -> Int {
        var low = 0
        var high = count

        while low < high {
            let middle = (low + high) / 2

            if belongsBefore(self[middle]) { low = middle + 1 } else { high = middle }
        }

        return low
    }
}

extension [SpokenLine] {
    func lastIndex(startingBy seconds: Double) -> Int? {
        let after = partitionPoint { $0.start <= seconds }

        return after > 0 ? after - 1 : nil
    }
}
