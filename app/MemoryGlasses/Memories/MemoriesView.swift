import SwiftUI

struct MemoriesView: View {
    @Environment(Router.self) private var router

    @State private var store = MemoriesStore()
    @State private var query = ""
    @State private var showingRecorder = false
    @State private var problem: String?

    var body: some View {
        @Bindable var router = router

        NavigationStack(path: $router.memoriesPath) {
            Group {
                if !query.isEmpty {
                    MemoriesSearch(query: query, results: store.results, recordings: store.recordings.value ?? [],
                                   searching: store.searching)
                } else {
                    LoadView(store.recordings, retry: store.load, placeholder: { PlaceholderRows() }) { recordings in
                        if recordings.isEmpty && store.active.isEmpty && store.refused.isEmpty {
                            ContentUnavailableView("Nothing recorded yet", systemImage: "clock")
                        } else {
                            list(recordings)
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
            .problemToast($problem)
            .navigationTitle("Memories")
            .searchable(text: $query, prompt: "Search your memories")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingRecorder = true } label: { Image(systemName: "record.circle") }
                        .accessibilityLabel("Record")
                }
            }
            .fullScreenCover(isPresented: $showingRecorder, onDismiss: { Task { await store.refreshTop() } }) { RecordView() }
            .navigationDestination(for: RecordingRoute.self) { RecordingView(route: $0) }
            .task { await store.appear() }
            .task(id: store.active.map { "\($0.id) \($0.status)" }) { await store.watchUploads() }
            .task(id: query) {
                guard await settled(query) else { return }

                await store.search(query)
            }
        }
    }

    private func list(_ recordings: [RecordingSummary]) -> some View {
        List {
            if !store.active.isEmpty || !store.refused.isEmpty {
                Section {
                    ForEach(store.refused) { recording in
                        RefusedRow(recording: recording) { await $problem.attempt { try await store.discard(recording) } }
                    }

                    ForEach(store.active) { upload in
                        UploadRow(upload: upload) { await $problem.attempt { try await store.retry(upload) } }
                    }
                }
            }

            let byDay = Dictionary(grouping: recordings) { Calendar.current.startOfDay(for: $0.startedAt) }

            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                Section {
                    GroupHeader(day.formatted(.dateTime.weekday(.wide).month().day()))

                    ForEach(byDay[day] ?? []) { recording in
                        NavigationLink(value: RecordingRoute(id: recording.id, startedAt: recording.startedAt)) {
                            RecordingRow(recording: recording)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await store.load() }
        .safeAreaInset(edge: .bottom) {
            if store.more {
                ProgressView()
                    .padding()
                    .task(id: recordings.count) { await store.loadMore() }
            }
        }
    }
}
