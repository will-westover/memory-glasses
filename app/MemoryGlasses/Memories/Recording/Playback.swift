import AVKit
import SwiftUI

@MainActor
@Observable
final class RecordingPlayback {
    var player: AVPlayer?
    var seconds = 0.0
    var duration = 0.0
    var playing = false

    @ObservationIgnored private var observer: TimeObserver?
    @ObservationIgnored private var loading = false

    func load(_ recordingId: String, at start: Double) async {
        guard player == nil, !loading else { return }

        loading = true
        defer { loading = false }

        guard let asset = await Self.asset(for: recordingId) else { return }

        try? AVAudioSession.sharedInstance().setCategory(.playback)

        let loaded = AVPlayer(playerItem: AVPlayerItem(asset: asset))

        if let length = try? await asset.load(.duration), length.isNumeric { duration = length.seconds }

        observer = TimeObserver(loaded) { [weak self, weak loaded] time in
            self?.seconds = time.seconds
            self?.playing = (loaded?.rate ?? 0) != 0
        }
        player = loaded
        seek(start)
    }

    private static func asset(for recordingId: String) async -> AVURLAsset? {
        let api = API.current

        if let link: VideoLink = try? await api.get("/moments/\(recordingId)/video/link"), let direct = link.url, let url = URL(string: direct) {
            return AVURLAsset(url: url)
        }

        guard let request = try? api.request("/moments/\(recordingId)/video"),
              let (_, response) = try? await URLSession.shared.bytes(for: request, delegate: StayPut()),
              let reply = response as? HTTPURLResponse else { return nil }

        if (300..<400).contains(reply.statusCode), let location = reply.value(forHTTPHeaderField: "Location"),
           let url = URL(string: location, relativeTo: request.url) {
            return AVURLAsset(url: url.absoluteURL)
        }

        guard reply.statusCode == 200, let url = request.url else { return nil }

        return AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": request.allHTTPHeaderFields ?? [:]])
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
        .aspectRatio(4 / 3, contentMode: .fit)
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }
}

struct VideoLink: Decodable {
    let url: String?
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

final class StayPut: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
