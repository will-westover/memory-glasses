import AVKit
import SwiftUI

@MainActor
@Observable
final class RecordingPlayback {
    private(set) var player: AVPlayer?
    private(set) var seconds = 0.0
    private(set) var duration = 0.0
    private(set) var playing = false

    @ObservationIgnored var onTick: (@MainActor (Double) -> Void)?
    @ObservationIgnored private var observer: TimeObserver?
    @ObservationIgnored private var loading = false

    func load(_ recordingId: String, at start: Double) async {
        guard player == nil, !loading else { return }

        loading = true
        defer { loading = false }

        guard let url = try? await API.current.videoURL(recordingId) else { return }

        let asset = AVURLAsset(url: url)

        try? AVAudioSession.sharedInstance().setCategory(.playback)

        let loaded = AVPlayer(playerItem: AVPlayerItem(asset: asset))

        if let length = try? await asset.load(.duration), length.isNumeric { duration = length.seconds }

        observer = TimeObserver(loaded) { [weak self, weak loaded] time in
            self?.tick(time.seconds, playing: (loaded?.rate ?? 0) != 0)
        }
        player = loaded
        seek(start)
    }

    func seek(_ to: Double, play: Bool = false) {
        tick(to, playing: playing)
        player?.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)

        if play { self.play() }
    }

    private func tick(_ time: Double, playing now: Bool) {
        seconds = time

        if playing != now { playing = now }

        onTick?(time)
    }

    func stop() {
        player?.pause()
        playing = false
    }

    func play() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player?.play()
        playing = true
    }
}

struct RecordingPlayer: View {
    let playback: RecordingPlayback

    var body: some View {
        Group {
            if let player = playback.player {
                VideoPlayer(player: player)
            } else {
                Color.black.overlay { ProgressView().tint(.white) }
            }
        }
        .aspectRatio(Theme.photoRatio, contentMode: .fit)
        .background(.black)
        .clipShape(.rounded(Theme.largeRadius))
        .padding(.horizontal, Theme.gutter)
    }
}

final class TimeObserver {
    private let player: AVPlayer
    private let token: Any

    init(_ player: AVPlayer, update: @escaping @MainActor (CMTime) -> Void) {
        self.player = player
        token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { time in
            MainActor.assumeIsolated { update(time) }
        }
    }

    deinit {
        player.removeTimeObserver(token)
    }
}
