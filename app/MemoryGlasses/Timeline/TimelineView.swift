import SwiftUI

struct TimelineView: View {
    @Environment(Router.self) private var router

    @State private var moments: [MomentSummary] = []
    @State private var query = ""
    @State private var results: [Fact] = []
    @State private var searching = false
    @State private var uploads: [UploadStatus] = []
    @State private var problem: String?
    @State private var loaded = false
    @State private var recording = false
    @State private var more = false
    @State private var loadingMore = false

    var body: some View {
        @Bindable var router = router

        NavigationStack(path: $router.timelinePath) {
            Group {
                if let problem {
                    ServerProblem(message: problem, retry: load)
                } else if !query.isEmpty {
                    SearchResults(query: query, results: results, moments: moments, searching: searching)
                } else if !loaded {
                    PlaceholderRows()
                } else if moments.isEmpty {
                    ContentUnavailableView("Nothing recorded yet", systemImage: "clock")
                } else {
                    List {
                        if !active.isEmpty {
                            Section {
                                ForEach(active) { upload in UploadRow(upload: upload) { await retry(upload) } }
                            }
                        }

                        let byDay = Dictionary(grouping: moments) { Calendar.current.startOfDay(for: $0.startedAt) }

                        ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                            Section {
                                Text(day.formatted(.dateTime.weekday(.wide).month().day()))
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .listRowSeparator(.hidden)
                                    .padding(.top, 8)

                                ForEach(byDay[day] ?? []) { moment in
                                    NavigationLink(value: MomentRoute(id: moment.id, startedAt: moment.startedAt)) {
                                        MomentRow(moment: moment)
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
                                .task(id: moments.count) { await loadMore() }
                        }
                    }
                }
            }
            .onChange(of: router.timelinePath.count) { _, depth in
                if depth == 0 { router.clearTrail() }
            }
            .onChange(of: router.tab) { _, tab in
                if tab != .timeline { router.clearTrail() }
            }
            .navigationTitle("Memories")
            .searchable(text: $query, prompt: "Search your memories")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { recording = true } label: { Image(systemName: "record.circle") }
                        .accessibilityLabel("Record")
                }
            }
            .fullScreenCover(isPresented: $recording, onDismiss: { Task { await refreshTop() } }) { RecordView() }
            .navigationDestination(for: MomentRoute.self) { MomentView(link: $0) }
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

    private func page(before: Date?) async throws -> [MomentSummary] {
        try await API.current.get(withQuery("/moments", before.map { [("before", ISO8601DateFormatter().string(from: $0))] } ?? []))
    }

    private func load() async {
        do {
            async let fetchedUploads: [UploadStatus]? = try? API.current.get("/uploads")
            let first = try await page(before: nil)
            moments = first
            more = !first.isEmpty
            uploads = await fetchedUploads ?? uploads
            problem = nil
        } catch {
            if moments.isEmpty { problem = error.localizedDescription }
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

    private func merge(_ first: [MomentSummary]) {
        let older = moments.filter { kept in !first.contains { $0.id == kept.id } }

        moments = (first + older).sorted { $0.startedAt > $1.startedAt }
    }

    private func loadMore() async {
        guard more, !loadingMore, let oldest = moments.last?.startedAt else { return }

        loadingMore = true
        defer { loadingMore = false }

        guard let next = try? await page(before: oldest.addingTimeInterval(1)) else { return }

        let fresh = next.filter { found in !moments.contains { $0.id == found.id } }
        moments += fresh
        more = !fresh.isEmpty
    }
}

struct MomentRow: View {
    let moment: MomentSummary

    var body: some View {
        HStack(spacing: 14) {
            FrameImage(path: moment.cover, small: true)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(moment.title ?? moment.startedAt.formatted(date: .omitted, time: .shortened))
                        .font(.body.weight(.medium))
                        .lineLimit(1)

                    Image(systemName: sourceIcon(moment.source).symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(sourceIcon(moment.source).label)
                }

                Text(details)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var details: String {
        let time = moment.title == nil ? nil : moment.startedAt.formatted(date: .omitted, time: .shortened)
        let parts = [time, moment.place, spokenLength(moment.durationSeconds)]

        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

struct UploadRow: View {
    let upload: UploadStatus
    let retry: () async -> Void

    @State private var retrying = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemFill))

                if upload.status == "failed" {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text(upload.status == "failed" ? "Processing failed" : "New recording")
                    .font(.body.weight(.medium))

                Text(upload.status == "failed" ? (upload.error ?? "") : (upload.step ?? "Waiting") + "…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if upload.status == "failed" {
                Spacer()

                Button {
                    Task {
                        retrying = true
                        await retry()
                        retrying = false
                    }
                } label: {
                    if retrying { ProgressView().controlSize(.small) } else { Text("Try again") }
                }
                .buttonStyle(.bordered)
                .disabled(retrying)
            }
        }
        .padding(.vertical, 4)
    }
}
