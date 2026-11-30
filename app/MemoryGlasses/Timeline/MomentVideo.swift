import AVKit
import SwiftUI

@MainActor
@Observable
final class MomentPlayback {
    var player: AVPlayer?
    var seconds = 0.0
    var duration = 0.0
    var playing = false

    @ObservationIgnored private var observer: Any?

    func load(_ momentId: String, at start: Double) async {
        guard player == nil else { return }

        let api = API.current
        let link: VideoLink? = try? await api.get("/moments/\(momentId)/video/link")
        let asset: AVURLAsset

        if let direct = link?.url, let url = URL(string: direct) {
            asset = AVURLAsset(url: url)
        } else {
            guard let url = URL(string: api.address.trimmingCharacters(in: .whitespaces) + "/moments/\(momentId)/video")
            else { return }

            let headers = api.token.isEmpty ? [:] : ["Authorization": "Bearer \(api.token)"]
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }

        let loaded = AVPlayer(playerItem: AVPlayerItem(asset: asset))

        if let length = try? await asset.load(.duration), length.isNumeric { duration = length.seconds }

        observer = loaded.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self, weak loaded] time in
            MainActor.assumeIsolated {
                self?.seconds = time.seconds
                self?.playing = (loaded?.rate ?? 0) != 0
            }
        }
        player = loaded
        seek(start)
    }

    func seek(_ to: Double, play: Bool = false) {
        seconds = to
        player?.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)

        if play { self.play() }
    }

    func stop() {
        player?.pause()
        playing = false
    }

    func play() {
        player?.play()
        playing = true
    }
}

struct MomentPlayer: View {
    let playback: MomentPlayback

    var body: some View {
        Group {
            if let player = playback.player {
                VideoPlayer(player: player)
            } else {
                Color.black.overlay { ProgressView().tint(.white) }
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }
}

struct VideoLink: Decodable {
    let url: String?
}
