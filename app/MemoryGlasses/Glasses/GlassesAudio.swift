import AVFoundation
import Foundation

private struct AudioSlot: Decodable {
    let uploadUrl: String
    let uploadName: String
}

@MainActor
final class GlassesAudio {
    static let shared = GlassesAudio()
    static let fileSeconds = 30.0
    static let longestGap = 1.0
    static let rate = Double(GlassesProtocol.audioRate)

    private let folder: URL
    private let writing: URL
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
    private var file: (audio: AVAudioFile, url: URL, recording: String, started: Double, samples: Int)?
    private var lastSequence: UInt32?
    private var uploading = false

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("glasses-audio", isDirectory: true)
        writing = folder.appendingPathComponent("writing", isDirectory: true)
        try? FileManager.default.removeItem(at: writing)
        try? FileManager.default.createDirectory(at: writing, withIntermediateDirectories: true)
    }

    func receive(_ packet: Data, recording: String?) {
        guard let sound = AudioPacket(packet), !sound.samples.isEmpty else { return }

        let missed = lastSequence.map { Int(sound.sequence &- $0) - 1 } ?? 0
        lastSequence = sound.sequence
        LiveListener.shared.hear(sound.samples)

        guard let recording else { return }

        let silence = missed * GlassesProtocol.audioPacketSamples

        if let current = file, current.recording != recording || Double(current.samples) / Self.rate >= Self.fileSeconds
            || missed < 0 || Double(silence) / Self.rate > Self.longestGap {
            close()
        }

        if file == nil {
            open(recording: recording, started: Date().timeIntervalSince1970 - Double(sound.samples.count) / Self.rate)
        } else if silence > 0 {
            write([Int16](repeating: 0, count: silence))
        }

        write(sound.samples)
    }

    func close() {
        guard let current = file else { return }

        file = nil
        try? FileManager.default.moveItem(at: current.url, to: folder.appendingPathComponent(current.url.lastPathComponent))
    }

    func waiting(for recording: String? = nil) -> Int {
        queued().filter { recording == nil || Self.recording(of: $0) == recording }.count
    }

    func upload() async {
        guard !uploading else { return }

        uploading = true
        defer { uploading = false }

        for url in queued() {
            guard let recording = Self.recording(of: url), let taken = Self.taken(of: url), let sound = try? Data(contentsOf: url) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }

            do {
                try await send(sound, recording: recording, taken: taken)
            } catch let error as APIError where error.isRefusal {
            } catch {
                return
            }

            try? FileManager.default.removeItem(at: url)
        }
    }

    private func open(recording: String, started: Double) {
        let url = writing.appendingPathComponent(String(format: "%.3f-%@.m4a", started, recording))
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]

        guard let audio = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true) else {
            return
        }

        file = (audio, url, recording, started, 0)
    }

    private func write(_ samples: [Int16]) {
        guard let current = file, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData?[0] else { return }

        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        do {
            try current.audio.write(from: buffer)
            file?.samples += samples.count
        } catch {
            close()
        }
    }

    private func send(_ sound: Data, recording: String, taken: Double) async throws {
        let api = API.current
        var ask = try api.request("/glasses/audio", method: "POST")
        ask.setValue(recording, forHTTPHeaderField: "X-Recording")

        let slot = try API.decoder.decode(AudioSlot.self, from: try await api.data(for: ask))

        guard let link = URL(string: slot.uploadUrl) else { throw APIError.badAddress }

        var put = URLRequest(url: link)
        put.httpMethod = "PUT"
        put.httpBody = sound
        put.timeoutInterval = 60
        try API.check(try await URLSession.shared.data(for: put).1)

        var done = ask
        done.setValue(slot.uploadName, forHTTPHeaderField: "X-Uploaded")
        done.setValue(String(taken), forHTTPHeaderField: "X-Taken")
        _ = try await api.data(for: done)
    }

    private func queued() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []

        return files.filter { $0.pathExtension == "m4a" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func recording(of url: URL) -> String? {
        let name = url.deletingPathExtension().lastPathComponent

        return name.firstIndex(of: "-").map { String(name[name.index(after: $0)...]) }
    }

    private static func taken(of url: URL) -> Double? {
        url.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }
    }
}
