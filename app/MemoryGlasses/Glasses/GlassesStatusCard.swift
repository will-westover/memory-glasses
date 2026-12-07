import SwiftUI

enum GlassesActivity {
    case updating
    case recording
    case waiting
    case paused
    case disconnected

    var title: String {
        switch self {
        case .updating: "Updating"
        case .recording: "Recording"
        case .waiting: "Ready"
        case .paused: "Paused"
        case .disconnected: "Not connected"
        }
    }

    var symbol: String {
        switch self {
        case .updating: "arrow.down.circle.fill"
        case .recording: "record.circle.fill"
        case .waiting: "eyeglasses"
        case .paused: "eyeglasses"
        case .disconnected: "eyeglasses.slash"
        }
    }

    var tint: Color {
        switch self {
        case .updating: .blue
        case .recording: .red
        case .waiting: .green
        case .paused, .disconnected: .secondary
        }
    }
}

struct GlassesStatusCard: View {
    let activity: GlassesActivity
    let detail: String
    let photos: Int
    let lastUpload: Date?
    let canRecord: Bool
    @Binding var recording: Bool

    private let link = GlassesLink.shared

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let header = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        let figures = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top))

        VStack(alignment: .leading, spacing: 12) {
            header {
                Image(systemName: activity.symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(activity.tint)
                    .frame(width: 28)
                    .contentTransition(.symbolEffect(.replace))

                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                VStack(spacing: 4) {
                    Toggle("Record", isOn: $recording)
                        .labelsHidden()
                        .disabled(!canRecord)

                    Text("Record")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            figures {
                figure("Photos", "\(photos)")
                figure("Last upload", lastUpload?.formatted(date: .omitted, time: .shortened) ?? "–")
                figure("Firmware", link.glassesVersion.map(Self.shortVersion) ?? "–")
            }

            if activity == .recording {
                uploading
            }

            if link.photosWaiting > 0 {
                HStack {
                    Label("\(link.photosWaiting) \(link.photosWaiting == 1 ? "photo" : "photos") waiting to send",
                          systemImage: "arrow.up.circle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)

                    Spacer()

                    Button("Send now") { Task { await link.uploadQueuedFrames() } }
                        .font(.subheadline.weight(.medium))
                }
            }

            firmware
        }
        .padding(.vertical, 6)
    }

    private var uploading: some View {
        let total = link.photosSent + link.photosWaiting

        return VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: Double(link.photosSent), total: Double(max(total, 1))) {
                Text("Uploaded \(link.photosSent) of \(total) photos")
                    .font(.subheadline)
            }

            if LiveListener.shared.listening {
                Label("Listening", systemImage: "waveform")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
            }
        }
    }

    @ViewBuilder
    private var firmware: some View {
        if let progress = link.updateProgress, progress < 1 {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress) {
                    Text(link.updateMessage ?? "Updating…")
                        .font(.subheadline)
                } currentValueLabel: {
                    Text("\(Int(progress * 100))%")
                }

                Button("Cancel update", role: .destructive) { link.cancelUpdate() }
                    .font(.subheadline)
            }
        } else if let update = link.availableUpdate {
            Button("Update glasses to \(Self.shortVersion(update.version))") { Task { await link.startUpdate() } }
                .buttonStyle(.bordered)
                .disabled(!link.canUpdate)
        } else if link.glassesVersion != nil {
            HStack {
                Text(link.updateMessage ?? "Up to date")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Spacer()

                if link.isCheckingForUpdate {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Check for updates") { Task { await link.checkForUpdate() } }
                        .font(.footnote)
                }
            }
        }
    }

    private func figure(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func shortVersion(_ version: String) -> String {
        let parts = version.split(separator: "-")

        guard parts.count >= 2, parts[0].count == 8, parts[1].count == 4 else { return version }

        let day = parts[0], time = parts[1]

        return "\(day.dropFirst(4).prefix(2))/\(day.suffix(2)) \(time.prefix(2)):\(time.suffix(2))"
    }
}
