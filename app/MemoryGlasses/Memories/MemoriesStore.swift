import Foundation
import Observation

@MainActor
@Observable
final class MemoriesStore {
    private(set) var recordings: Loadable<[RecordingSummary]> = .loading {
        didSet { days = RecordingDay.group(recordings.value ?? []) }
    }
    private(set) var days: [RecordingDay] = []
    private(set) var uploads: [UploadStatus] = []
    private(set) var refused: [RefusedRecording] = []
    private(set) var results: [Fact] = []
    private(set) var hitGroups: [HitGroup] = []
    private(set) var searching = false
    private(set) var more = false
    private var loadingMore = false

    var active: [UploadStatus] {
        uploads.filter { upload in
            let stalled = upload.status == "uploading" && upload.receivedAt < .now.addingTimeInterval(-3600)

            return upload.status != "ready" && !stalled && upload.receivedAt > .now.addingTimeInterval(-24 * 3600)
        }
    }

    func appear() async {
        if recordings.value == nil {
            await load()
        } else {
            await refreshTop()
        }
    }

    func load() async {
        async let fetchedUploads = try? API.current.uploads()

        recordings = await recordings.reload { try await API.current.recordings() }
        more = recordings.value?.isEmpty == false
        uploads = await fetchedUploads ?? uploads
        refused = await RecordingQueue.shared.refused()
    }

    func refreshTop() async {
        async let fetchedUploads = try? API.current.uploads()

        if let first = try? await API.current.recordings() {
            merge(first)
        }

        uploads = await fetchedUploads ?? uploads
        refused = await RecordingQueue.shared.refused()
    }

    func loadMore() async {
        guard more, !loadingMore, let oldest = recordings.value?.last?.startedAt else { return }

        loadingMore = true
        defer { loadingMore = false }

        guard let next = try? await API.current.recordings(before: oldest.addingTimeInterval(1)) else { return }

        let known = Set((recordings.value ?? []).map(\.id))
        let fresh = next.filter { !known.contains($0.id) }
        recordings.update { $0 += fresh }
        more = !fresh.isEmpty
    }

    func search(_ query: String) async {
        let text = query.trimmingCharacters(in: .whitespaces)

        guard !text.isEmpty else {
            results = []
            hitGroups = []
            return
        }

        searching = true
        let found = try? await API.current.search(text)

        guard !Task.isCancelled else { return }

        results = found?.results ?? []
        hitGroups = HitGroup.group(results, query: text, recordings: recordings.value ?? [])
        searching = false
    }

    func retry(_ upload: UploadStatus) async throws {
        try await API.current.retryUpload(upload.id)

        if let fresh = try? await API.current.uploads() {
            uploads = fresh
        }
    }

    func discard(_ recording: RefusedRecording) async throws {
        try await RecordingQueue.shared.discard(recording.id)
        refused = await RecordingQueue.shared.refused()
    }

    func watchUploads() async {
        while !Task.isCancelled && active.contains(where: { $0.status != "failed" }) {
            try? await Task.sleep(for: .seconds(4))

            guard !Task.isCancelled, let fresh = try? await API.current.uploads() else { continue }

            let finished = fresh.contains { upload in
                upload.status == "ready" && uploads.contains { $0.id == upload.id && $0.status != "ready" }
            }

            if finished, let first = try? await API.current.recordings() {
                merge(first)
            }

            uploads = fresh
        }
    }

    private func merge(_ first: [RecordingSummary]) {
        guard let kept = recordings.value else {
            recordings = .loaded(first)
            return
        }

        let fresh = Set(first.map(\.id))
        let older = kept.filter { !fresh.contains($0.id) }
        recordings = .loaded((first + older).sorted { $0.startedAt > $1.startedAt })
    }
}

struct RecordingDay: Identifiable {
    let day: Date
    let recordings: [RecordingSummary]

    var id: Date { day }

    static func group(_ recordings: [RecordingSummary]) -> [RecordingDay] {
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: recordings) { calendar.startOfDay(for: $0.startedAt) }

        return byDay.keys.sorted(by: >).map { RecordingDay(day: $0, recordings: byDay[$0] ?? []) }
    }
}

struct HitGroup: Identifiable {
    let id: String
    let recording: RecordingSummary?
    let hits: [Hit]

    struct Hit {
        let position: Int
        let fact: Fact
        let marked: Set<String>
    }

    static func group(_ results: [Fact], query: String, recordings: [RecordingSummary]) -> [HitGroup] {
        let known = Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let words = KeywordMatch.keywords(in: query)
        var order: [String] = []
        var hits: [String: [Hit]] = [:]

        for (position, fact) in results.enumerated() {
            if hits[fact.momentId] == nil { order.append(fact.momentId) }

            let marked = KeywordMatch.keywords(in: fact.text).intersection(words)
            hits[fact.momentId, default: []].append(Hit(position: position, fact: fact, marked: marked))
        }

        return order.map { HitGroup(id: $0, recording: known[$0], hits: hits[$0] ?? []) }
    }
}
