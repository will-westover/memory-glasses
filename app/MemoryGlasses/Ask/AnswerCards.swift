import AVFoundation
import MapKit
import Speech
import SwiftUI

struct CitedText: View {
    let text: String
    let sources: [Fact]
    var open: (Fact) -> Void = { _ in }

    var body: some View {
        Text(attributed)
            .lineSpacing(3)
            .tint(.primary)
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "source", let number = Int(url.host() ?? ""), sources.indices.contains(number - 1) else {
                    return .discarded
                }

                open(sources[number - 1])

                return .handled
            })
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        var rest = Substring(text)

        while let match = rest.firstMatch(of: /\s*\[(\d+)\]/) {
            let before = String(rest[..<match.range.lowerBound])
            let (plain, cited) = CitedText.split(before)

            result += AttributedString(plain)

            if !cited.isEmpty {
                var span = AttributedString(cited)

                if let number = Int(match.1), sources.indices.contains(number - 1) {
                    span.link = URL(string: "source://\(number)")
                    span.underlineStyle = Text.LineStyle(pattern: .dot, color: .secondary)
                }

                result += span
            }

            rest = rest[match.range.upperBound...]
        }

        result += AttributedString(String(rest))

        return result
    }

    static func split(_ text: String) -> (plain: String, cited: String) {
        let ends = [". ", "! ", "? ", "; "]
        var start = ends.compactMap { text.range(of: $0, options: .backwards)?.upperBound }.max() ?? text.startIndex

        while start < text.endIndex, text[start].isWhitespace || text[start].isPunctuation {
            start = text.index(after: start)
        }

        if text[start...].hasPrefix("and ") {
            start = text.index(start, offsetBy: 4)
        }

        return (String(text[..<start]), String(text[start...]))
    }
}

struct FeaturedSourceCard: View {
    let fact: Fact

    @Environment(\.openSource) private var openSource

    var body: some View {
        Button { openSource(fact) } label: {
            ZStack(alignment: .bottomLeading) {
                if fact.image != nil {
                    FrameImage(path: fact.image)
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemBackground))
                        .overlay(alignment: .topLeading) {
                            Text(fact.isSpeech ? "“\(fact.text)”" : fact.text)
                                .font(.body)
                                .lineLimit(6)
                                .multilineTextAlignment(.leading)
                                .padding(16)
                        }
                }

                SourceStamp(fact: fact)
                    .padding(10)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fact.text)
    }
}

struct LayoutCard: View {
    let layout: String
    let sources: [Fact]

    var body: some View {
        switch layout {
        case "quote":
            let quotes = sources.filter(\.isSpeech).prefix(3)

            if !quotes.isEmpty {
                VStack(spacing: 10) {
                    ForEach(Array(quotes)) { QuoteCard(fact: $0) }
                }
            }
        case "people":
            let people = uniquePeople

            if !people.isEmpty {
                PeopleChips(people: people)
            }
        case "place":
            let places = uniquePlaces

            if !places.isEmpty {
                PlaceCard(places: places)
            }
        default:
            EmptyView()
        }
    }

    private var uniquePeople: [PersonTag] {
        var seen = Set<Int>()

        return sources.flatMap { $0.people ?? [] }.filter { seen.insert($0.id).inserted }
    }

    private var uniquePlaces: [SourcePlace] {
        var seen = Set<Int>()

        return sources.compactMap(\.place).filter { $0.lat != nil && $0.lon != nil && seen.insert($0.id).inserted }
    }
}

