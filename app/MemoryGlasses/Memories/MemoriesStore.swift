import Foundation
import Observation

@MainActor
@Observable
final class MemoriesStore {
    private(set) var recordings: Loadable<[RecordingSummary]> = .loading
    private(set) var uploads: [UploadStatus] = []
    private(set) var refused: [RefusedRecording] = []
    private(set) var results: [Fact] = []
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
            return
        }

        searching = true
        let found = try? await API.current.search(text)

        guard !Task.isCancelled else { return }

        results = found?.results ?? []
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

        let older = kept.filter { old in !first.contains { $0.id == old.id } }
        recordings = .loaded((first + older).sorted { $0.startedAt > $1.startedAt })
    }
}
