import SwiftUI

struct MemoriesView: View {
    @Environment(Router.self) private var router

    @State private var recordings: [RecordingSummary] = []
    @State private var query = ""
    @State private var results: [Fact] = []
    @State private var searching = false
    @State private var uploads: [UploadStatus] = []
    @State private var problem: String?
    @State private var loaded = false
    @State private var showingRecorder = false
    @State private var more = false
    @State private var loadingMore = false

    var body: some View {
        @Bindable var router = router

        NavigationStack(path: $router.memoriesPath) {
            Group {
                if let problem {
                    ServerProblem(message: problem, retry: load)
                } else if !query.isEmpty {
                    MemoriesSearch(query: query, results: results, recordings: recordings, searching: searching)
                } else if !loaded {
                    PlaceholderRows()
                } else if recordings.isEmpty {
                    ContentUnavailableView("Nothing recorded yet", systemImage: "clock")
                } else {
                    List {
                        if !active.isEmpty {
                            Section {
                                ForEach(active) { upload in UploadRow(upload: upload) { await retry(upload) } }
                            }
                        }

                        let byDay = Dictionary(grouping: recordings) { Calendar.current.startOfDay(for: $0.startedAt) }

                        ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                            Section {
                                Text(day.formatted(.dateTime.weekday(.wide).month().day()))
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .listRowSeparator(.hidden)
                                    .padding(.top, 8)

                                ForEach(byDay[day] ?? []) { recording in
                                    NavigationLink(value: RecordingRoute(id: recording.id, startedAt: recording.startedAt)) {
                                        RecordingRow(recording: recording)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await load() }
                    .safeAreaInset(edge: .bottom) {
                        if more {
                            ProgressView()
                                .padding()
                                .task(id: recordings.count) { await loadMore() }
                        }
                    }
                }
            }
            .onChange(of: router.memoriesPath.count) { _, depth in
                if depth == 0 { router.clearTrail() }
            }
            .onChange(of: router.tab) { _, tab in
                if tab != .memories { router.clearTrail() }
            }
            .navigationTitle("Memories")
            .searchable(text: $query, prompt: "Search your memories")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingRecorder = true } label: { Image(systemName: "record.circle") }
                        .accessibilityLabel("Record")
                }
            }
            .fullScreenCover(isPresented: $showingRecorder, onDismiss: { Task { await refreshTop() } }) { RecordView() }
            .navigationDestination(for: RecordingRoute.self) { RecordingView(route: $0) }
            .task { loaded ? await refreshTop() : await load() }
            .task(id: active.map { "\($0.id) \($0.status)" }) { await watchUploads() }
            .task(id: query) { await search() }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)

        guard !text.isEmpty else {
            results = []
            return
        }

        try? await Task.sleep(for: .milliseconds(350))

        guard !Task.isCancelled else { return }

        searching = true
        let found: SearchHits? = try? await API.current.get(withQuery("/search", [("q", text), ("limit", "40")]))

        if !Task.isCancelled {
            results = found?.results ?? []
            searching = false
        }
    }

    private var active: [UploadStatus] {
        uploads.filter { upload in
            let stalled = upload.status == "uploading" && upload.receivedAt < .now.addingTimeInterval(-3600)

            return upload.status != "ready" && !stalled && upload.receivedAt > .now.addingTimeInterval(-24 * 3600)
        }
    }

    private func retry(_ upload: UploadStatus) async {
        let _: UploadID? = try? await API.current.send("/uploads/\(upload.id)/retry", method: "POST", body: [String: String]())

        if let fresh: [UploadStatus] = try? await API.current.get("/uploads") {
            uploads = fresh
        }
    }

    private func watchUploads() async {
        while !Task.isCancelled && active.contains(where: { $0.status != "failed" }) {
            try? await Task.sleep(for: .seconds(4))

            guard !Task.isCancelled, let fresh: [UploadStatus] = try? await API.current.get("/uploads") else { continue }

            let finished = fresh.contains { upload in
                upload.status == "ready" && uploads.contains { $0.id == upload.id && $0.status != "ready" }
            }

            if finished, let first = try? await page(before: nil) {
                merge(first)
            }

            uploads = fresh
        }
    }

    private func page(before: Date?) async throws -> [RecordingSummary] {
        try await API.current.get(withQuery("/moments", before.map { [("before", ISO8601DateFormatter().string(from: $0))] } ?? []))
    }

    private func load() async {
        do {
            async let fetchedUploads: [UploadStatus]? = try? API.current.get("/uploads")
            let first = try await page(before: nil)
            recordings = first
            more = !first.isEmpty
            uploads = await fetchedUploads ?? uploads
            problem = nil
        } catch {
            if recordings.isEmpty { problem = error.localizedDescription }
        }

        loaded = true
    }

    private func refreshTop() async {
        async let fetchedUploads: [UploadStatus]? = try? API.current.get("/uploads")

        if let first = try? await page(before: nil) {
            merge(first)
        }

        uploads = await fetchedUploads ?? uploads
    }

    private func merge(_ first: [RecordingSummary]) {
        let older = recordings.filter { kept in !first.contains { $0.id == kept.id } }

        recordings = (first + older).sorted { $0.startedAt > $1.startedAt }
    }

    private func loadMore() async {
        guard more, !loadingMore, let oldest = recordings.last?.startedAt else { return }

        loadingMore = true
        defer { loadingMore = false }

        guard let next = try? await page(before: oldest.addingTimeInterval(1)) else { return }

        let fresh = next.filter { found in !recordings.contains { $0.id == found.id } }
        recordings += fresh
        more = !fresh.isEmpty
    }
}