struct QuoteCard: View {
    let fact: Fact

    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var loading = false
    @State private var silent = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { Task { await toggle() } } label: {
                Image(systemName: silent ? "speaker.slash" : playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .overlay { if loading { ProgressView() } }
            }
            .buttonStyle(.plain)
            .disabled(loading || silent)
            .accessibilityLabel(playing ? "Pause" : "Play what was said")

            VStack(alignment: .leading, spacing: 6) {
                Text("“\(fact.text)”")
                    .font(.callout)

                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onDisappear { player?.stop() }
    }

    private var caption: String {
        let when = fact.at.formatted(.dateTime.weekday(.abbreviated).hour().minute())

        guard let speaker = fact.speaker, !speaker.isEmpty else { return when }

        return "\(speaker.count <= 2 ? "Speaker \(speaker)" : speaker) · \(when)"
    }

    private func toggle() async {
        if let player, playing {
            player.pause()
            playing = false
            return
        }

        if let player {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            player.play()
            playing = true
            await watch(player)
            return
        }

        guard let loaded = await loadClip() else {
            silent = true
            return
        }

        loaded.play()
        player = loaded
        playing = true
        await watch(loaded)
    }

    private func loadClip() async -> AVAudioPlayer? {
        loading = true
        defer { loading = false }

        do {
            let data: Data

            if let url = fact.audioUrl {
                data = try await API.current.download(url)
            } else {
                let start = max(0, fact.offsetSeconds - 1)
                data = try await API.current.audio(moment: fact.momentId, from: start,
                                                   to: (fact.endSeconds ?? fact.offsetSeconds + 8) + 1)
            }

            try AVAudioSession.sharedInstance().setCategory(.playback)

            return try AVAudioPlayer(data: data)
        } catch {
            return nil
        }
    }

    private func watch(_ clip: AVAudioPlayer) async {
        while clip.isPlaying {
            try? await Task.sleep(for: .milliseconds(250))
        }

        if player === clip { playing = false }
    }
}

struct PlaceCard: View {
    let places: [SourcePlace]

    var body: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            ForEach(places, id: \.id) { place in
                Marker(place.name ?? "Unnamed place", systemImage: "mappin",
                       coordinate: CLLocationCoordinate2D(latitude: place.lat ?? 0, longitude: place.lon ?? 0))
            }
        }
        .frame(height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

@MainActor
@Observable
final class Dictation {
    static let finalWait = 1.5

    private(set) var listening = false
    var problem: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var starting = false
    private var finishing = false
    private var released = false
    private var transcript = ""
    private var waitingForFinal: CheckedContinuation<Void, Never>?

    func start(update: @escaping (String) -> Void) async {
        guard !listening, !starting, !finishing else { return }

        starting = true
        released = false
        transcript = ""
        defer { starting = false }

        guard await speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow speech recognition and the microphone in Settings to talk to Memory Glasses."
            return
        }

        guard !released else { return }

        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

            engine.prepare()
            try engine.start()

            Self.tap(engine.inputNode, into: request)

            self.request = request
            listening = true

            task = Self.recognise(request, with: recognizer) { [weak self] text, final in
                Task { @MainActor in self?.heard(text, final: final, update: update) }
            }
        } catch {
            problem = error.localizedDescription
            stop()
        }
    }

    func finish() async -> String? {
        released = true

        guard listening else { return nil }

        finishing = true
        defer { finishing = false }

        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        listening = false

        await withCheckedContinuation { continuation in
            waitingForFinal = continuation

            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.finalWait))
                self.stopWaiting()
            }
        }

        stop()

        return transcript
    }

    func stop() {
        released = true

        if listening {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            request?.endAudio()
        }

        task?.cancel()
        request = nil
        task = nil
        listening = false
        stopWaiting()

        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback)
    }

    private func heard(_ text: String, final: Bool, update: (String) -> Void) {
        guard listening || waitingForFinal != nil else { return }

        transcript = text
        update(text)

        if final { stopWaiting() }
    }

    private func stopWaiting() {
        waitingForFinal?.resume()
        waitingForFinal = nil
    }

    nonisolated private static func tap(_ input: AVAudioInputNode, into request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
    }

    nonisolated private static func recognise(_ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
                                              heard: @escaping @Sendable (String, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, _ in
            guard let result else { return }

            heard(result.bestTranscription.formattedString, result.isFinal)
        }
    }

    private func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }
}
