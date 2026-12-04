import Foundation
import Observation

@MainActor
@Observable
final class RecordingModel {
    let route: RecordingRoute

    private(set) var detail: Loadable<RecordingDetail> = .loading
    private(set) var path: [[Double]] = []
    var index = 0
    let playback = RecordingPlayback()

    @ObservationIgnored private var indexFromPlayback: Int?

    init(route: RecordingRoute) {
        self.route = route
    }

    var activities: [Activity] { detail.value?.activities ?? [] }

    func load() async {
        async let walked = try? API.current.walkedPath(route.id)

        detail = await detail.reload {
            let loaded = try await API.current.recording(route.id)

            if let focus = route.focus {
                index = loaded.frames.nearest(to: focus) ?? 0
            }

            return loaded
        }

        if let loaded = detail.value, loaded.hasVideo {
            await playback.load(route.id, at: loaded.frames.indices.contains(index) ? loaded.frames[index].offsetSeconds : 0)
        }

        path = await walked?.points ?? path
    }

    func nameSpeaker(of line: SpokenLine, _ personId: Int?) async throws {
        try await API.current.nameSpeaker(of: line.ids, as: personId)
        await load()
    }

    func follow(_ seconds: Double) {
        guard let frames = detail.value?.frames, let position = frames.nearest(to: seconds), position != index else { return }

        indexFromPlayback = position
        index = position
    }

    func seekToPhoto() {
        guard index != indexFromPlayback else {
            indexFromPlayback = nil
            return
        }

        indexFromPlayback = nil

        guard let detail = detail.value, detail.hasVideo, index < detail.frames.count else { return }

        let offset = detail.frames[index].offsetSeconds

        if abs(offset - playback.seconds) > 2 { playback.seek(offset) }
    }

    func togglePlaying(_ lines: [SpokenLine]) {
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

    func spokenLine(_ detail: RecordingDetail) -> Double? {
        guard playback.playing else { return nil }

        return detail.transcript.sentences.last { $0.start <= playback.seconds && playback.seconds < $0.end + 1 }?.start
    }

    func activity(at offset: Double) -> Activity? {
        let covering = activities.filter { $0.start - 0.5 <= offset && offset <= $0.end + 0.5 }

        return covering.min { $0.end - $0.start < $1.end - $1.start }
            ?? activities.last { $0.start <= offset } ?? activities.first
    }

    func length(_ detail: RecordingDetail) -> Double {
        max(detail.frames.last?.offsetSeconds ?? 0, detail.transcript.last?.end ?? 0, activities.last?.end ?? 0, playback.duration)
    }

    func currentOffset(_ detail: RecordingDetail, focused: Fact?) -> Double {
        if !detail.frames.isEmpty { return detail.frames[min(index, detail.frames.count - 1)].offsetSeconds }

        return detail.hasVideo ? playback.seconds : focused?.offsetSeconds ?? 0
    }

    func ticks(in frames: [Frame]) -> Set<Int> {
        Set(activities.dropFirst().compactMap { activity in frames.firstIndex { $0.offsetSeconds >= activity.start } })
    }
}
