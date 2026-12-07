import SwiftUI

struct GlassesView: View {
    @AppStorage("serverAddress") private var address = API.defaultAddress
    @AppStorage("serverToken") private var token = API.defaultToken

    @State private var settings = GlassesSettings()
    @State private var glassesStatus: GlassesStatus?
    @State private var processing: [UploadStatus] = []
    @State private var serverMessage = "Checking…"
    @State private var serverReachable = false
    @State private var settingsLoaded = false
    @State private var savedRecording: Bool?
    @State private var problem: String?

    private let link = GlassesLink.shared
    private static let presets: [(name: String, rate: Double)] = [("Light", 10), ("Normal", 30), ("Detailed", GlassesSettings.maxFramesPerMinute)]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    GlassesStatusCard(activity: activity, detail: activityDetail, photos: photos, lastUpload: link.lastUpload,
                                      canRecord: serverReachable, recording: $settings.recording)
                        .redacted(reason: settingsLoaded ? [] : .placeholder)
                        .disabled(!settingsLoaded)
                }

                if !processing.isEmpty {
                    Section("Processing") {
                        ForEach(processing) { job in
                            ProgressView(value: job.progress ?? 0.02) {
                                Text("New recording")
                                    .font(.subheadline.weight(.medium))
                            } currentValueLabel: {
                                Text((job.step ?? "Waiting") + "…")
                            }
                        }
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 6) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(settings.framesPerMinute == 0 ? "No photos" : "\(Int(settings.framesPerMinute))")
                                    .font(.headline)
                                    .monospacedDigit()

                                if settings.framesPerMinute > 0 {
                                    Text("photos a minute")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer(minLength: 4)

                            presetButtons
                        }

                        Slider(value: $settings.framesPerMinute, in: 0...GlassesSettings.maxFramesPerMinute, step: 1) { editing in
                            if !editing { Task { await save() } }
                        }
                        .accessibilityLabel("Photos a minute")
                    }
                    .redacted(reason: settingsLoaded ? [] : .placeholder)
                    .disabled(!serverReachable || !settingsLoaded)
                } header: {
                    InfoHeader(title: "Camera", text: "How often the glasses take a photo. More photos remember more and cost more. Photos that look like the last one are skipped.")
                }

                Section {
                    NavigationLink {
                        DisplaySetup(settings: $settings, save: save)
                    } label: {
                        Label("Display settings", systemImage: "slider.horizontal.3")
                    }
                    .disabled(!serverReachable)
                } header: {
                    InfoHeader(title: "Display", text: "The small screen inside the glasses. Set its focus pattern, size, position, text size, brightness and which way round the picture is.")
                }

                Section {
                    NavigationLink { PeopleView() } label: {
                        Label("People", systemImage: "person.2")
                    }

                    NavigationLink { WorldView() } label: {
                        Label("Places", systemImage: "map")
                    }
                }

                Section {
                    NavigationLink {
                        ServerSetup(address: $address, token: $token, message: serverMessage, reachable: serverReachable) { await load() }
                    } label: {
                        LabeledContent {
                            Text(serverReachable ? "Connected" : "Not reachable")
                                .foregroundStyle(serverReachable ? .green : .red)
                        } label: {
                            Label("Server", systemImage: "server.rack")
                        }
                    }

                    NavigationLink { StatsView() } label: {
                        Label("Stats", systemImage: "chart.bar")
                    }
                }
            }
            .problemToast($problem)
            .navigationTitle("Glasses")
            .task(id: address + token) { await load() }
            .task(id: address + token) { await watchGlasses() }
            .task { await GlassesLink.shared.checkForUpdate() }
            .onChange(of: settings.recording) { _, new in
                if settingsLoaded && new != savedRecording { Task { await save() } }
            }
        }
    }

    private var presetButtons: some View {
        ForEach(Self.presets, id: \.name) { preset in
            Button {
                settings.framesPerMinute = preset.rate
                Task { await save() }
            } label: {
                Text(preset.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(settings.framesPerMinute == preset.rate ? Color.primary.opacity(0.14) : Color.primary.opacity(0.06),
                                in: Capsule())
                    .foregroundStyle(settings.framesPerMinute == preset.rate ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var activity: GlassesActivity {
        if let progress = link.updateProgress, progress < 1 { return .updating }
        if link.state != .connected && glassesStatus?.sending != true { return .disconnected }
        if !settings.recording { return .paused }

        return glassesStatus?.sending == true ? .recording : .waiting
    }

    private var activityDetail: String {
        switch activity {
        case .updating:
            return "Keep the glasses close to the phone."
        case .recording:
            return "\(Int(settings.framesPerMinute)) photos a minute"
        case .waiting:
            return "Connected. Waiting for the first photo."
        case .paused:
            return "Recording is off."
        case .disconnected:
            if let processing = glassesStatus?.processing, processing > 0 {
                return processing == 1 ? "Processing a recording" : "Processing \(processing) recordings"
            }

            return link.state.label
        }
    }

    private var photos: Int {
        glassesStatus?.sending == true ? glassesStatus?.photos ?? 0 : link.photosSent
    }

    private func watchGlasses() async {
        while !Task.isCancelled {
            glassesStatus = try? await API.current.glassesStatus()

            if (glassesStatus?.processing ?? 0) > 0 || !processing.isEmpty {
                processing = (try? await API.current.uploads().filter(\.processing)) ?? processing
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func load() async {
        do {
            settings = try await API.current.settings()
            savedRecording = settings.recording
            settingsLoaded = true
            serverReachable = true
            serverMessage = "Connected"
        } catch {
            guard !error.isCancellation else { return }

            serverReachable = false
            serverMessage = error.localizedDescription
            return
        }
    }

    private func save() async {
        do {
            settings = try await API.current.save(settings)
            savedRecording = settings.recording
            link.applySettings(settings)
            serverMessage = "Saved"
        } catch {
            serverMessage = error.localizedDescription
            problem = error.localizedDescription
        }
    }
}
