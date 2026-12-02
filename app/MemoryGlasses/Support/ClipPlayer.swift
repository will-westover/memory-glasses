import AVFoundation
import Observation

@MainActor
@Observable
final class ClipPlayer {
    private(set) var playing = false
    private(set) var loading = false
    private(set) var failed = false

    @ObservationIgnored private var player: AVAudioPlayer?

    var hasClip: Bool { player != nil }

    func start(_ load: () async throws -> Data) async {
        stop()
        loading = true

        let clip = try? await Self.clip(load)

        loading = false
        failed = clip == nil
        player = clip

        await resume()
    }

    func resume() async {
        guard let player else { return }

        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player.play()
        playing = true

        while player.isPlaying {
            try? await Task.sleep(for: .milliseconds(250))
        }

        if self.player === player { playing = false }
    }

    func pause() {
        player?.pause()
        playing = false
    }

    func stop() {
        player?.stop()
        playing = false
    }

    private static func clip(_ load: () async throws -> Data) async throws -> AVAudioPlayer {
        let data = try await load()
        try AVAudioSession.sharedInstance().setCategory(.playback)

        return try AVAudioPlayer(data: data)
    }
}
