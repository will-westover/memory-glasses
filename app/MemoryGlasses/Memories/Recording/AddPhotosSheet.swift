import SwiftUI

struct AddPhotosSheet: View {
    let recordingId: String
    let currentRate: Double
    let onReprocessed: () async -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                AddPhotosControl(recordingId: recordingId, currentRate: currentRate, onReprocessed: onReprocessed)
                    .padding(Theme.gutter)
            }
            .navigationTitle("Process photos")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}

struct AddPhotosControl: View {
    let recordingId: String
    let currentRate: Double
    let onReprocessed: () async -> Void

    @State private var rate = GlassesSettings.maxFramesPerMinute
    @State private var estimate: ReprocessEstimate?
    @State private var loadingEstimate = false
    @State private var progressMessage: String?
    @State private var problem: String?

    private var lowest: Double { currentRate.rounded(.down) + 1 }
    private var canAdd: Bool { lowest <= GlassesSettings.maxFramesPerMinute }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Photos")

            Text("\(Int(currentRate)) a minute")
                .font(.subheadline.weight(.medium))

            if !canAdd {
                Text("This recording already has the most photos.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let progressMessage {
                Label(progressMessage, systemImage: "hourglass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Take more photos from the video to look closer.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if lowest < GlassesSettings.maxFramesPerMinute {
                    Slider(value: $rate, in: lowest...GlassesSettings.maxFramesPerMinute, step: 1) { editing in
                        if !editing { Task { await loadEstimate() } }
                    }
                }

                if loadingEstimate {
                    ProgressView()
                } else if let estimate {
                    Text(summary(estimate))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button("Process \(Int(rate)) a minute") { Task { await reprocess() } }
                    .buttonStyle(FilledButton())
            }

            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .task {
            guard canAdd else { return }

            rate = min(GlassesSettings.maxFramesPerMinute, max(lowest, currentRate * 2))
            await loadEstimate()
        }
    }

    private func summary(_ estimate: ReprocessEstimate) -> String {
        estimate.usd.map { "\(estimate.newFrames) new photos, about \(dollars($0))." } ?? "\(estimate.newFrames) new photos."
    }

    private func loadEstimate() async {
        loadingEstimate = true
        problem = nil

        do {
            estimate = try await API.current.get("/moments/\(recordingId)/reprocess-estimate?frames_per_minute=\(Int(rate))")
        } catch {
            problem = error.localizedDescription
        }

        loadingEstimate = false
    }

    private func reprocess() async {
        do {
            let started: UploadID = try await API.current.send(
                "/moments/\(recordingId)/reprocess", method: "POST", body: FrameRate(framesPerMinute: rate)
            )
            progressMessage = "Starting…"
            await watchReprocess(started.id)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func watchReprocess(_ id: UUID) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))

            guard let uploads: [UploadStatus] = try? await API.current.get("/uploads"),
                  let upload = uploads.first(where: { $0.id == id }) else { continue }

            switch upload.status {
            case "ready":
                progressMessage = nil
                estimate = nil
                await onReprocessed()
                return
            case "failed":
                progressMessage = nil
                problem = upload.error ?? "Processing photos failed."
                return
            default:
                progressMessage = (upload.step ?? "Waiting") + "…"
            }
        }
    }
}
