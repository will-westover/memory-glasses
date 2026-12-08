import AVFoundation
import os
import UIKit

struct HeardReply: Decodable {
    let nudge: [String]
}

@MainActor
@Observable
final class LiveListener {
    static let shared = LiveListener()
    nonisolated static let sampleRate = 24_000.0
    static let retrySeconds = 3.0
    nonisolated static let glassesSoundSeconds = 1.0
    nonisolated private static let lastGlassesSound = OSAllocatedUnfairLock(initialState: Date.distantPast)

    private let engine = AVAudioEngine()
    private var socket: URLSessionWebSocketTask?
    private var wanted = false
    private var paused = false
    private var running = false
    private(set) var listening = false

    private init() {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            Task { @MainActor in LiveListener.shared.restart() }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in LiveListener.shared.run() }
        }
    }

    func start() {
        wanted = true
        run()
    }

    func stop() {
        wanted = false
        halt()
    }

    func pause() {
        paused = true
        halt()
    }

    func resume() {
        paused = false
        run()
    }

    private func run() {
        guard wanted, !paused, !running else { return }

        Task { @MainActor in
            guard await AVAudioApplication.requestRecordPermission(), wanted, !paused, !running else { return }

            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
                try session.setActive(true)

                let socket = try connect()

                Self.tap(engine.inputNode) { pcm in
                    guard Self.lastGlassesSound.withLock({ -$0.timeIntervalSinceNow }) > Self.glassesSoundSeconds else { return }

                    socket.send(.data(pcm)) { _ in }
                }

                engine.prepare()
                try engine.start()
                running = true
                listening = true
                receive(on: socket)
            } catch {
                halt()
            }
        }
    }

    func hear(_ samples: [Int16]) {
        Self.lastGlassesSound.withLock { $0 = Date() }

        guard running, let socket else { return }

        let count = samples.count * 3 / 2
        var resampled = [Int16](repeating: 0, count: count)

        for index in 0..<count {
            let position = Double(index) * 2 / 3
            let before = Int(position)
            let after = min(before + 1, samples.count - 1)
            let share = position - Double(before)
            resampled[index] = Int16(Double(samples[before]) * (1 - share) + Double(samples[after]) * share)
        }

        socket.send(.data(resampled.withUnsafeBufferPointer { Data(buffer: $0) })) { _ in }
    }

    private func connect() throws -> URLSessionWebSocketTask {
        var request = try API.current.request("/glasses/listen")

        guard let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIError.badAddress
        }

        components.scheme = components.scheme == "http" ? "ws" : "wss"
        request.url = components.url

        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        self.socket = socket

        return socket
    }

    private func receive(on socket: URLSessionWebSocketTask) {
        socket.receive { result in
            Task { @MainActor in
                guard socket === LiveListener.shared.socket else { return }

                switch result {
                case .success(.string(let text)):
                    if let reply = try? JSONDecoder().decode(HeardReply.self, from: Data(text.utf8)), !reply.nudge.isEmpty {
                        GlassesLink.shared.showNudge(reply.nudge)
                    }

                    LiveListener.shared.receive(on: socket)
                case .success:
                    LiveListener.shared.receive(on: socket)
                case .failure:
                    LiveListener.shared.halt()

                    try? await Task.sleep(for: .seconds(Self.retrySeconds))
                    LiveListener.shared.run()
                }
            }
        }
    }

    private func halt() {
        if running {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }

        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        running = false
        listening = false
    }

    private func restart() {
        halt()
        run()
    }

    nonisolated private static func tap(_ input: AVAudioInputNode, send: @escaping @Sendable (Data) -> Void) {
        let format = input.outputFormat(forBus: 0)

        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: format, to: target) else { return }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * sampleRate / format.sampleRate) + 1

            guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

            var given = false
            converter.convert(to: converted, error: nil) { _, status in
                if given {
                    status.pointee = .noDataNow
                    return nil
                }

                given = true
                status.pointee = .haveData
                return buffer
            }

            guard let channel = converted.int16ChannelData?[0], converted.frameLength > 0 else { return }

            send(Data(bytes: channel, count: Int(converted.frameLength) * 2))
        }
    }
}
